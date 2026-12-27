import QuadroAppCore
import QuadroKit

/// One page of a device, in the order of the View menu's keys. Fans are
/// 0-based.
public enum Page: Hashable, Sendable {
  case fan(Int)
  case sensors, lighting, device
}

/// Whether the Lighting page is offered: listed in the sidebar and in the
/// View menu, with the Lighting menu beside it. One place, so that a
/// release that must go without the page can be made by one line.
public enum LightingPageOffer {
  public static let isOn = true
}

/// What the Lighting page shows that is the window's and not the draft's:
/// which zone the editor is on, 0-based, and whether the preview plays.
/// Kept across a re-read, a reconnection and a write; not undone.
public struct LightingSelection: Equatable, Sendable {
  public var zone = 0
  public var isPlaying = true

  public init(zone: Int = 0, isPlaying: Bool = true) {
    self.zone = zone
    self.isPlaying = isPlaying
  }
}

/// A page of one device: what the sidebar selects.
public struct Route: Hashable, Sendable {
  public var serial: String
  public var page: Page

  public init(serial: String, page: Page) {
    self.serial = serial
    self.page = page
  }
}

/// One line for the status row that is about the last action, not the draft.
/// A refusal `ofTypedValue` is headed "Not accepted."; any other carries its
/// own sentence and no head.
public enum PageNotice: Equatable, Sendable {
  case refused(String, ofTypedValue: Bool = false)
  case info(String)
}

/// The curve points the chart and the table mark, 0-based.
public struct CurveSelection: Equatable, Sendable {
  public var selected: Int?
  public var hovered: Int?
  public var dragging: Int?

  public init(selected: Int? = nil, hovered: Int? = nil, dragging: Int? = nil) {
    self.selected = selected
    self.hovered = hovered
    self.dragging = dragging
  }
}

/// What a review sheet asks to confirm.
public enum ReviewKind: Equatable, Sendable {
  case draft, resave
  case restore(RestoreConfirmation)
  case automaticRestore
}

public enum SheetRoute: Equatable, Sendable {
  case review(serial: String, ReviewKind)
  case writing(serial: String, WritePlan)
  /// The notice before the first write to hardware, between the confirmed
  /// review of that kind and anything being sent. `lighting` is whether
  /// that write changes the lighting, as it was found when the notice was
  /// put up: the notice says so, and is accepted for what it said.
  case firstWriteNotice(serial: String, ReviewKind, lighting: Bool = false)
  case savePreset(serial: String, fan: Int)
  case renamePreset, deletePreset
  /// The three sheets of the lighting presets.
  case saveLightPreset(serial: String)
  case renameLightPreset, deleteLightPreset
}

public enum PopoverRoute: Equatable, Sendable {
  case changes, issues, autoSetup
  case unproven(FieldID)
  case nameError(FieldID, String)
}

/// Why quitting or closing asks first: `changes` carries the number of
/// unwritten changes.
public enum QuitPrompt: Equatable, Sendable {
  case changes(Int)
  case unsavedReportsOnly
  /// A write has run past the time it may take and has not ended. `unsaved`
  /// are the reports on record as sent without a confirmed save.
  case writeOverdue(unsaved: Set<WriteStage>)
}

public enum AlertRoute: Equatable, Sendable {
  case verifyFailed(serial: String)
  case disconnected(serial: String)
  case writeFailed(serial: String)
  case reconnected(serial: String, holdsNewSettings: Bool)
  case backupFailed(String)
  case nothingSent(String)
  case crossUnit(RestoreConfirmation)
  case deleteBackup(Backup, permanently: Bool)
  case quit(QuitPrompt)
  /// Asked on the demo device before the app is opened again on real
  /// devices, to write or, with `readOnly`, only to read.
  case openOnHardware(readOnly: Bool)
  /// The app was asked to open on real devices and did not; with
  /// `bundleMissing`, because its bundle is no longer where it was.
  case notOpenedOnHardware(bundleMissing: Bool)
}

/// What a button of an alert, or of the "Save not confirmed" row, asks for.
public enum AlertAction: Equatable, Sendable {
  case dismiss, restoreAutomaticBackup, writeAgain, reviewChanges, showBackupFolder
  case continueToReview, deleteBackup, quit
  /// Opens the app again on real devices and, once it is open, quits this
  /// one.
  case openOnHardware(readOnly: Bool)
}
