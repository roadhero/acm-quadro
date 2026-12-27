import Observation
import QuadroKit

/// The state of one window that is not the devices': route, presentations,
/// selection and the field being edited.
@MainActor @Observable public final class WindowState {
  /// The page the window shows; `nil` with no device.
  public var route: Route?
  /// The serials of the devices whose pages are listed in the sidebar.
  public var expanded: Set<String> = []
  public var sheet: SheetRoute?
  /// The alert on screen. The ones enqueued after it wait their turn.
  public private(set) var alert: AlertRoute?
  public var popover: PopoverRoute?
  /// The rows of the open review whose detail shows: a changed curve's
  /// points. Emptied when the review closes.
  public var expandedReviewRows: Set<ChangeRows.Row.ID> = []
  public var curve = CurveSelection()
  /// The Lighting page's selection of each device that has one other
  /// than the first zone, playing. No page switch, re-read, reconnection
  /// or write clears it; a device that is no longer listed takes its own
  /// with it.
  private var lighting: [String: LightingSelection] = [:]

  /// The Lighting page's selection for the device with `serial`.
  /// Its zone is always one a device has, whatever was set.
  public func lightingSelection(of serial: String) -> LightingSelection {
    var selection = lighting[serial] ?? LightingSelection()
    selection.zone = min(max(selection.zone, 0), Lighting.recordCount - 1)
    return selection
  }

  /// "Preview at": the value the preview is asked to show a source at, in
  /// the source's whole units, by device and source. The window's alone:
  /// no part of the draft, not undone, in no review, and never sent.
  private var previewValues: [String: [UInt16: Int]] = [:]

  /// The devices whose preview Reduce Motion holds still until Play. The
  /// window's, so that the card's button and the menu's item see and let
  /// go of the same hold. What was chosen with Play and Pause is kept
  /// beside it and not rewritten by it.
  private var heldPreviews: Set<String> = []

  public func previewIsHeld(on serial: String) -> Bool { heldPreviews.contains(serial) }

  public func setPreviewHeld(_ isHeld: Bool, on serial: String) {
    if isHeld { heldPreviews.insert(serial) } else { heldPreviews.remove(serial) }
  }

  public func previewValue(of source: LightSource, on serial: String) -> Int? {
    previewValues[serial]?[source.raw]
  }

  /// `nil` goes back to the source's own reading.
  public func setPreviewValue(_ value: Int?, of source: LightSource, on serial: String) {
    previewValues[serial, default: [:]][source.raw] = value
  }

  public func setLightingSelection(_ selection: LightingSelection, of serial: String) {
    lighting[serial] = selection == LightingSelection() ? nil : selection
  }
  public var notice: PageNotice?
  /// The backup the Device page marks, by id. It may name one that is no
  /// longer stored: whoever reads it looks the backup up. Kept from page to
  /// page of one device, and cleared when another device is shown.
  public var selectedBackup: Backup.ID?
  /// What the open preset sheet holds: the name typed into it and the
  /// preset picked. `PresetActions` empties it when it opens a sheet and
  /// when a sheet is confirmed or cancelled; a sheet the window closes
  /// for a device that is gone leaves it, for the next opening to empty.
  public var presetEntry = PresetEntry()
  /// The control the page showing is asked to move the focus to.
  public var pendingFocus: FocusTarget?
  /// Set once the person has agreed to quit with work undone. Whoever reads
  /// it to let a quit through sets it back to `false`; nothing here does.
  public var quitConfirmed = false
  /// The question about quitting under a write that is past the time it
  /// may take, while it is asked: the reports on record as sent without a
  /// confirmed save. The write sheet asks it itself. It is no alert of the
  /// window: those wait under a sheet, and behind one another.
  public var quitUnderWrite: Set<WriteStage>?
  /// Whether a field holds typed text that is not yet in the draft. Kept
  /// current by `noteTyping()`, which a field calls whenever its text or
  /// the draft's changes; observable, unlike `hasTypedText`.
  public private(set) var hasPendingEdit = false
  /// Whether a field is registered as the one being edited, and whether
  /// that field keeps its own undo: one that is no part of the draft, such
  /// as the device's label. Observable, for the menus.
  public private(set) var hasRegisteredEdit = false
  public private(set) var registeredEditOwnsUndo = false
  /// Whether the last thing done to the registered field was an Undo that
  /// went to it. Redo is then the field's too, also when the undo left it
  /// with the draft's text. It ends with text typed into the field, with
  /// anything that enters the field's text first (a command, a step, a
  /// page), and with the field. Observable, for the menus.
  public private(set) var fieldHoldsRedo = false
  /// Whether the system's panel for choosing a file is up over the window.
  /// The menus then behave as under a sheet.
  public var isChoosingFile = false

  /// Names one registration of a field, so that a field can only withdraw
  /// its own.
  public struct EditToken: Hashable, Sendable {
    fileprivate let number: UInt64
  }

  private struct PendingEdit {
    var token: EditToken
    var commit: @MainActor () -> Void
    var hasTypedText: @MainActor () -> Bool
    var keepsRefusedText: @MainActor () -> Bool
    var ownsUndo: Bool
    var displaced: @MainActor () -> Void
  }

  @ObservationIgnored private var pendingEdit: PendingEdit? {
    didSet {
      let isRegistered = pendingEdit != nil
      let ownsUndo = pendingEdit?.ownsUndo ?? false
      if isRegistered != hasRegisteredEdit { hasRegisteredEdit = isRegistered }
      if ownsUndo != registeredEditOwnsUndo { registeredEditOwnsUndo = ownsUndo }
    }
  }
  @ObservationIgnored private var registrations: UInt64 = 0
  @ObservationIgnored private var isCommitting = false
  /// The alerts behind the one on screen, in their order. Read by a test,
  /// to say what was waiting when an alert did not come.
  @ObservationIgnored private(set) var waitingAlerts: [AlertRoute] = []

  public init() {}

  // MARK: - The field being edited

  /// Called by a field when it gains the focus. It replaces the registration
  /// of the field that had the focus before.
  ///
  /// A field unregisters when it loses the focus and in `onDisappear`; a
  /// registration is also dropped when its page is left. `commit` must be
  /// idempotent: it can run more than once for the same text.
  ///
  /// `ownsUndo` is for a field whose text is no part of the draft: Undo and
  /// Redo then go to the field for as long as it is edited, typed text or
  /// not, and never to the draft.
  ///
  /// `displaced` is called when the registration ends by anything but the
  /// field's own `unregisterEdit`: another field registered, or the page
  /// was left. The window asks the field nothing from then on, so a field
  /// that still holds text nobody will enter gives it up there.
  ///
  /// `keepsRefusedText` is for a field whose text is no part of the draft
  /// and so is never typed text of the draft: whether it holds text that
  /// its last commit could not store. Quitting would lose it.
  public func registerEdit(
    commit: @escaping @MainActor () -> Void,
    hasTypedText: @escaping @MainActor () -> Bool,
    ownsUndo: Bool = false,
    keepsRefusedText: @escaping @MainActor () -> Bool = { false },
    displaced: @escaping @MainActor () -> Void = {}
  ) -> EditToken {
    registrations += 1
    let token = EditToken(number: registrations)
    replaceRegistration(
      with: PendingEdit(
        token: token, commit: commit, hasTypedText: hasTypedText,
        keepsRefusedText: keepsRefusedText, ownsUndo: ownsUndo, displaced: displaced))
    return token
  }

  /// Whether `token` names the field the window asks now.
  public func isRegistered(_ token: EditToken) -> Bool {
    pendingEdit?.token == token
  }

  /// Called by a field when it loses the focus. A field hears of that after
  /// the next one has registered, so a token that is no longer the current
  /// one changes nothing.
  public func unregisterEdit(_ token: EditToken) {
    guard pendingEdit?.token == token else { return }
    pendingEdit = nil
    endFieldRedo()
    noteTyping()
  }

  /// Brings `hasPendingEdit` in line with the registered field. A field
  /// calls it after anything that may have changed whether its text is the
  /// draft's: typing, a commit, a cancel, a step, a change of the draft.
  public func noteTyping() {
    let holdsText = hasTypedText
    if holdsText != hasPendingEdit { hasPendingEdit = holdsText }
    // Text in the field again: typed, or brought back by the Redo. Not
    // the field's own word that the Undo left it at the draft's text,
    // which comes after `noteFieldUndo()`.
    if holdsText { endFieldRedo() }
  }

  /// Called after an Undo was sent to the field being edited: see
  /// `fieldHoldsRedo`.
  public func noteFieldUndo() {
    if pendingEdit != nil, !fieldHoldsRedo { fieldHoldsRedo = true }
  }

  private func endFieldRedo() {
    if fieldHoldsRedo { fieldHoldsRedo = false }
  }

  /// Whether the registered field holds text that is not yet in the draft;
  /// `false` with no field registered. Not observable: a view that reads it
  /// is not redrawn when a field registers or unregisters, so it is asked
  /// at the moment a command runs.
  public var hasTypedText: Bool {
    pendingEdit?.hasTypedText() ?? false
  }

  /// Whether the registered field holds text that is no part of the draft
  /// and that its last commit could not store; `false` with no field
  /// registered. Asked, like `hasTypedText`, at the moment it matters.
  public var keepsRefusedText: Bool {
    pendingEdit?.keepsRefusedText() ?? false
  }

  /// Writes the registered field's text to the draft. Called before any
  /// navigation, command or sheet, so none of them acts on a draft that
  /// lacks what the person typed.
  ///
  /// A commit that itself navigates or asks for another commit does not run
  /// a second time inside the first.
  public func commitPendingEdit() {
    guard !isCommitting, let pendingEdit else { return }
    endFieldRedo()
    isCommitting = true
    defer {
      isCommitting = false
      noteTyping()
    }
    pendingEdit.commit()
  }

  // MARK: - Navigation

  /// Shows `page` of the device `serial`, or of the device showing now, and
  /// asks the page to focus `focusing`. Without either device nothing
  /// changes.
  ///
  /// The pending edit is committed first. If that commit is refused, leaving
  /// a refusal notice that was not there before, the navigation is
  /// cancelled, so the person reads the refusal on the page where it
  /// happened. Leaving a page drops the registration of its field.
  public func show(_ page: Page, on serial: String? = nil, focusing: FocusTarget? = nil) {
    let noticeBefore = notice
    commitPendingEdit()
    if case .refused = notice, notice != noticeBefore { return }
    guard let serial = serial ?? route?.serial else { return }
    let destination = Route(serial: serial, page: page)
    if destination != route { replaceRegistration(with: nil) }
    select(destination)
    pendingFocus = focusing
  }

  /// "Show": asks for `target` where it is. A field of another page than
  /// the one showing is asked for on its own page, as `show` goes there;
  /// anything else on the page that is showing, which stays.
  public func reveal(_ target: FocusTarget) {
    if case .field(let field) = target, let route, FieldLabels.page(of: field) != route.page {
      show(FieldLabels.page(of: field), focusing: target)
    } else {
      pendingFocus = target
    }
  }

  /// Brings the window in line with the devices the app lists, `devices`
  /// being their serials in the sidebar's order. An offline device is still
  /// listed and keeps everything. For a device that is no longer listed,
  /// its sheet, with what the sheet held, and its alerts go; if it was the
  /// one showing, so do its route, its page state and the pending edit,
  /// and the first device's first page is shown.
  public func reconcile(with devices: [String]) {
    expanded.formIntersection(devices)
    if let serial = sheet?.serial, !devices.contains(serial) {
      sheet = nil
      expandedReviewRows = []
      presetEntry = PresetEntry()
      quitUnderWrite = nil
    }
    removeAlerts { alert in alert.serial.map { !devices.contains($0) } ?? false }
    lighting = lighting.filter { devices.contains($0.key) }
    previewValues = previewValues.filter { devices.contains($0.key) }
    heldPreviews.formIntersection(devices)

    if let shown = route, devices.contains(shown.serial) { return }
    replaceRegistration(with: nil)
    if let first = devices.first {
      select(Route(serial: first, page: .fan(0)))
    } else if route != nil {
      route = nil
      selectedBackup = nil
      clearPageState()
    }
  }

  // MARK: - Alerts

  /// Shows `alert` now, or after the ones before it are dismissed. One equal
  /// to the last in line is already going to be said and is not added.
  public func enqueue(_ alert: AlertRoute) {
    guard alert != (waitingAlerts.last ?? self.alert) else { return }
    if self.alert == nil {
      self.alert = alert
    } else {
      waitingAlerts.append(alert)
    }
  }

  /// Takes the alert off the screen and shows the next one waiting.
  public func dismissAlert() {
    alert = waitingAlerts.isEmpty ? nil : waitingAlerts.removeFirst()
  }

  /// Takes every alert `isGone` holds of out of the line, the one on
  /// screen included. The others keep their order, and an alert on screen
  /// that stays is not touched.
  public func removeAlerts(where isGone: (AlertRoute) -> Bool) {
    waitingAlerts.removeAll(where: isGone)
    if let alert, isGone(alert) { dismissAlert() }
  }

  // MARK: - Private

  /// Makes `next` the registration and tells the field that held it.
  private func replaceRegistration(with next: PendingEdit?) {
    let previous = pendingEdit
    pendingEdit = next
    endFieldRedo()
    previous?.displaced()
    noteTyping()
  }

  private func select(_ route: Route) {
    if route.serial != self.route?.serial { selectedBackup = nil }
    self.route = route
    expanded.insert(route.serial)
    clearPageState()
  }

  /// What belongs to the page that was showing.
  private func clearPageState() {
    notice = nil
    curve = CurveSelection()
    popover = nil
    pendingFocus = nil
  }
}

extension SheetRoute {
  /// The device the sheet is about; `nil` for a sheet about none.
  fileprivate var serial: String? {
    switch self {
    case .review(let serial, _), .writing(let serial, _), .savePreset(let serial, _),
      .firstWriteNotice(let serial, _, _), .saveLightPreset(let serial):
      serial
    case .renamePreset, .deletePreset, .renameLightPreset, .deleteLightPreset: nil
    }
  }
}

extension AlertRoute {
  /// The device the alert is about; `nil` for an alert about none.
  fileprivate var serial: String? {
    switch self {
    case .verifyFailed(let serial), .disconnected(let serial), .writeFailed(let serial),
      .reconnected(let serial, _):
      serial
    // The question is about the device the backup would go onto.
    case .crossUnit(let confirmation): confirmation.targetSerial
    // One about a try that sent nothing names its device, if at all, in a
    // payload only the flows read: they take it out (`devicesChanged`).
    case .backupFailed, .nothingSent, .deleteBackup, .quit, .openOnHardware,
      .notOpenedOnHardware:
      nil
    }
  }
}
