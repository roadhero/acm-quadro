import AppKit
import QuadroAppCore
import SwiftUI

/// What the header shows and which of its controls can be used.
struct HeaderModel: Equatable {
  /// One control: whether it is there, whether it can be used, and the
  /// help tag that says what it does or why it cannot be used.
  struct Control: Equatable {
    var isShown: Bool
    var isEnabled: Bool
    var help: String

    static let hidden = Control(isShown: false, isEnabled: false, help: "")
  }

  /// The page's title; "ACM" with no device whose settings were read.
  var title: String
  var subtitle: String
  /// The fan whose name the header edits, 0-based; `nil` off the fan pages.
  var nameFan: Int?
  var nameIsChanged: Bool
  /// The Lighting page's header has the strip's switch where a fan page
  /// has the name field.
  var showsStripSwitch = false
  var stripSwitchIsChanged = false
  /// Their help tags are the menu titles: "Undo Maximum Power".
  var undo: Control
  var redo: Control
  /// The fan the Presets menu is about; `nil` off the fan pages.
  var presetsFan: Int?
  /// The Lighting page's header has the menu of the lighting presets.
  var showsLightPresets = false
  var presetsEnabled: Bool
  /// "3 changes"; `nil` hides the pill, whose slot stays.
  var pill: String?
  var revert: Control
  var write: Control
  /// "1 problem blocks writing"; `nil` hides the notice, whose slot stays.
  var blockNotice: String?
  /// Where the notice goes: the first block's page and field.
  var blockPage: Page?
  var blockFocus: FocusTarget?

  /// The title with no device whose settings were read.
  static let appName = "ACM"

  /// `page` is the one the window shows and `device` its device. `draft`,
  /// `content`, `changes` and `issues` are that device's draft's.
  ///
  /// Without a device, for one that cannot be read and for one that is
  /// being read for the first time,
  /// the header has a title and a subtitle and nothing to press.
  ///
  /// `undoRoute` is where the menus send Undo and Redo now, for a draft
  /// that takes edits (`CommandRunner.undoRoute`). The two buttons follow
  /// it as the two menu items do: a field's own undo and redo can be
  /// chosen and name no step of the draft, and under the Auto Setup
  /// preview neither can be chosen.
  static func make(
    page: Page?, device: DeviceFacts?, draft: DraftFacts?, content: DraftContent?,
    changes: [FieldChange], issues: [DraftIssue], hasPendingEdit: Bool = false,
    undoRoute: CommandAvailability.UndoRoute = .draft,
    redoRoute: CommandAvailability.UndoRoute? = nil, locale: Locale, timeZone: TimeZone
  ) -> HeaderModel {
    // Redo goes where Undo goes, but for a field whose typed text was just
    // undone (`CommandAvailability.redoRoute`): the menus' rule, whole.
    let redoRoute = redoRoute ?? undoRoute
    let subtitle =
      device.map { SubtitleCopy.text($0, locale: locale, timeZone: timeZone) }
      ?? SubtitleCopy.noDevice
    guard let page, let device, let draft, let content, isRead(device) else {
      return HeaderModel(
        title: appName, subtitle: subtitle, nameFan: nil, nameIsChanged: false, undo: .hidden,
        redo: .hidden, presetsFan: nil, presetsEnabled: false, pill: nil, revert: .hidden,
        write: .hidden, blockNotice: nil, blockPage: nil, blockFocus: nil)
    }

    var fan: Int?
    if case .fan(let index) = page { fan = index }
    // Offline the draft is kept and editing is paused, as while a write runs.
    let isPaused = draft.isLocked || !device.isAttached || device.state == .offline
    // One mistake on a leader is one problem, though its followers have it too.
    let blocks = IssueCopy.countedBlocks(issues, in: content)

    return HeaderModel(
      title: FieldLabels.page(page), subtitle: subtitle, nameFan: fan,
      nameIsChanged: fan.map { fan in
        changes.contains { $0.field == .fan(fan, .name) && !$0.isDerived }
      } ?? false,
      showsStripSwitch: page == .lighting,
      stripSwitchIsChanged: page == .lighting
        && changes.contains { $0.field == .strip(.isOn) && !$0.isDerived },
      undo: Control(
        isShown: true, isEnabled: steps(draft.canUndo && !isPaused, by: undoRoute),
        help: EditCopy.menuTitle(undo: undoRoute == .field ? nil : draft.undoLabel)),
      redo: Control(
        isShown: true, isEnabled: steps(draft.canRedo && !isPaused, by: redoRoute),
        help: EditCopy.menuTitle(redo: redoRoute == .field ? nil : draft.redoLabel)),
      presetsFan: fan, showsLightPresets: page == .lighting, presetsEnabled: !isPaused,
      pill: pill(device.changeCount),
      revert: Control(
        isShown: draft.isDirty, isEnabled: draft.isDirty && !isPaused, help: revertHelp),
      write: write(
        device, draft: draft, hasBlocks: !blocks.isEmpty, hasPendingEdit: hasPendingEdit,
        locale: locale, timeZone: timeZone),
      blockNotice: blockNotice(blocks.count),
      blockPage: blocks.first.map(IssueCopy.page(of:)),
      blockFocus: blocks.first.flatMap { IssueCopy.target($0, in: content) })
  }

  /// Whether Undo or Redo can be pressed: a field's own always, the
  /// draft's when the draft has the step.
  private static func steps(_ draftSteps: Bool, by route: CommandAvailability.UndoRoute) -> Bool {
    switch route {
    case .field: true
    case .draft: draftSteps
    case .nowhere: false
    }
  }

  static let revertHelp = "Set your changes back to what the device has; this can be undone"

  /// "1 change", "3 changes"; `nil` for none.
  static func pill(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1 ? "1 change" : "\(count) changes"
  }

  /// "1 problem blocks writing", "2 problems block writing"; `nil` for none.
  static func blockNotice(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1 ? "1 problem blocks writing" : "\(count) problems block writing"
  }

  /// Whether the device's settings were read, going by its state. One
  /// that is being read has them only when it was read before, and then
  /// its draft holds them: `make` asks for the content as well.
  private static func isRead(_ device: DeviceFacts) -> Bool {
    switch device.state {
    case .unreadable: false
    case .connecting, .inSync, .draftPending, .writing, .verifyFailed, .writeIncomplete,
      .offline:
      true
    }
  }

  static let writeAgain = "Write the settings again to save them"
  /// The title of the review that write opens, as a statement.
  static var storesWhatTheDeviceReports: String {
    statement(UnfinishedRestoreCopy.storeTitle)
  }
  /// The title of the review that finishes the restore of the backup of
  /// `date`, as a statement.
  static func finishesTheRestore(of date: Date, locale: Locale, timeZone: TimeZone) -> String {
    statement(RestoreFinishCopy.title(backup: date, locale: locale, timeZone: timeZone))
  }
  /// A review's title, which asks, as a help tag, which says.
  private static func statement(_ title: String) -> String {
    title.hasSuffix("?") ? String(title.dropLast()) : title
  }

  /// "Write to Device…": it opens the review, so it is there to press only
  /// when a review would open. The help tag says what stands in the way.
  ///
  /// Text typed into a field and not yet entered counts as a change: asking
  /// for the write enters it first.
  private static func write(
    _ device: DeviceFacts, draft: DraftFacts, hasBlocks: Bool, hasPendingEdit: Bool,
    locale: Locale, timeZone: TimeZone
  ) -> Control {
    func disabled(_ reason: String) -> Control {
      Control(isShown: true, isEnabled: false, help: reason)
    }
    // Whatever else is so: nothing is written in this launch.
    if device.isReadOnly { return disabled(ReadOnlyCopy.banner) }
    if case .writing = device.state {
      return disabled(DeviceStateCopy.tag(DeviceStateCopy.beingWritten))
    }
    if device.state == .offline || !device.isAttached {
      return disabled(DeviceStateCopy.tag(DeviceStateCopy.notConnected))
    }
    if draft.isLocked { return disabled(DeviceStateCopy.tag(DeviceStateCopy.beingWritten)) }
    // No review opens while the device is read again (`FlowController`):
    // what it holds is not known until the read has ended.
    if device.state == .connecting || device.isReadingAgain {
      return disabled(DeviceStateCopy.tag(DeviceStateCopy.beingReadAgain))
    }
    if hasBlocks { return disabled("Fix the blocked values first") }
    // A restore that a write finishes: the review it opens is the one
    // that finishes it, whether the draft holds the backup as changes or
    // the device does already, and the tag is what that review is called.
    // Text not yet entered would be an edit, and the draft's review then.
    if let restore = device.unfinishedRestore, case .finishable = restore.standing,
      !hasPendingEdit
    {
      return Control(
        isShown: true, isEnabled: true,
        help: finishesTheRestore(of: restore.date, locale: locale, timeZone: timeZone))
    }
    if draft.isDirty || hasPendingEdit {
      // The draft was set against readings that have stopped arriving, or
      // against none: its write waits for them.
      if device.readingsHoldTheDraftsWrite(
        draftIsDirty: draft.isDirty, hasPendingEdit: hasPendingEdit),
        let refusal = device.readingsRefusal(locale: locale, timeZone: timeZone)
      {
        return disabled(DeviceStateCopy.tag(refusal))
      }
      return Control(isShown: true, isEnabled: true, help: "Review the changes, then write them")
    }
    // A restore that cannot be finished, or is no longer being finished,
    // is decided by a write too, with something unsaved on record or with
    // nothing: it stores what the device reports, and the tag is what that
    // review is called.
    if device.unfinishedRestore != nil {
      return Control(isShown: true, isEnabled: true, help: storesWhatTheDeviceReports)
    }
    if device.saveNotConfirmed {
      return Control(isShown: true, isEnabled: true, help: writeAgain)
    }
    return disabled(
      device.state == .inSync ? "Nothing to write: the device is in sync" : "Nothing to write")
  }
}

/// What a double-click on the header does to the window.
enum HeaderDoubleClick: Equatable {
  case zoom, minimize, nothing

  /// The system's setting, `AppleActionOnDoubleClick`: "Maximize" (called
  /// Zoom in System Settings), "Minimize" or "None". Unset is the system's
  /// default, which zooms.
  static func action(forSetting setting: String?) -> HeaderDoubleClick {
    switch setting {
    case "Minimize": .minimize
    case "None": .nothing
    default: .zoom
    }
  }
}

/// The outline of the changes pill. Its ends are arcs of a circle: with
/// the capsule's continuous corners a line stroked on the inside has a
/// short upright tick where each end meets the straight part.
struct PillOutline: View {
  nonisolated static let shape = Capsule(style: .circular)
  @Environment(\.accessibilitySettings) private var settings

  var body: some View {
    Self.shape.strokeBorder(
      settings.increaseContrast ? Color.primary : Color(nsColor: .tertiaryLabelColor),
      lineWidth: 1)
  }
}

/// The two-row header: title, name, undo, presets and write.
struct HeaderBar: View {
  /// Between the window's edge and the title while the sidebar is hidden:
  /// 9 pt past the zoom button, which ends at 69 pt.
  nonisolated static let collapsedLeading: CGFloat = 78
  nonisolated static let trailing: CGFloat = 16
  nonisolated static let topPadding = Metrics.headerTopPadding
  /// The name field at its widest, and the least it is squeezed to.
  nonisolated static let nameWidth: CGFloat = 216
  nonisolated static let nameMinWidth: CGFloat = 80
  nonisolated static let pillWidth: CGFloat = 100

  /// The title lines up with the page below it, or clears the window's
  /// buttons when no sidebar holds them.
  nonisolated static func leading(isSidebarCollapsed: Bool) -> CGFloat {
    isSidebarCollapsed ? collapsedLeading : Metrics.pagePadding
  }

  private let device: DeviceModel?
  private let page: Page?
  private let isSidebarCollapsed: Bool
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings

  init(device: DeviceModel?, page: Page?, isSidebarCollapsed: Bool) {
    self.device = device
    self.page = page
    self.isSidebarCollapsed = isSidebarCollapsed
  }

  var body: some View {
    let model = HeaderModel.make(
      page: page, device: device.map { DeviceFacts($0, in: root) },
      draft: device.map { DraftFacts($0.draft) }, content: device?.draft.content,
      changes: device?.draft.changes ?? [], issues: device?.draft.issues ?? [],
      hasPendingEdit: root.window.hasPendingEdit,
      undoRoute: CommandRunner(root: root).undoRoute,
      redoRoute: CommandRunner(root: root).redoRoute, locale: locale,
      timeZone: root.environment.timeZone)
    VStack(spacing: Metrics.headerSubtitleGap) {
      titleRow(model)
        .frame(height: Metrics.headerTitleRow)
      subtitleRow(model)
        .frame(height: Metrics.headerSubtitleRow)
    }
    .padding(.top, Self.topPadding)
    .padding(.leading, Self.leading(isSidebarCollapsed: isSidebarCollapsed))
    .padding(.trailing, Self.trailing)
    .frame(height: Metrics.header, alignment: .top)
    .background {
      // The window is dragged by the header where no control is, and a
      // double-click there does what the system is set to do.
      Color.clear
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
        .onTapGesture(count: 2) { doubleClicked() }
    }
  }

  // MARK: - Rows

  private func titleRow(_ model: HeaderModel) -> some View {
    HStack(spacing: Metrics.gap) {
      Text(model.title)
        .font(Typography.title)
        .fixedSize()
        .accessibilityAddTraits(.isHeader)
      if let device, let fan = model.nameFan {
        ChangedDot(isChanged: model.nameIsChanged)
        nameField(fan: fan, device: device)
      }
      if let device, model.showsStripSwitch {
        ChangedDot(isChanged: model.stripSwitchIsChanged)
        StripSwitch(device: device)
      }
      Spacer(minLength: 0)
      if let device, model.write.isShown {
        controls(model, device: device)
      }
    }
  }

  /// The name takes the room the controls leave, up to its full width. The
  /// field is as wide as its slot: it is the one part that gives way in a
  /// narrow window.
  private func nameField(fan: Int, device: DeviceModel) -> some View {
    let field = FieldID.fan(fan, .name)
    return Color.clear
      .frame(
        minWidth: Self.nameMinWidth, idealWidth: Self.nameWidth, maxWidth: Self.nameWidth,
        maxHeight: .infinity
      )
      .overlay(alignment: .leading) {
        GeometryReader { slot in
          DraftField(
            field, device: device, label: "Fan name",
            hint: FieldLabels.nameHint, width: slot.size.width,
            // The bordered field alone: the dot beside it is the header's.
            style: .control
          )
          // The field's border grows with its type: at the title's 15 pt
          // it is 30 pt high and would not fit the row.
          .font(Typography.body.weight(.semibold))
          .frame(maxHeight: .infinity)
        }
      }
      // Before the gap after it, which takes what is left.
      .layoutPriority(1)
      // The pages leave a request for the name to the header.
      .onChange(of: root.window.pendingFocus, initial: true) { _, target in
        guard target == .field(field) else { return }
        // Cleared after this pass, when the field has seen it.
        Task { @MainActor in
          if root.window.pendingFocus == target { root.window.pendingFocus = nil }
        }
      }
  }

  private func controls(_ model: HeaderModel, device: DeviceModel) -> some View {
    HStack(spacing: Metrics.gap) {
      HStack(spacing: 0) {
        // The menus' Undo and Redo, by the menus' rule: text being typed
        // is the field's to undo, and is not entered first.
        SmallButton(symbol: Symbols.undo, label: model.undo.help) {
          CommandRunner(root: root).perform(.undo)
        }
        .disabled(!model.undo.isEnabled)
        SmallButton(symbol: Symbols.redo, label: model.redo.help) {
          CommandRunner(root: root).perform(.redo)
        }
        .disabled(!model.redo.isEnabled)
      }
      if model.showsLightPresets {
        LightPresetsMenu(device: device)
          .disabled(!model.presetsEnabled)
      }
      if let fan = model.presetsFan {
        PresetsMenu(fan: fan, device: device)
          .disabled(!model.presetsEnabled)
      }
      pill(model, device: device)
      Button("Revert") {
        // What is typed and not yet entered goes into the step that is
        // undone, so undoing the revert brings it back.
        root.window.commitPendingEdit()
        ZoneActions.revert(device, in: root.window)
      }
      .disabled(!model.revert.isEnabled)
      .help(model.revert.help)
      .heldSlot(isShown: model.revert.isShown)
      writeButton(model, device: device)
        .fontWeight(.semibold)
        .disabled(!model.write.isEnabled)
        .help(model.write.help)
        .padding(.leading, Metrics.gap)
    }
    .fixedSize()
  }

  /// It opens the review and does nothing else. Prominent only while it
  /// can be pressed: the system draws a prominent button that cannot be
  /// pressed in the accent colour still.
  @ViewBuilder private func writeButton(_ model: HeaderModel, device: DeviceModel) -> some View {
    let title = "Write to Device…"
    if model.write.isEnabled {
      Button(title) { root.flows.requestWrite(on: device) }
        .buttonStyle(.borderedProminent)
    } else {
      Button(title) { root.flows.requestWrite(on: device) }
        .buttonStyle(.bordered)
    }
  }

  /// The count of unwritten changes, which opens their list.
  private func pill(_ model: HeaderModel, device: DeviceModel) -> some View {
    Button {
      root.window.popover = .changes
    } label: {
      HStack(spacing: 6) {
        ChangedDot()
        Text(model.pill ?? "")
          .fontWeight(.semibold)
          .lineLimit(1)
      }
      .frame(width: Self.pillWidth, height: Metrics.headerTitleRow)
      .overlay { PillOutline() }
      .contentShape(PillOutline.shape)
    }
    .buttonStyle(.plain)
    .help("Show unwritten changes")
    .rootedPopover(isPresented: isPresenting(.changes), arrowEdge: .bottom) {
      ChangesPopover(device: device)
    }
    .heldSlot(isShown: model.pill != nil)
  }

  private func subtitleRow(_ model: HeaderModel) -> some View {
    HStack(spacing: Metrics.gap) {
      Text(model.subtitle)
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        if let page = model.blockPage {
          root.window.show(page, focusing: model.blockFocus)
        }
      } label: {
        HStack(spacing: 4) {
          Image(symbol: Symbols.blocked)
            .imageScale(.small)
            .accessibilityHidden(true)
          // The hidden notice is as wide as one that shows.
          Text(model.blockNotice ?? HeaderModel.blockNotice(1) ?? "")
            .fontWeight(.semibold)
            .lineLimit(1)
        }
        .font(Typography.caption)
        .foregroundStyle(Theme.blocked(settings))
        .padding(.horizontal, Metrics.gap)
        .frame(height: 16)
        .tintedSurface(.blocked)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .fixedSize()
      .heldSlot(isShown: model.blockNotice != nil)
    }
  }

  // MARK: - Actions

  private func isPresenting(_ route: PopoverRoute) -> Binding<Bool> {
    Binding(
      get: { root.window.popover == route },
      set: { isPresented in
        if !isPresented, root.window.popover == route { root.window.popover = nil }
      })
  }

  private func doubleClicked() {
    // The one window of the app; a popover is never the main window.
    guard let window = NSApplication.shared.mainWindow else { return }
    let setting = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")
    switch HeaderDoubleClick.action(forSetting: setting) {
    case .zoom: window.performZoom(nil)
    case .minimize: window.performMiniaturize(nil)
    case .nothing: break
    }
  }
}

extension View {
  /// A control of the header that is not there for now: it keeps its place,
  /// so the controls beside it do not move, and is neither seen, pressed
  /// nor read out.
  fileprivate func heldSlot(isShown: Bool) -> some View {
    opacity(isShown ? 1 : 0)
      .allowsHitTesting(isShown)
      .accessibilityHidden(!isShown)
  }
}
