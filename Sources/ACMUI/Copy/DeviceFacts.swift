import Foundation
import QuadroAppCore
import QuadroKit

/// What the copy needs to know of one device, as a value: pure functions
/// take it instead of the model.
public struct DeviceFacts: Equatable, Sendable {
  public var serial: String
  public var state: DeviceState
  public var isAttached: Bool
  public var liveIsStale: Bool
  public var settingsReadAt: Date?
  public var lastReportAt: Date?
  /// The unwritten changes as the person counts them (`countedChanges`).
  public var changeCount: Int
  public var label: String?
  public var firmwareUnverified: Bool
  /// The firmware of the last read, for the sentence that names it.
  public var firmware: Int?
  public var deviceChangedWhileAway: Bool
  public var hasFailure: Bool
  /// The failed write left the backup it took, to restore from.
  public var hasAutomaticBackup: Bool
  public var unsavedReports: Set<WriteStage>
  /// The waits of a write to this device, from the environment its model
  /// writes with: what a stated duration is added up from.
  public var saveDelay = AppEnvironment.defaultSaveDelay
  public var settleTime = AppEnvironment.defaultSettleTime
  /// The app was started read-only: the device is read and sent nothing
  /// (`DeviceModel.isReadOnly`).
  public var isReadOnly = false
  /// The restore that was begun on the device and is not known to have
  /// ended (`DeviceModel.unfinishedRestore`); `nil` without one. While
  /// there is one the row above the pages is about it, whatever the record
  /// of unconfirmed saves holds.
  public var unfinishedRestore: UnfinishedRestore?
  /// The first moment of the day it is now, in the environment's time zone:
  /// a time of another day is shown with its date. `nil` when the facts
  /// were made without a clock; a time then stands alone. It is the day and
  /// not the moment, so that facts of one day are equal.
  public var today: Date?
  /// How many devices the app lists. With more than one, an alert about
  /// this one says which it is about.
  public var listedDevices = 1
  /// No other listed device carries this one's label. Where one does, an
  /// alert that leads with the label adds the serial.
  public var labelIsUnique = true
  /// What the alert about the failed write on record says of the device,
  /// which the "Save not confirmed" row says too. The flows know it
  /// (`FlowController.saveStanding`): facts made without them say nothing.
  public var saveStanding: FailureCopy.SaveStanding
  /// The record of unconfirmed saves cannot be read, as the model says
  /// (`DeviceModel.pendingRecordIsDamaged`): the reports count as unsaved
  /// for that reason, and without a failed write of this run the app knows
  /// of no save that was not confirmed.
  public var pendingRecordUnreadable: Bool

  /// The device is attached and its last read succeeded: what was read of
  /// it can be said of it now. `false` while it is away, being read, or
  /// back with a read that failed.
  public var isRead: Bool {
    guard isAttached else { return false }
    switch state {
    case .inSync, .draftPending, .writing, .verifyFailed, .writeIncomplete: return true
    case .offline, .connecting, .unreadable: return false
    }
  }

  /// A report was sent without a confirmed save, and no write is running.
  public var saveNotConfirmed: Bool {
    if case .writing = state { return false }
    return !unsavedReports.isEmpty
  }

  public init(
    serial: String, state: DeviceState, isAttached: Bool, liveIsStale: Bool,
    settingsReadAt: Date?, lastReportAt: Date?, changeCount: Int, label: String?,
    firmwareUnverified: Bool, deviceChangedWhileAway: Bool, hasFailure: Bool,
    hasAutomaticBackup: Bool, unsavedReports: Set<WriteStage>,
    saveStanding: FailureCopy.SaveStanding = .unknown, pendingRecordUnreadable: Bool = false
  ) {
    self.serial = serial
    self.state = state
    self.isAttached = isAttached
    self.liveIsStale = liveIsStale
    self.settingsReadAt = settingsReadAt
    self.lastReportAt = lastReportAt
    self.changeCount = changeCount
    self.label = label
    self.firmwareUnverified = firmwareUnverified
    self.deviceChangedWhileAway = deviceChangedWhileAway
    self.hasFailure = hasFailure
    self.hasAutomaticBackup = hasAutomaticBackup
    self.unsavedReports = unsavedReports
    self.saveStanding = saveStanding
    self.pendingRecordUnreadable = pendingRecordUnreadable
  }

  /// The facts of `device` now; its label is the one `model` keeps for it.
  /// `standing` is the flows' (`FlowController.saveStanding`); without it
  /// nothing is said of what a device with an unconfirmed save holds.
  @MainActor public init(
    _ device: DeviceModel, in model: AppModel, standing: FailureCopy.SaveStanding = .unknown
  ) {
    self.init(
      serial: device.id, state: device.state, isAttached: device.isAttached,
      liveIsStale: device.liveIsStale, settingsReadAt: device.settingsReadAt,
      lastReportAt: device.lastReportAt, changeCount: device.draft.changes.countedChanges,
      label: model.labels.label(for: device.id), firmwareUnverified: device.firmwareUnverified,
      deviceChangedWhileAway: device.deviceChangedWhileAway, hasFailure: device.failure != nil,
      hasAutomaticBackup: device.failure?.backup != nil, unsavedReports: device.unsavedReports,
      saveStanding: standing,
      pendingRecordUnreadable: device.pendingRecordIsDamaged)
    firmware = device.snapshot?.status.firmware
    saveDelay = device.saveDelay
    settleTime = device.settleTime
    isReadOnly = device.isReadOnly
    unfinishedRestore = device.unfinishedRestore
    listedDevices = model.devices.count
    if let label, !label.isEmpty {
      labelIsUnique = !model.devices.contains {
        $0.id != device.id && model.labels.label(for: $0.id) == label
      }
    }
  }

  /// The facts of `device` for what is shown of it in `root`'s window, with
  /// what the flows know of its failed write.
  @MainActor public init(_ device: DeviceModel, in root: AppRoot) {
    self.init(device, in: root.model, standing: root.flows.saveStanding(of: device))
    today = root.today
  }
}

/// What the copy and the commands need to know of one draft, as a value.
public struct DraftFacts: Equatable, Sendable {
  public var isDirty: Bool
  public var isLocked: Bool
  public var hasBlocks: Bool
  public var canUndo: Bool
  public var canRedo: Bool
  public var undoLabel: EditLabel?
  public var redoLabel: EditLabel?

  public init(
    isDirty: Bool, isLocked: Bool, hasBlocks: Bool, canUndo: Bool, canRedo: Bool,
    undoLabel: EditLabel?, redoLabel: EditLabel?
  ) {
    self.isDirty = isDirty
    self.isLocked = isLocked
    self.hasBlocks = hasBlocks
    self.canUndo = canUndo
    self.canRedo = canRedo
    self.undoLabel = undoLabel
    self.redoLabel = redoLabel
  }

  @MainActor public init(_ draft: Draft) {
    self.init(
      isDirty: draft.isDirty, isLocked: draft.isLocked, hasBlocks: draft.hasBlocks,
      canUndo: draft.canUndo, canRedo: draft.canRedo, undoLabel: draft.undoLabel,
      redoLabel: draft.redoLabel)
  }
}

extension DraftIssue {
  /// A warning that the fan can stop or will not run: a review that would
  /// bring one makes Cancel its default.
  public var stopsTheFan: Bool {
    switch kind {
    case .rule(.canStop), .rule(.willNotRun): true
    case .rule, .doesNotFit: false
    }
  }
}
