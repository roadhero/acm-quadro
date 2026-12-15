import AppKit
import LightingPreview
import QuadroAppCore
import QuadroKit
import SwiftUI

/// The changes to confirm before a write or a restore.
///
/// It lists what the device is to hold against what it holds now, from the
/// models as they stand: a re-read under the sheet changes the list, and a
/// device that can no longer be written disables the confirming button and
/// says why. Confirming goes through `FlowController.confirm` and nowhere
/// else; Cancel and every other way out end in `cancelReview`.
struct ReviewSheet: View {
  private let serial: String
  private let kind: ReviewKind
  @Environment(AppRoot.self) private var root

  init(serial: String, kind: ReviewKind) {
    self.serial = serial
    self.kind = kind
  }

  var body: some View {
    // A device the app no longer lists has no sheet: the window closes it.
    if let device = root.model.device(serial: serial) {
      ReviewSheetContent(device: device, kind: kind)
    }
  }
}

/// The review of one device, bound to the flows.
struct ReviewSheetContent: View {
  private let device: DeviceModel
  private let kind: ReviewKind
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  init(device: DeviceModel, kind: ReviewKind) {
    self.device = device
    self.kind = kind
  }

  var body: some View {
    // Before the first read there is nothing to review, and no review opens.
    if let model = ReviewModel.current(kind, on: device, in: root, locale: locale) {
      @Bindable var window = root.window
      ReviewSheetBody(
        model: model, isCurrent: root.flows.isReviewCurrent(on: device),
        refusal: root.flows.reviewRefusal, expanded: $window.expandedReviewRows,
        confirm: { Task { await root.flows.confirm(kind, on: device) } },
        cancel: { root.flows.cancelReview() })
    }
  }
}

extension ReviewModel {
  /// The review of `kind` on `device` from what the models hold now; `nil`
  /// for a device that was never read.
  ///
  /// A draft is listed against the device with the issues writing it would
  /// bring. A backup is listed whole against the device, with every issue
  /// its settings have. Restore Backup… whose backup is gone lists nothing,
  /// and the model says why it cannot be confirmed.
  @MainActor static func current(
    _ kind: ReviewKind, on device: DeviceModel, in root: AppRoot, locale: Locale
  ) -> ReviewModel? {
    guard let held = device.draft.device else { return nil }
    var target = held
    var changes: [FieldChange] = []
    var newIssues: [DraftIssue] = []
    var deviceHoldsBackup = false
    var failedRestore: RestoreFinishCopy.Standing?
    // The draft's own issues, where the draft is what is listed.
    var targetIssues: [DraftIssue]?
    func compare(with backup: Backup) {
      target = content(of: backup)
      changes = DraftDiff.changes(from: held, to: target)
      newIssues = DraftIssues.check(target, status: device.live, device: held)
      deviceHoldsBackup =
        device.snapshot.map { $0.config == backup.config && $0.names == backup.names } ?? false
    }
    switch kind {
    case .draft, .resave:
      target = device.draft.content ?? held
      targetIssues = device.draft.content == nil ? nil : device.draft.issues
      changes = device.draft.changes
      newIssues = device.newIssues
      failedRestore = RestoreFinishCopy.standing(of: device)
    case .restore(let confirmation):
      compare(with: confirmation.backup)
    case .automaticRestore:
      if let backup = device.automaticBackup { compare(with: backup) }
    }
    var facts = DeviceFacts(device, in: root.model)
    facts.draftOnGoingBack = root.flows.draftOnGoingBack(on: device)
    return make(
      kind: kind, device: held, target: target, changes: changes, newIssues: newIssues,
      facts: facts, live: device.live,
      passes: root.flows.plan(for: kind, on: device)?.passes.count ?? 0, locale: locale,
      timeZone: root.environment.timeZone, deviceHoldsBackup: deviceHoldsBackup,
      failedRestore: failedRestore, targetIssues: targetIssues)
  }

  private static func content(of backup: Backup) -> DraftContent {
    DraftContent(reading: backup.config, names: backup.names)
  }
}

/// The two buttons of a review: which key presses which.
enum ReviewKeys {
  /// Return presses Cancel when Cancel is the default. Otherwise Cancel
  /// has Escape; with Cancel the default, Escape is the sheet's own
  /// dismissal, which ends in the same cancellation.
  nonisolated static func cancel(cancelIsDefault: Bool) -> KeyboardShortcut {
    cancelIsDefault ? .defaultAction : .cancelAction
  }

  /// Return confirms only while Cancel is not the default; then the
  /// confirming button takes ⌥⌘↩, so that Return alone cannot write. It
  /// does not take ⌘↩: that is the key of "Write to Device…", which opens
  /// the review, and pressed twice it would confirm exactly the reviews
  /// that are to be harder to confirm.
  nonisolated static func confirm(cancelIsDefault: Bool) -> KeyboardShortcut {
    cancelIsDefault ? KeyboardShortcut(.return, modifiers: [.option, .command]) : .defaultAction
  }

  /// The confirming button's help tag while Return is not its key; `nil`
  /// while it is, which the button shows by itself.
  nonisolated static func confirmHelp(cancelIsDefault: Bool) -> String? {
    cancelIsDefault ? "Confirm with ⌥⌘↩. Return cancels." : nil
  }

  /// Whether `event` is Return or Enter coming from a key that is held
  /// down, with whatever modifiers. A held key presses no button of a
  /// review: the key that opened it is still down when it appears.
  @MainActor static func isHeldReturn(_ event: NSEvent) -> Bool {
    event.type == .keyDown && event.isARepeat && returnKeyCodes.contains(event.keyCode)
  }

  /// Return, and Enter on the number pad.
  private nonisolated static let returnKeyCodes: Set<UInt16> = [36, 76]
}

/// Keeps the repeats of a held Return from every button of a review, and
/// of the notice that can follow one (`FirstWriteNoticeBody`), which
/// counts itself in as a review does.
///
/// The key that opens a review is still down when the review appears, and
/// its repeats are key presses like any other: without this, holding ⌘↩ or
/// Return would press a button nobody has looked at. While a review is on
/// screen the repeats are taken out before the application hands them to
/// any window, so no view has to tell a repeat from a press.
@MainActor final class HeldReturnFilter {
  /// The application's own: the one every review on screen counts in.
  static let shared = HeldReturnFilter()

  /// How many reviews are on screen.
  private(set) var reviews = 0
  /// How many held Returns were taken out.
  private(set) var taken = 0
  private var monitor: Any?
  /// Puts a handler into the application's dispatch of key presses, and
  /// takes it out again: AppKit's local monitor, unless a test stands in.
  private let install: @MainActor (@escaping (NSEvent) -> NSEvent?) -> Any?
  private let remove: @MainActor (Any) -> Void

  init(
    install: @escaping @MainActor (@escaping (NSEvent) -> NSEvent?) -> Any? = {
      NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: $0)
    },
    remove: @escaping @MainActor (Any) -> Void = { NSEvent.removeMonitor($0) }
  ) {
    self.install = install
    self.remove = remove
  }

  /// Whether the application's dispatch goes through this filter now:
  /// only while a review is on screen.
  var isInstalled: Bool { monitor != nil }

  func reviewAppeared() {
    reviews += 1
    guard monitor == nil else { return }
    // AppKit calls its monitors on the main thread, as it dispatches.
    monitor = install { [weak self] event in
      guard let self else { return event }
      return self.passed(event)
    }
  }

  func reviewDisappeared() {
    reviews = max(0, reviews - 1)
    guard reviews == 0, let installed = monitor else { return }
    remove(installed)
    monitor = nil
  }

  /// What the application goes on to dispatch: `nil` for a held Return
  /// while a review is on screen, else the event.
  func passed(_ event: NSEvent) -> NSEvent? {
    guard reviews > 0, ReviewKeys.isHeldReturn(event) else { return event }
    taken += 1
    return nil
  }
}

/// What a scroller that stands beside a list takes from it.
///
/// A scroller that is always shown, by the system's setting or with a
/// mouse, takes its width from what the scroll view offers its content. A
/// column header that stands outside the scroll view gives up the same
/// width at its trailing edge, so that it stays over the list's columns.
enum ListScrollerInset {
  /// `outer` is the width the scroll view has and `offered` the width it
  /// offers its content. Nothing until both are known.
  nonisolated static func width(outer: CGFloat, offered: CGFloat) -> CGFloat {
    guard outer > 0, offered > 0 else { return 0 }
    return max((outer - offered).rounded(), 0)
  }
}

/// The sheet as drawn, from a model: title, text and warnings at the top,
/// the list scrolling under its column header, the buttons at the bottom.
struct ReviewSheetBody: View {
  enum Focus: Hashable { case cancel, confirm }

  /// As high as the sheet gets: 86 % of the smallest window (720 pt), so
  /// that it and its buttons stay inside. A longer list scrolls.
  nonisolated static let maximumHeight: CGFloat = 620
  private nonisolated static let sidePadding: CGFloat = 24

  /// Said while the list is no longer what the review opened with.
  /// Confirming then writes nothing and reviews the list as it is now.
  nonisolated static let changedSinceOpened =
    "The settings changed since this review opened. Check the list, then confirm again."

  private let model: ReviewModel
  private let isCurrent: Bool
  private let refusal: String?
  private let confirm: () -> Void
  private let cancel: () -> Void
  private let heldReturns: HeldReturnFilter?
  /// The curve rows whose points show.
  @Binding private var openCurves: Set<ChangeRows.Row.ID>
  /// The list is longer than its place and scrolls.
  @State private var listOverflows = false
  /// The width the scroll view offers the list: less than the sheet's by
  /// a scroller that stands beside the list.
  @State private var listWidth: CGFloat = 0
  @FocusState private var focus: Focus?
  @Environment(\.accessibilitySettings) private var settings

  /// `isCurrent` and `refusal` are the flows': whether the review still
  /// shows what it opened with, and why its last confirmation wrote
  /// nothing. `heldReturns` is where the review counts itself in while it
  /// is on screen: the application's filter, unless another is given.
  init(
    model: ReviewModel, isCurrent: Bool = true, refusal: String? = nil,
    expanded: Binding<Set<ChangeRows.Row.ID>>, heldReturns: HeldReturnFilter? = nil,
    confirm: @escaping () -> Void, cancel: @escaping () -> Void
  ) {
    self.heldReturns = heldReturns
    self.model = model
    self.isCurrent = isCurrent
    self.refusal = refusal
    self._openCurves = expanded
    self.confirm = confirm
    self.cancel = cancel
  }

  /// The line beside the buttons: why the confirming button cannot be
  /// pressed; else that the list changed since the review opened; else
  /// why the last confirmation wrote nothing.
  nonisolated static func reason(
    _ model: ReviewModel, isCurrent: Bool, refusal: String?
  ) -> String? {
    model.confirmDisabledReason ?? (isCurrent ? refusal : changedSinceOpened)
  }

  /// The button the keyboard starts on: the one Return presses.
  nonisolated static func defaultFocus(cancelIsDefault: Bool) -> Focus {
    cancelIsDefault ? .cancel : .confirm
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        heading
        warnings
        columnHeader
      }
      .padding(.horizontal, Self.sidePadding)
      ScrollView {
        list
          .padding(.horizontal, Self.sidePadding)
          .frame(maxWidth: .infinity, alignment: .leading)
          .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
          } action: { width in
            listWidth = width
          }
      }
      // A list that goes on below shows its scroller once, and a line
      // where it is cut.
      .scrollIndicatorsFlash(onAppear: true)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentSize.height > geometry.containerSize.height + 0.5
      } action: { _, overflows in
        listOverflows = overflows
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Settings to write")
      if listOverflows { Divider() }
      buttons
        .padding(.horizontal, Self.sidePadding)
        .padding(.top, 16)
    }
    .padding(.top, 20)
    .padding(.bottom, 16)
    .frame(width: Metrics.reviewSheet)
    .frame(maxHeight: Self.maximumHeight)
    .monospacedDigit()
    .defaultFocus($focus, Self.defaultFocus(cancelIsDefault: model.cancelIsDefault))
    .onAppear { (heldReturns ?? .shared).reviewAppeared() }
    .onDisappear { (heldReturns ?? .shared).reviewDisappeared() }
  }

  // MARK: - Top

  private var heading: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(symbol: model.cancelIsDefault ? Symbols.warning : Symbols.device)
        .font(.system(size: 18))
        .foregroundStyle(model.cancelIsDefault ? Theme.warning : Color.secondary)
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 6) {
        Text(model.title)
          .font(Typography.title)
          .accessibilityAddTraits(.isHeader)
        ForEach(Array(model.paragraphs.enumerated()), id: \.offset) { _, paragraph in
          Text(paragraph)
            .font(Typography.secondary)
            .foregroundStyle(.secondary)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// Before the list, in view and in the order they are read.
  private var warnings: some View {
    ForEach(Array(model.warnings.enumerated()), id: \.offset) { _, warning in
      Banner(text: warning)
        // As high as its lines at the sheet's width, whatever height the
        // sheet has to share out: its ground is not cut to fewer lines.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Metrics.gap)
    }
  }

  private var columnHeader: some View {
    HStack(spacing: Metrics.gap) {
      Text("Setting")
        .frame(maxWidth: .infinity, alignment: .leading)
      Text("On device")
        .frame(width: Metrics.reviewValueColumn, alignment: .leading)
      Text(model.draftColumn)
        .frame(width: Metrics.reviewValueColumn, alignment: .leading)
    }
    .font(Typography.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .frame(height: 16)
    .padding(.top, 12)
    // Over the list's columns, also when a scroller stands beside the list.
    .padding(
      .trailing, ListScrollerInset.width(outer: Metrics.reviewSheet, offered: listWidth))
  }

  // MARK: - List

  private var list: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(model.groups) { group in
        groupTitle(group)
        ForEach(group.rows) { row in
          Divider()
          if let curve = row.curve {
            curveRow(row, curve)
          } else {
            valueRow(row)
          }
          notes(of: row)
          if !row.detail.isEmpty { detail(of: row) }
        }
      }
    }
  }

  private func groupTitle(_ group: ChangeRows.Group) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
      Text(group.title)
        .fontWeight(.semibold)
        .accessibilityAddTraits(.isHeader)
        .layoutPriority(1)
      Spacer(minLength: 0)
      if let effect = group.effect {
        Text(effect)
          .font(Typography.caption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.trailing)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(minHeight: Metrics.row)
    .padding(.top, 4)
  }

  private func valueRow(_ row: ChangeRows.Row) -> some View {
    ReviewColumns(
      label: row.label, old: row.old, new: row.new, oldSwatches: row.oldSwatches,
      newSwatches: row.newSwatches, isOneSentence: ReviewColumns.isOneSentence(row.id)
    )
    .font(Typography.secondary)
    .frame(minHeight: Metrics.row)
    .accessibilityElement(children: .ignore)
    .accessibilityAddTraits(.isStaticText)
    .accessibilityLabel(row.spoken)
  }

  /// One row for the whole curve: both curves drawn across the two value
  /// columns, and a disclosure to the points that differ.
  @ViewBuilder private func curveRow(
    _ row: ChangeRows.Row, _ curve: ChangeRows.CurveChange
  ) -> some View {
    let isOpen = openCurves.contains(row.id)
    Button {
      openCurves.formSymmetricDifference([row.id])
    } label: {
      HStack(spacing: Metrics.gap) {
        HStack(spacing: 4) {
          DisclosureChevron(isOpen: isOpen)
          Text(row.label)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        CurveThumbnail(device: curve.old, draft: curve.new)
          .frame(width: 2 * Metrics.reviewValueColumn + Metrics.gap)
          .padding(.vertical, 4)
      }
      .font(Typography.secondary)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(row.spoken)
    .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    .accessibilityHint("Shows the changed points")
    if isOpen {
      ForEach(curve.points) { point in
        ReviewColumns(label: point.label, old: point.old, new: point.new, labelInset: 20)
          .font(Typography.caption)
          .frame(minHeight: 20)
          .accessibilityElement(children: .ignore)
          .accessibilityAddTraits(.isStaticText)
          .accessibilityLabel(point.spoken)
      }
    }
  }

  /// Under a changed effect: a disclosure to the settings and colours the
  /// new effect has, which are only the draft's.
  @ViewBuilder private func detail(of row: ChangeRows.Row) -> some View {
    let isOpen = openCurves.contains(row.id)
    Button {
      openCurves.formSymmetricDifference([row.id])
    } label: {
      HStack(spacing: 4) {
        DisclosureChevron(isOpen: isOpen)
        Text(row.detailTitle ?? row.label)
          .foregroundStyle(.secondary)
        Spacer(minLength: 0)
      }
      .font(Typography.secondary)
      .frame(minHeight: 20)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(row.detailTitle ?? row.label)
    .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    .accessibilityHint("Shows the new effect’s settings")
    if isOpen {
      ForEach(row.detail) { line in
        ReviewColumns(
          label: line.label, old: line.old, new: line.new, oldSwatches: line.oldSwatches,
          newSwatches: line.newSwatches, labelInset: 20
        )
        .font(Typography.caption)
        .frame(minHeight: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(line.spoken)
      }
    }
  }

  private func notes(of row: ChangeRows.Row) -> some View {
    ForEach(Array(row.notes.enumerated()), id: \.offset) { _, note in
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        if note.isUnproven {
          Image(symbol: Symbols.unproven)
            .accessibilityLabel(UnprovenMarker.title)
        }
        Text(note.text)
          .fixedSize(horizontal: false, vertical: true)
      }
      .font(Typography.caption)
      .foregroundStyle(.secondary)
      .padding(.bottom, 4)
      .accessibilityElement(children: .combine)
    }
  }

  // MARK: - Buttons

  private var buttons: some View {
    HStack(alignment: .center, spacing: Metrics.gap) {
      if let reason = Self.reason(model, isCurrent: isCurrent, refusal: refusal) {
        Text(reason)
          .font(Typography.caption)
          .foregroundStyle(
            model.confirmDisabledReason == nil ? Color.secondary : Theme.blocked(settings)
          )
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      Button("Cancel", action: cancel)
        .keyboardShortcut(ReviewKeys.cancel(cancelIsDefault: model.cancelIsDefault))
        .focused($focus, equals: .cancel)
      Button(model.confirmTitle, action: confirm)
        .keyboardShortcut(ReviewKeys.confirm(cancelIsDefault: model.cancelIsDefault))
        .disabled(model.confirmDisabledReason != nil)
        .focused($focus, equals: .confirm)
        .help(ReviewKeys.confirmHelp(cancelIsDefault: model.cancelIsDefault) ?? "")
    }
  }
}

/// One row of the list in its three columns: the setting, what the device
/// holds, and what it is to hold. A value too long for its column wraps.
struct ReviewColumns: View {
  let label: String
  let old: String
  let new: String
  /// The colours of either side: one colour before its text, a list of
  /// colours over it.
  var oldSwatches: [ChangeRows.Swatch] = []
  var newSwatches: [ChangeRows.Swatch] = []
  var labelInset: CGFloat = 0
  /// The row has no device side and says one sentence over both value
  /// columns (`isOneSentence(_:)`).
  var isOneSentence = false

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
      Text(label)
        .foregroundStyle(.secondary)
        .padding(.leading, labelInset)
        .frame(maxWidth: .infinity, alignment: .leading)
      if isOneSentence {
        value(new, newSwatches, width: Self.bothColumns)
          .fontWeight(.semibold)
      } else {
        value(old, oldSwatches)
        value(new, newSwatches)
          .fontWeight(.semibold)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.vertical, 2)
  }

  /// The zones' order is one sentence, with nothing on the device's side:
  /// its row runs over both value columns. By what the row is, not by an
  /// empty side.
  nonisolated static func isOneSentence(_ id: ChangeRows.Row.ID) -> Bool {
    if case .zoneOrder = id { true } else { false }
  }

  /// The two value columns and the gap between them.
  nonisolated static let bothColumns = 2 * Metrics.reviewValueColumn + Metrics.gap

  /// Between a colour's swatch and its hex.
  static let swatchGap: CGFloat = 4
  /// Over a list's swatches, so that they stand with their own row and not
  /// under the text of the row before.
  static let swatchesTopGap: CGFloat = 4

  /// One side. One colour: its swatch, then its text, on one line. A list
  /// of colours: the swatches in a row, and the text under them.
  @ViewBuilder private func value(
    _ text: String, _ swatches: [ChangeRows.Swatch], width: CGFloat = Metrics.reviewValueColumn
  ) -> some View {
    Group {
      if swatches.count == 1, let swatch = swatches.first {
        HStack(alignment: .center, spacing: Self.swatchGap) {
          ReviewSwatch(swatch: swatch)
          Text(text)
        }
      } else {
        VStack(alignment: .leading, spacing: 2) {
          if !swatches.isEmpty {
            HStack(spacing: 2) {
              ForEach(Array(swatches.enumerated()), id: \.offset) { _, swatch in
                ReviewSwatch(swatch: swatch)
              }
            }
            .padding(.top, Self.swatchesTopGap)
          }
          Text(text)
        }
      }
    }
    .frame(width: width, alignment: .leading)
  }
}

/// A colour of a row: 16 by 12 with an outline; hatched for a colour the
/// app cannot draw. The text beside it says the colour, so it is no
/// element of its own.
struct ReviewSwatch: View {
  let swatch: ChangeRows.Swatch
  @Environment(\.accessibilitySettings) private var settings

  static let size = CGSize(width: 16, height: 12)
  private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 2) }

  var body: some View {
    ZStack {
      switch swatch {
      case .colour(let rgb): shape.fill(Color(rgb))
      case .unknown:
        Hatch().stroke(.secondary, lineWidth: settings.increaseContrast ? 2 : 1)
          .clipShape(shape)
      }
      shape.strokeBorder(
        Theme.ledOutline(settings), lineWidth: 1)
    }
    .frame(width: Self.size.width, height: Self.size.height)
    .accessibilityHidden(true)
  }
}

/// The mark of a row that opens: pointing right, and down once it is open.
private struct DisclosureChevron: View {
  let isOpen: Bool

  var body: some View {
    Path { path in
      path.move(to: CGPoint(x: 6, y: 4))
      path.addLine(to: CGPoint(x: 10, y: 8))
      path.addLine(to: CGPoint(x: 6, y: 12))
    }
    .stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    .frame(width: 16, height: 16)
    .rotationEffect(.degrees(isOpen ? 90 : 0))
    .accessibilityHidden(true)
  }
}
