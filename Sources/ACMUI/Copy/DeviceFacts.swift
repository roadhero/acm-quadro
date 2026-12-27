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
  /// The device's draft holds settings: it was read before. While such a
  /// device is read again its pages stay as they are.
  public var hasSettings = false
  /// The device is read again while its settings stay on show
  /// (`DeviceModel.isReadingAgain`): Read Again, or the read before a
  /// review.
  public var isReadingAgain = false
  /// A status report has arrived from the device (`DeviceModel.live`).
  /// Without one there are no readings, however fresh.
  public var hasReadings = true
  /// When the backup was taken that an earlier run put on record as the
  /// one from before the write that left a save unconfirmed, and that the
  /// store still has and loads (`DeviceModel.automaticBackup` with no
  /// failure of this run). `nil` without one.
  public var backupOnRecordDate: Date?
  /// When the backup was taken that the record names and the store no
  /// longer has (`DeviceModel.automaticBackupGoneDate`); `nil` otherwise.
  public var backupGoneDate: Date?

  /// The readings of a device that is attached and read are not to be
  /// gone by: none has arrived, or they stopped arriving. A device that is
  /// away or being read is said to be that, and not this.
  public var readingsAreStale: Bool { isRead && (liveIsStale || !hasReadings) }

  /// The sentence for it (`DeviceStateCopy.noReadingsSince`); `nil` while
  /// the readings are renewed.
  public func readingsRefusal(locale: Locale, timeZone: TimeZone) -> String? {
    guard readingsAreStale else { return nil }
    guard hasReadings, let last = lastReportAt else {
      return DeviceStateCopy.noReadingsSince(nil)
    }
    return DeviceStateCopy.noReadingsSince(
      SubtitleCopy.readTime(last, today: today, locale: locale, timeZone: timeZone))
  }

  /// A write of the draft waits for readings: the settings were chosen
  /// against readings that are no longer the device's. Never the writes
  /// that put settings where they belong whatever the readings say: Write
  /// Again…, finishing a restore, going back to a backup.
  public func readingsHoldTheDraftsWrite(draftIsDirty: Bool, hasPendingEdit: Bool) -> Bool {
    guard readingsAreStale, draftIsDirty || hasPendingEdit else { return false }
    if let restore = unfinishedRestore, case .finishable = restore.standing, !hasPendingEdit {
      return false
    }
    return true
  }
  public var listedDevices = 1
  /// No other listed device carries this one's label. Where one does, an
  /// alert that leads with the label adds the serial.
  public var labelIsUnique = true
  /// What the alert about the failed write on record says of the device,
  /// which the "Save not confirmed" row says too. The flows know it
  /// (`FlowController.saveStanding`): facts made without them say nothing.
  public var saveStanding: FailureCopy.SaveStanding
  /// The write whose save is not confirmed changed the lighting, as the
  /// flows know (`FlowController.unconfirmedWriteChangedLighting`): what is
  /// said of the settings the device has then adds a sentence on the
  /// lights. `false` without a record of that write.
  public var unconfirmedWriteChangedLighting = false
  /// What going back to the backup from before the write does with the
  /// draft, as the flows know (`FlowController.draftOnGoingBack`). `.kept`
  /// without them. `.keptRestoreAbandoned` and
  /// `.keptRestoreOnRecordAbandoned` keep the draft too, and end a restore
  /// that was not finished.
  public var draftOnGoingBack = DraftOnGoingBack.kept
  /// Going back leaves the settings of the draft's failed write as changes
  /// of the draft, as the model says
  /// (`DeviceModel.failedWritesSettingsStayOnGoingBack`): said where the
  /// draft shows no change now.
  public var failedWritesSettingsStayOnGoingBack = false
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
      lastReportAt: device.lastReportAt,
      changeCount: device.draft.changes.countedChanges(in: device.draft.content),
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
    hasSettings = device.draft.content != nil
    isReadingAgain = device.isReadingAgain
    hasReadings = device.live != nil
    backupOnRecordDate = device.automaticBackupIsFromEarlierRun ? device.automaticBackup?.date : nil
    backupGoneDate = device.automaticBackupGoneDate
    failedWritesSettingsStayOnGoingBack = device.failedWritesSettingsStayOnGoingBack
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
    unconfirmedWriteChangedLighting = root.flows.unconfirmedWriteChangedLighting(on: device)
    draftOnGoingBack = root.flows.draftOnGoingBack(on: device)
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
