import QuadroAppCore
import QuadroKit

/// One page of a device, in the order of ⌘1…⌘6. Fans are 0-based.
public enum Page: Hashable, Sendable {
  case fan(Int)
  case sensors, device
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
  /// review of that kind and anything being sent.
  case firstWriteNotice(serial: String, ReviewKind)
  case savePreset(serial: String, fan: Int)
  case renamePreset, deletePreset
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
}

/// What a button of an alert, or of the "Save not confirmed" row, asks for.
public enum AlertAction: Equatable, Sendable {
  case dismiss, restoreAutomaticBackup, writeAgain, reviewChanges, showBackupFolder
  case continueToReview, deleteBackup, quit
}
