import Observation
import QuadroAppCore
import QuadroKit
import SwiftUI

// MARK: - What the page shows

/// The group "This QUADRO" as values.
struct UnitModel: Equatable {
  var serial: String
  var firmware: String
  var firmwareCaption: String
  var powerCycles: String

  static let title = "This QUADRO"
  static let labelCaption = "Kept by this app, not on the device, and not part of your changes."
  static let serialCaption = "Identifies this QUADRO. Backups are matched to it."
  static let powerCyclesCaption = "Counted by the device."

  /// What the line under the firmware says: on the firmware the settings
  /// layout was observed on, what this app has written to it and on how
  /// many devices; on any other, that it is not that firmware. The warning
  /// about writing to it is the banner's.
  static func firmwareCaption(firmware: Int) -> String {
    let observed = DeviceSnapshot.verifiedFirmware
    return firmware == observed
      ? "Settings layout observed on firmware \(observed)."
        + " This app has written fan settings to it, on one device."
      : "Unverified firmware. The settings layout was observed on firmware \(observed)."
  }

  /// `firmware` is that of the last read and `powerCycles` the count of
  /// the latest report; `nil` is a device that has not said.
  static func make(serial: String, firmware: Int?, powerCycles: Int?) -> UnitModel {
    UnitModel(
      serial: serial,
      firmware: firmware.map(String.init) ?? ReadingsModel.noValue,
      firmwareCaption: firmware.map(firmwareCaption(firmware:)) ?? "",
      powerCycles: powerCycles.map(String.init) ?? ReadingsModel.noValue)
  }
}

/// Where this launch records what it exchanges with a unit: a row of the
/// Device page on real hardware, read-only or not. The demo device and
/// the staged frames keep no such record and have no such row.
struct ExchangeLogModel: Equatable {
  /// The folder as it is shown: from the home folder as "~", and ending
  /// in a slash, as a folder is written.
  var path: String
  var url: URL

  static let label = "Exchange log"
  static let caption =
    "Where this launch records what it sends to this QUADRO and what the QUADRO answers."
  static let reveal = "Reveal in Finder"

  /// `launchFolder` is `UIEnvironment.exchangeLog` and `home` the person's
  /// home folder. `nil` for a launch that keeps no record, and for a
  /// serial that is no folder name.
  static func make(serial: String, launchFolder: URL?, home: URL) -> ExchangeLogModel? {
    // One folder's name, as the record has it: digits and a hyphen.
    let isAFolderName =
      !serial.isEmpty && serial.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "-") }
    guard let launchFolder, isAFolderName else { return nil }
    let url = launchFolder.appendingPathComponent(serial, isDirectory: true)
    var path = url.standardizedFileURL.path
    let homePath = home.standardizedFileURL.path
    if path == homePath || path.hasPrefix(homePath + "/") {
      path = "~" + path.dropFirst(homePath.count)
    }
    return ExchangeLogModel(path: path.hasSuffix("/") ? path : path + "/", url: url)
  }
}

/// One line of the page's footer: something the app keeps on disk that it
/// cannot read or write, with what Finder is to show.
struct StoreProblem: Equatable, Identifiable {
  enum Kind: Equatable {
    case backups, backupFolder, presets, lightPresets, stripLengths, labels, pendingSaves
  }

  var id: Kind
  var text: String
  var url: URL

  /// The words of the backups' own button and of the menu, for the same act.
  static let showInFinder = "Reveal in Finder"
  /// What `DeviceModel.pendingSaveError` says when the record is damaged;
  /// any other text is why the record could not be written.
  static let unreadableRecord = "the app’s list of unconfirmed saves cannot be read"

  /// One line for each store that has a problem, in a fixed order.
  /// `backupsError` is why the backup folder could not be listed, and
  /// `pendingSaveError` why the record of unconfirmed saves cannot be used.
  static func make(
    damagedBackups: [URL], backupsError: String?, damagedPresets: [URL],
    damagedLightPresets: [URL] = [], stripLengthsError: StoreError? = nil,
    labelsError: StoreError?, pendingSaveError: String?, directories: AppDirectories
  ) -> [StoreProblem] {
    var problems: [StoreProblem] = []
    if let first = damagedBackups.first {
      problems.append(
        StoreProblem(
          id: .backups, text: notListed(damagedBackups.count, "backup"), url: first))
    }
    if let backupsError {
      problems.append(
        StoreProblem(
          id: .backupFolder,
          text: BackupActions.because("The backup folder could not be read", backupsError),
          url: directories.backups))
    }
    if let first = damagedPresets.first {
      problems.append(
        StoreProblem(
          id: .presets, text: notListed(damagedPresets.count, "fan preset"), url: first))
    }
    if let first = damagedLightPresets.first {
      problems.append(
        StoreProblem(
          id: .lightPresets, text: notListed(damagedLightPresets.count, "lighting preset"),
          url: first))
    }
    if stripLengthsError != nil {
      problems.append(
        StoreProblem(
          id: .stripLengths,
          text: "The file of strip lengths cannot be read, so every strip counts as"
            + " \(Lighting.ledLimit) LEDs long.",
          url: directories.stripLengthsFile))
    }
    if labelsError != nil {
      problems.append(
        StoreProblem(
          id: .labels, text: "The file of device labels cannot be read, so no label is shown.",
          url: directories.labelsFile))
    }
    if let pendingSaveError {
      problems.append(
        StoreProblem(
          id: .pendingSaves,
          text: pendingSaveError == unreadableRecord
            ? "The app’s list of unconfirmed saves cannot be read, so the settings and the names"
              + " count as not saved until the next verified write."
            : BackupActions.because(
              "The app’s list of unconfirmed saves could not be written", pendingSaveError),
          url: directories.pendingFile))
    }
    return problems
  }

  private static func notListed(_ count: Int, _ thing: String) -> String {
    count == 1
      ? "1 \(thing) cannot be read and is not listed."
      : "\(count) \(thing)s cannot be read and are not listed."
  }
}

/// The label of a device while it is typed.
///
/// The label is the app's own and no part of the draft: committing it
/// stores it with `DeviceLabels` and changes nothing that is written to the
/// device. The field registers its commit with the window, so whatever
/// commits the pending edit stores the label too. It never reports typed
/// text: that would count as a change of the draft and offer a write with
/// nothing to write. A label that cannot be stored is said in the status
/// row and stays in the field, as a name does: also when the field loses
/// the keyboard, for as long as it is the field the window asks. It stands
/// in the way of nothing but quitting, which would lose it.
@MainActor @Observable final class LabelEditor {
  struct Context {
    var serial: String
    var labels: DeviceLabels
    var window: WindowState
  }

  nonisolated static let notSaved = "The label was not saved"
  nonisolated static let longest = DeviceLabels.longestLabel
  nonisolated static let tooLong =
    "The label was not saved: a label can have at most \(longest) characters."

  private(set) var buffer = ""
  /// The field holds an editing session: it has the keyboard, or it lost
  /// it with a label that could not be stored and keeps that text.
  private(set) var isEditing = false
  @ObservationIgnored private var token: WindowState.EditToken?
  /// Whether the field has the keyboard, as far as it was told.
  @ObservationIgnored private var hasKeyboard = false
  /// Whether the last commit could not store what the field holds.
  @ObservationIgnored private var isRefused = false

  /// The text the field shows: what is typed, and at rest the stored label.
  func text(_ context: Context) -> String {
    isEditing ? buffer : stored(context)
  }

  /// Whether the field holds a label other than the stored one. A label is
  /// stored trimmed, so spaces around it are no difference.
  func hasTypedText(_ context: Context) -> Bool {
    isEditing && buffer.trimmingCharacters(in: .whitespacesAndNewlines) != stored(context)
  }

  /// The field took the keyboard. One that still holds a label that was
  /// not stored keeps it, and is the one the window asks again.
  func focus(_ context: Context) {
    hasKeyboard = true
    if isEditing {
      if !(token.map(context.window.isRegistered) ?? false) { register(context) }
      return
    }
    buffer = stored(context)
    isEditing = true
    isRefused = false
    register(context)
  }

  private func register(_ context: Context) {
    token = context.window.registerEdit(
      // Called before a page switch, a command or a review, which a
      // refusal that appears during the commit would call off: the
      // refusal is said once that action has gone ahead.
      commit: { [weak self] in self?.commit(context, refusingLater: true) },
      // The label is no part of the draft: its undo is the field's own.
      hasTypedText: { false }, ownsUndo: true,
      keepsRefusedText: { [weak self] in self?.keepsRefusedText(context) ?? false },
      displaced: { [weak self] in self?.displaced(context) })
  }

  /// Whether the field holds a label its last commit could not store.
  func keepsRefusedText(_ context: Context) -> Bool {
    isRefused && hasTypedText(context)
  }

  /// A label is one line: a line break that was pasted is a space.
  func type(_ text: String, _ context: Context) {
    guard isEditing else { return }
    buffer = String(text.map { $0.isNewline ? " " : $0 })
    isRefused = false
  }

  /// Stores the label; an empty one removes it. A label that is too long,
  /// or cannot be stored, stays in the field and is said in the status
  /// row: at once, or with `refusingLater` after the caller's action.
  /// `false` when the label was refused.
  @discardableResult func commit(_ context: Context, refusingLater: Bool = false) -> Bool {
    guard hasTypedText(context) else {
      isRefused = false
      return true
    }
    let refusal: String
    if buffer.trimmingCharacters(in: .whitespacesAndNewlines).count > Self.longest {
      refusal = Self.tooLong
    } else {
      do throws(StoreError) {
        try context.labels.setLabel(buffer, for: context.serial)
        buffer = stored(context)
        isRefused = false
        return true
      } catch {
        refusal = Self.sentence(for: error)
      }
    }
    isRefused = true
    if refusingLater {
      Task { @MainActor in context.window.notice = .refused(refusal) }
    } else {
      context.window.notice = .refused(refusal)
    }
    return false
  }

  /// Escape: the field shows the stored label again.
  func cancel(_ context: Context) {
    guard isEditing else { return }
    buffer = stored(context)
    isRefused = false
  }

  /// The field lost the keyboard. Its label is stored; one that could not
  /// be stored stays in the field, which then stays the one the window
  /// asks. When the next field has registered already, nothing would ask
  /// for that text again: the field shows the stored label.
  func blur(_ context: Context) {
    hasKeyboard = false
    guard isEditing else { return }
    if commit(context) || !(token.map(context.window.isRegistered) ?? false) { end(context) }
  }

  /// The field left the screen: as `blur`, and it holds nothing after it.
  func disappear(_ context: Context) {
    blur(context)
    end(context)
  }

  /// The window asks another field, or none. The field that has the
  /// keyboard hears of losing it next; one that kept its text without the
  /// keyboard has nobody left to store it.
  private func displaced(_ context: Context) {
    guard isEditing, !hasKeyboard else { return }
    end(context)
  }

  /// Ends the session: the field shows the stored label.
  private func end(_ context: Context) {
    isEditing = false
    isRefused = false
    if let token { context.window.unregisterEdit(token) }
    token = nil
  }

  nonisolated static func sentence(for error: StoreError) -> String {
    switch error {
    case .io(let reason), .malformed(let reason): BackupActions.because(notSaved, reason)
    case .invalidSerial, .nameEmpty, .nameTooLong, .nameTaken, .notFound: notSaved + "."
    }
  }

  private func stored(_ context: Context) -> String {
    context.labels.label(for: context.serial) ?? ""
  }
}

/// When the Device page takes no input.
enum DevicePagePause {
  /// The window pauses every page of a device that is away or being
  /// written (`pagePaused`). This page has work that needs no device: the
  /// label and the stored backups. So it is paused only while a write
  /// runs, during which the draft is locked, also when the device was
  /// disconnected under the write.
  static func isPaused(pagePaused: Bool, state: DeviceState, draftIsLocked: Bool) -> Bool {
    guard pagePaused else { return false }
    if case .writing = state { return true }
    return draftIsLocked
  }
}

/// Which requests to move the keyboard the Device page answers.
enum DevicePageFocus {
  enum Anchor: Hashable { case label, backups }

  /// Where the page scrolls to for `target`; `nil` is a request it leaves
  /// alone.
  static func anchor(for target: FocusTarget?) -> Anchor? {
    switch target {
    case .label: .label
    case .backups: .backups
    default: nil
    }
  }
}

// MARK: - Views

/// The device itself and its backups.
struct DevicePage: View {
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.isPagePaused) private var isPagePaused
  /// The scroll view's width, and the width it offers its content.
  @State private var outerWidth: CGFloat = 0
  @State private var offeredWidth: CGFloat = 0

  init(device: DeviceModel) {
    self.device = device
  }

  private var isPaused: Bool {
    DevicePagePause.isPaused(
      pagePaused: isPagePaused, state: device.state, draftIsLocked: device.draft.isLocked)
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: Metrics.groupGap) {
          unit
          BackupsTable(device: device, isPaused: isPaused)
            .id(DevicePageFocus.Anchor.backups)
          footer
        }
        .padding(.leading, Metrics.pagePadding)
        // As on a fan page: a scroller that stands beside the content takes
        // its width from the padding, so the cards end where they do on a
        // page that shows none.
        .padding(
          .trailing,
          FanPage.trailingPadding(outerWidth: outerWidth, offeredWidth: offeredWidth)
        )
        .padding(.top, Metrics.pageTopPadding)
        .padding(.bottom, Metrics.pageBottomPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        // What the scroll view offers its content, whatever the padding.
        .onGeometryChange(for: CGFloat.self) { proxy in
          proxy.size.width
        } action: { width in
          offeredWidth = width
        }
        .disabled(isPaused)
        // On the content, not on the scroll view around it: asked in the
        // same pass as the controls, which also read the request.
        .onChange(of: root.window.pendingFocus, initial: true) { _, target in
          guard let anchor = DevicePageFocus.anchor(for: target) else { return }
          proxy.scrollTo(anchor)
          // Cleared after that pass, when the control has seen it.
          Task { @MainActor in
            if root.window.pendingFocus == target { root.window.pendingFocus = nil }
          }
        }
      }
    }
    // Another device's page starts with a state of its own.
    .id(Route(serial: device.id, page: .device))
    .onGeometryChange(for: CGFloat.self) { proxy in
      proxy.size.width
    } action: { width in
      outerWidth = width
    }
  }

  private var unit: some View {
    let model = UnitModel.make(
      serial: device.id, firmware: device.snapshot?.status.firmware,
      powerCycles: (device.live ?? device.snapshot?.status)?.powerCycles)
    return FormGroup(UnitModel.title) {
      FormRow(label: "Label", caption: UnitModel.labelCaption) {
        LabelField(serial: device.id)
          .id(DevicePageFocus.Anchor.label)
      }
      FormRow(label: "Serial number", caption: UnitModel.serialCaption) {
        value(model.serial, of: "Serial number")
          .font(Typography.serial)
      }
      FormRow(label: "Firmware", caption: model.firmwareCaption) {
        value(model.firmware, of: "Firmware")
      }
      FormRow(label: "Power cycles", caption: UnitModel.powerCyclesCaption) {
        value(model.powerCycles, of: "Power cycles")
      }
      if let log = ExchangeLogModel.make(
        serial: device.id, launchFolder: root.environment.exchangeLog,
        home: FileManager.default.homeDirectoryForCurrentUser)
      {
        FormRow(label: ExchangeLogModel.label, caption: ExchangeLogModel.caption) {
          HStack(spacing: Metrics.gap) {
            value(log.path, of: ExchangeLogModel.label)
              .font(Typography.serial)
              .lineLimit(1)
              .truncationMode(.head)
              .textSelection(.enabled)
              .help(log.path)
            SmallButton(label: ExchangeLogModel.reveal) {
              root.environment.reveal(log.url)
            }
          }
        }
      }
    }
  }

  /// A row's value. The row's label is not read out by itself, so the
  /// value says what it is the value of.
  private func value(_ text: String, of label: String) -> some View {
    Text(verbatim: text)
      .accessibilityLabel(label)
      .accessibilityValue(text)
  }

  @ViewBuilder private var footer: some View {
    let problems = StoreProblem.make(
      damagedBackups: root.model.backups.damaged, backupsError: root.model.backups.lastError,
      damagedPresets: root.model.presets.damaged,
      damagedLightPresets: root.model.lightPresets.damaged,
      stripLengthsError: root.model.stripLengths.loadError,
      labelsError: root.model.labels.loadError,
      pendingSaveError: device.pendingSaveError, directories: root.environment.directories)
    if !problems.isEmpty {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(problems) { problem in
          HStack(spacing: Metrics.gap) {
            ToneSymbol(tone: .warning)
            Text(problem.text)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
            SmallButton(label: StoreProblem.showInFinder) {
              root.environment.reveal(problem.url)
            }
            .accessibilityHint(problem.text)
          }
          .font(Typography.caption)
          .frame(minHeight: Metrics.row)
        }
      }
      .padding(.leading, FormRowMetrics.horizontalPadding)
    }
  }
}

/// The field of the device's label.
private struct LabelField: View {
  let serial: String
  @Environment(AppRoot.self) private var root
  @State private var editor = LabelEditor()
  @FocusState private var isFocused: Bool

  private var context: LabelEditor.Context {
    LabelEditor.Context(serial: serial, labels: root.model.labels, window: root.window)
  }

  var body: some View {
    TextField("Label", text: text)
      .textFieldStyle(.roundedBorder)
      .labelsHidden()
      .frame(width: Metrics.textField)
      .focused($isFocused)
      .onChange(of: isFocused) { _, isFocused in
        if isFocused { editor.focus(context) } else { editor.blur(context) }
      }
      .onChange(of: root.window.pendingFocus, initial: true) { _, target in
        if target == .label { isFocused = true }
      }
      .onSubmit { editor.commit(context) }
      .onExitCommand { editor.cancel(context) }
      .onDisappear { editor.disappear(context) }
      .accessibilityLabel("Label")
  }

  private var text: Binding<String> {
    Binding(
      get: { editor.text(context) },
      set: { editor.type($0, context) })
  }
}
