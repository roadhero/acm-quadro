import Foundation
import Observation
import QuadroKit
import Synchronization

/// Why a device that is attached cannot be shown or written.
public enum UnreadableReason: Equatable, Sendable {
  /// Its config or names failed validation.
  case malformed(ReportError)
  /// It did not answer; the payload describes the failure.
  case readFailed(String)
}

public enum DeviceState: Equatable, Sendable {
  /// Attached, and being read.
  case connecting
  case inSync, draftPending
  case writing(WriteProgress)
  /// A write ended without its save being confirmed; details in `failure`.
  /// `.writeIncomplete` without a `failure` is a write an earlier run of the
  /// app left unconfirmed.
  case verifyFailed, writeIncomplete
  case unreadable(UnreadableReason)
  /// Not attached; the last read and the draft are kept.
  case offline
}

/// A write that reached the device and did not end with everything it was
/// to send in a confirmed save.
public struct WriteFailure: Equatable, Sendable {
  /// What went wrong at `lastStep`.
  public enum Kind: Equatable, Sendable {
    /// A read-back was a valid report and differed from what was sent.
    /// `mismatches` names the fields; it is empty when the two differ only
    /// in bytes that belong to no field.
    case mismatch
    /// The read-back at a verifying step failed, or was not a valid report:
    /// nothing could be compared.
    case readBackFailed
    /// A set or a save was rejected or threw, or the wait before the save
    /// was cut short. `lastStep` says which. At `.writing` the set threw.
    /// At `.waiting` the save was never sent. At `.saving` the save threw,
    /// and the device may or may not have taken it.
    case sendFailed
    /// A call was answered as by a device that has gone. `disconnected` is
    /// `true` with this kind and with no other. A device that answers the
    /// read after the failure all the same leaves a `deviceEqualsBackup`
    /// that is not `nil`.
    case disconnected
    /// The report was not sent: its pass ended at the read or the backup
    /// it starts with. Only the names pass of a write whose config pass
    /// stored its report ends so with a failure; `lastStep` is `.reading`
    /// or `.backingUp`.
    case notSent
  }

  /// The report whose pass failed. `.names` means the config pass before it
  /// succeeded, when there was one: the device holds and has stored the new
  /// config.
  public var report: WriteStage
  /// The last step of that pass that started. From `.writing` on, the
  /// device may hold the new report without having stored it; before, that
  /// report was not sent.
  public var lastStep: WriteStep
  /// What the device held before the write, in both reports: the backup
  /// the write's first pass took, or found in the store already. It is in
  /// the store.
  public var backup: Backup
  public var disconnected: Bool
  public var message: String
  /// After a failed verify: `old` is what was sent, `new` what the device
  /// answered. Empty when the answer was not a valid report.
  public var mismatches: [FieldChange]
  /// What went wrong. `.mismatch` whenever `mismatches` is not empty, and
  /// `.disconnected` exactly when `disconnected`.
  public var kind: Kind
  /// Whether what the device has in permanent memory may differ from
  /// `backup` after this failure, so that a power loss may change the
  /// device even when `deviceEqualsBackup` is `true`.
  ///
  /// `deviceEqualsBackup == true && !storedMayDifferFromBackup` means the
  /// device is running `backup` and has it stored.
  ///
  /// It is `true` when a report that was set without a confirmed save
  /// before this call still is after it: the device then ran settings it
  /// had not stored, and `backup` holds those. It is `true` as well after
  /// a restore of the automatic backup that left any report without a
  /// confirmed save: the device then holds `backup` because that call set
  /// it. And it is `true` whenever the pass that failed had sent its save
  /// (`lastStep` is `.saving` or `.verifyingSave`): the save was not
  /// confirmed, so nothing says what the device stored. `true` does not say
  /// that the stored settings differ, only that the model cannot rule it
  /// out.
  public var storedMayDifferFromBackup: Bool
  /// Whether the device held, in both reports, exactly what `backup` holds
  /// when the model read it after the failure. `nil` when no read succeeded
  /// after the failure: the device was gone, did not answer or answered
  /// with a report that is not valid, the call was cancelled, or the
  /// failure is one after which the model does not read (`kind` is
  /// `.notSent`, or `.disconnected` with a `lastStep` before `.writing`,
  /// or the session gave a call up at its deadline).
  ///
  /// It is the answer of that one read, taken when the failure was
  /// recorded. A failure that stays on record through later reads, a
  /// detach or a power loss keeps it, whatever the device holds by then.
  ///
  /// Only `true` says that the device was running the settings of
  /// `backup`; whether it has them stored is what
  /// `storedMayDifferFromBackup` is about.
  public var deviceEqualsBackup: Bool?
  /// A call to the device had not returned when the session gave it up.
  /// Nothing was read after it (`deviceEqualsBackup` is `nil`) because
  /// nothing was asked: the call may still be carried out, and the device
  /// takes nothing more from this connection until it is attached anew.
  public var callDidNotReturn = false
  /// The names were not sent because the write was cancelled after its
  /// settings were saved. `kind` is `.notSent` then.
  public var wasCancelled = false

  /// Without a `kind` it follows from the rest: `.disconnected` when
  /// `disconnected`, `.mismatch` when there are `mismatches`, otherwise by
  /// `lastStep`.
  init(
    report: WriteStage, lastStep: WriteStep, backup: Backup, disconnected: Bool, message: String,
    mismatches: [FieldChange], kind: Kind? = nil, storedMayDifferFromBackup: Bool = false,
    deviceEqualsBackup: Bool? = nil
  ) {
    self.report = report
    self.lastStep = lastStep
    self.backup = backup
    self.disconnected = disconnected
    self.message = message
    self.mismatches = mismatches
    self.kind =
      kind ?? Self.kind(disconnected: disconnected, mismatches: mismatches, lastStep: lastStep)
    // A save that was sent and not confirmed leaves what is stored unknown.
    self.storedMayDifferFromBackup =
      storedMayDifferFromBackup || lastStep == .saving || lastStep == .verifyingSave
    self.deviceEqualsBackup = deviceEqualsBackup
  }

  private static func kind(
    disconnected: Bool, mismatches: [FieldChange], lastStep: WriteStep
  ) -> Kind {
    if disconnected { return .disconnected }
    if !mismatches.isEmpty { return .mismatch }
    switch lastStep {
    case .reading, .backingUp: return .notSent
    case .verifyingWrite, .verifyingSave: return .readBackFailed
    case .writing, .waiting, .saving: return .sendFailed
    }
  }

  /// Whether the settings (the config report) were saved in the pass that
  /// failed: `report` is `.config` and its save was sent and taken, which
  /// is the only way that pass reaches `.verifyingSave`. The device has
  /// then stored the settings it holds, which a failed read-back says may
  /// not be the ones it was sent. `false` with `report == .config`: the
  /// settings it holds may be lost at the next power loss. Only "may":
  /// when the call that sent the save threw, the device can have taken the
  /// save all the same.
  ///
  /// It is about the settings only, never the names. When the names pass
  /// failed (`report == .names`) it is `false` whatever became of the
  /// names' save; the settings of that write, if it sent any, were saved in
  /// a pass of their own that did not fail.
  public var configSavedBeforeFailure: Bool {
    report == .config && lastStep == .verifyingSave
  }
}

/// What going back to the backup from before a write does with the draft
/// (`DeviceModel.draftOnGoingBack`).
public enum DraftOnGoingBack: Equatable, Sendable {
  /// The draft's changes stay, as changes against the restored device.
  case kept
  /// The draft is the backup of a restore that did not finish, not edited
  /// since: the restore is given up, and the draft follows the device.
  case restoreAbandoned
  /// The draft is another unit's settings with edits, and the question
  /// about that unit was not answered: the edits go.
  case editsDiscarded
  /// The draft's changes stay, and a restore on record that the draft is
  /// not the backup of is over: one whose backup cannot be found.
  case keptRestoreOnRecordAbandoned
  /// The draft is the backup of a restore that did not finish, with edits
  /// made since: the restore is given up, and what the draft holds stays
  /// as changes against the restored device.
  case keptRestoreAbandoned

  /// Whether the draft follows the device afterwards, with no change left.
  public var clearsDraft: Bool { self == .restoreAbandoned || self == .editsDiscarded }
}

public enum WriteRefusal: Equatable, Sendable {
  /// No device is attached, or the attached one cannot be read.
  case notConnected
  /// A read, a write or a restore is still running.
  case busy
  case blocked([DraftIssue])
  case nothingToWrite
  /// The confirmation was built for another device, or before the draft
  /// had the edits the restore would discard: ask again.
  case staleConfirmation
  /// What is to be written is, or was taken from, a backup of another
  /// unit, and nothing says that the question about that was answered:
  /// neither the restore's record nor the caller. Ask it; a restore with
  /// its confirmation, or a write that names the backup the answer was
  /// for, is the way on.
  case anotherUnitNotAnswered
  /// The device no longer holds what the model last read from it, which is
  /// what the write or the restore was decided against. Nothing was sent
  /// and no backup was taken; the model has read the device again, and the
  /// draft's changes are against what it holds now. Ask again.
  case deviceChanged
  /// The app was started read-only (`AppEnvironment.isReadOnly`): nothing
  /// is sent to a device, and nothing is done towards sending it.
  case readOnly
}

/// Why a write or a restore sent nothing to the device. The payload is the
/// description that `DeviceModel.lastError` holds.
public enum NothingSentReason: Equatable, Sendable {
  /// The backup taken before anything is sent could not be stored.
  case backupFailed(String)
  /// Any other cause found once the call had started: the device did not
  /// answer or answered with a report that is not valid, the session was
  /// busy or found the settings to break a rule, the settings do not fit
  /// their fields. A call the model refuses before it starts
  /// (`WriteRefusal`) has no reason here: its outcome names it.
  case other(String)
  /// The call was cancelled before anything was sent. `lastError` is
  /// "cancelled". A write cancelled between its two passes, with the
  /// settings saved and the names not sent, is not this: it has a
  /// `failure`, whose `wasCancelled` says so.
  case cancelled
}

public enum WriteOutcome: Equatable, Sendable {
  case written
  case refused(WriteRefusal)
  /// Either `failure` says how far the write got, or nothing was sent and
  /// `lastError` and `nothingSent` say why. A draft whose config was stored and whose names
  /// were not sent is the former, with the state back to `.draftPending`.
  case failed
  case cancelled
}

/// A restore that failed and that `DeviceModel.write()` finishes: the draft
/// still equals what its backup holds.
public struct RestoreToFinish: Equatable, Sendable {
  /// The backup that was being restored.
  public var backup: Backup
  /// The reports `write()` sends to finish it, in order, each as the
  /// backup has it byte for byte: both, or the names alone once the device
  /// was read to hold the backup's config with its save confirmed. Empty
  /// when the device was read to hold both reports so.
  public var passes: [WriteStage]
}

/// A restore of a backup onto this device that was begun and is not known
/// to have ended: the fact behind what the app says of it and offers. It is
/// on record where it outlives the app (`PendingSaves`), so it is there
/// after a relaunch, when `DeviceModel.failure` is not.
///
/// While there is one the device is never `.inSync`.
public struct UnfinishedRestore: Equatable, Sendable {
  /// What can be done about it.
  public enum Standing: Equatable, Sendable {
    /// `DeviceModel.write()` finishes it by sending `passes`, each as the
    /// backup has it byte for byte. Never empty.
    case finishable(passes: [WriteStage])
    /// The draft was edited or reverted since and no longer equals what
    /// the backup holds: `write()` does not finish the restore. With edits
    /// it writes the draft; without, it stores what the device reports,
    /// both reports. Either ends this. Only within a run: a relaunch reads
    /// the record again, which does not keep this.
    case givenUp
    /// The backup is not among the backups the app can read, so the
    /// restore cannot be finished: the store listed none under its serial
    /// and stamp, or could not be read, and then `reason` says why. One
    /// that is on disk and does not load is not listed either, and has no
    /// reason. `write()` stores what the device reports, both reports.
    case backupGone(reason: String?)
  }

  /// The unit the backup was taken from; another than the device's for a
  /// backup of another unit.
  public var backupSerial: String
  /// When the backup was taken, from its stamp. When the restore was begun
  /// or failed is not on record.
  public var date: Date
  /// The restore was started from a confirmation for a backup of another
  /// unit. `false` for a backup of the same unit, and for a record that
  /// does not say.
  public var crossUnitConfirmed: Bool
  public var standing: Standing
  /// The failure is not of this run of the app: `DeviceModel.failure` is
  /// `nil`, and all that is known of the restore is this.
  public var isFromEarlierRun: Bool
}

/// One device: what it held at the last read, its live values, the draft,
/// and the only three calls that write to it.
@MainActor @Observable public final class DeviceModel: Identifiable {
  /// `state` without the part that follows from the draft and `unsavedReports`.
  private enum Phase: Equatable {
    case connecting
    /// Read, with no write running, and none since that failed in a pass
    /// that sent its report.
    case ready
    case writing(WriteProgress)
    case verifyFailed, writeIncomplete
    case unreadable(UnreadableReason)
    case offline
  }

  /// What the store said of the backup a restore on record names.
  private enum RestoreLookup: Equatable, Sendable {
    case found(Backup)
    /// Not listed, or the store could not be read: then with the reason.
    case gone(reason: String?)
  }

  /// What a session is asked to send.
  private enum Job: Sendable {
    case draft(DraftContent)
    /// With `namesOnly` the config is not sent: a restore that failed is
    /// being finished, and the device was read to hold the backup's config
    /// with its save confirmed.
    case restore(Backup, namesOnly: Bool = false)
    /// The backup of a failed write: the draft is kept for another try.
    case automaticRestore(Backup)

    var keepsDraftWhenWritten: Bool {
      if case .automaticRestore = self { true } else { false }
    }
  }

  /// What the job behind `failure` was to send.
  private enum FailedJob: Equatable {
    /// The draft: its settings are still what the person wants written.
    case draft
    /// A backup, for which the draft was given up. The draft shows what the
    /// backup holds as what is to be written, until it is edited.
    case restore(Backup)
  }

  /// One call on the session. A draft is up to two of them. Each carries
  /// what the device is expected to hold when the call reads it.
  private enum Pass {
    case config(QuadroConfig, expecting: ReviewedState?)
    case names(NameTable, expecting: ReviewedState?)
    case restore(Backup, expecting: ReviewedState?)
  }

  private static let firstResubscribeDelay = Duration.milliseconds(500)
  private static let longestResubscribeDelay = Duration.seconds(5)
  /// The most steps one call reports: two reports of every step each.
  private static let mostProgressSteps = 2 * WriteStep.allCases.count

  /// The serial number, as the provider lists it.
  public nonisolated let id: String
  public let draft = Draft()

  /// The last successful read; kept while offline.
  public private(set) var snapshot: DeviceSnapshot?
  /// The latest valid status report.
  public private(set) var live: StatusReport?
  /// `live` is not being renewed: the status stream ended, the device is
  /// not attached, or no report has come for longer than
  /// `AppEnvironment.readingsStaleAfter` since the last one.
  public private(set) var liveIsStale = false
  /// When `snapshot` was read from the device: at the attach, a reload,
  /// the read-back of a write or a restore, or the read after one that
  /// failed. Status reports do not move it. `nil` before the first read;
  /// kept while offline.
  public private(set) var settingsReadAt: Date?
  /// When `live`, the latest valid status report, arrived. Reads of the
  /// settings do not move it. `nil` before the first report; kept while
  /// offline.
  public private(set) var lastReportAt: Date?
  public private(set) var failure: WriteFailure?
  /// The reports that count as without a save known to have stored them;
  /// while it is not empty the state is never `.inSync`. They are the
  /// reports that were set so, which are kept across detach and, through
  /// `AppEnvironment.pendingSaves`, across a relaunch. And they are both
  /// reports while a restore is unfinished and `write()` can only store
  /// what the device reports: its backup cannot be read
  /// (`UnfinishedRestore.Standing.backupGone`), or it was given up and the
  /// draft has no edits (`.givenUp`).
  public var unsavedReports: Set<WriteStage> {
    switch unfinishedRestore?.standing {
    case .backupGone: return [.config, .names]
    case .givenUp where !draft.isDirty: return [.config, .names]
    case .givenUp, .finishable, nil: return recordedUnsaved
    }
  }
  /// The reports that were set without a save known to have stored them,
  /// as the session and the record have them.
  private var recordedUnsaved: Set<WriteStage>
  /// Whether a write that left reports unsaved changed the lighting, as the
  /// record has it: also after a relaunch, when nothing else is left of
  /// what that write sent. `false` with nothing unsaved.
  public private(set) var unsavedChangedLighting: Bool
  /// The last attach read other settings than the read before it.
  public private(set) var deviceChangedWhileAway = false
  /// Which stay of the device on the bus the model is attached to; `nil`
  /// while it is not attached.
  public private(set) var attachment: AttachmentID?
  /// Attached, and no read has been answered since: the first read is
  /// still running, or it failed and none has succeeded yet. `false` once
  /// a read is answered, and while not attached.
  public private(set) var isUnreadSinceAttach = false
  /// A read asked for with `reload()` is running. Nothing can be written
  /// meanwhile (`canWrite` is `false`); the state stays what it was.
  public private(set) var isReadingAgain = false
  /// How many attaches have had a read answered. It goes up by one with
  /// the first read that is answered after an attach, whether that was the
  /// attach's own read or a later one, in the same change as `snapshot`
  /// and `deviceChangedWhileAway`: who waits for "the device is back and
  /// read" watches this, not the states in between.
  public private(set) var firstReadsAfterAttach = 0
  /// Something was sent to the device since `snapshot` was read, and no
  /// read was answered after it: the read after a failed write failed too,
  /// or was not made. What the device holds is then not what `snapshot`
  /// says, for all the model knows, and a write decided against `snapshot`
  /// would be refused as `.deviceChanged`. `reload()` first. `false` again
  /// once the device is read.
  public private(set) var lastReadIsOutdated = false
  /// Why the last call of `write()`, `restore(_:)` or
  /// `restoreAutomaticBackup(_:)` started and sent nothing. `nil` after a
  /// call that sent something, and after one that was refused before it
  /// started: every such call clears it first, so it is never about an
  /// earlier call than the last.
  public private(set) var lastError: String?
  /// `lastError` with its kind: set and cleared together with it.
  public private(set) var nothingSent: NothingSentReason?
  /// Why the record of `unsavedReports` could not be brought up to date
  /// after a write ended, so that it names a report that is saved by now;
  /// or that the record could not be read, which is why every report counts
  /// as unsaved. A report that cannot be put on record before its set is
  /// not sent, and `lastError` says so.
  public private(set) var pendingSaveError: String?
  /// The record of unconfirmed saves is there and cannot be read, or
  /// whether there is one cannot be told (`PendingSaves.isDamaged`), as of
  /// now. While it is so every report counts as unsaved for that reason
  /// alone.
  public var pendingRecordIsDamaged: Bool { environment.pendingSaves.isDamaged }

  private let environment: AppEnvironment
  private let backups: BackupLibrary
  private var phase = Phase.offline
  private var transport: (any QuadroTransport)?
  /// A read, a write or a restore is using the session.
  private var isBusy = false
  @ObservationIgnored private var session: QuadroSession?
  /// Counts attaches and detaches, so that what a call started under an
  /// earlier one can tell it has been overtaken.
  @ObservationIgnored private var connection = 0
  /// A write or a restore is running: the draft stays locked until it ends,
  /// even if the device is detached meanwhile.
  @ObservationIgnored private var isSending = false
  @ObservationIgnored private var lastProgress: WriteProgress?
  /// Set and cleared with `failure`. A restore of the automatic backup that
  /// fails leaves it alone: the job to go back from is still the first.
  private var failedJob: FailedJob?
  /// The answer `restoreAutomaticBackup` was called with, for as long as
  /// that call runs.
  private var answeredForGoingBack: Backup.ID?
  /// The restore on record for this device: read when the model is made,
  /// and from then on what this model last put on record.
  private var restoreRecord: RestoreRecord?
  /// Under which the library tells this model of a deleted backup.
  @ObservationIgnored private var deletionListener: Int?
  /// What the store said of the backup `restoreRecord` names, for a record
  /// this model met at an attach and has not taken up as `failedJob`.
  private var restoreLookup: RestoreLookup?
  /// The backup the record of unsaved reports names as taken before the
  /// write that left them: found in the store at an attach. `nil` when the
  /// record names none, or the store does not have it.
  private var backupOnRecord: Backup?
  /// The backup the record names and the store did not have at the attach.
  private var backupGoneFromRecord: BackupReference?
  @ObservationIgnored private var statusTask: Task<Void, Never>?
  @ObservationIgnored private var staleTask: Task<Void, Never>?
  /// The backup that counts as the state before the write that is
  /// running, where that is not the one its session takes: asked by the
  /// session's record of unsaved reports at each set.
  @ObservationIgnored private let backupBeforeTheWrite = BackupBox()
  /// Whether the write that is running changes the lighting, for the
  /// record of what it leaves unsaved.
  @ObservationIgnored private let writeChangesLighting = FlagBox()
  @ObservationIgnored private var idleWaiters: [CheckedContinuation<Void, Never>] = []

  public init(serial: String, environment: AppEnvironment, backups: BackupLibrary) {
    self.id = serial
    self.environment = environment
    self.backups = backups
    self.recordedUnsaved = environment.pendingSaves.reports(for: serial)
    self.unsavedChangedLighting = environment.pendingSaves.unsavedChangedLighting(for: serial)
    self.restoreRecord = environment.pendingSaves.unfinishedRestore(for: serial)
    if environment.pendingSaves.isDamaged {
      pendingSaveError = "the app’s list of unconfirmed saves cannot be read"
    }
    deletionListener = backups.whenDeleted { [weak self] in self?.backupWasDeleted($0) }
  }

  isolated deinit {
    // Otherwise the task waits on, holding the transport, until the next
    // status report shows it that the model is gone.
    statusTask?.cancel()
    staleTask?.cancel()
    if let deletionListener { backups.stopTelling(deletionListener) }
  }

  // MARK: - State

  public var state: DeviceState {
    switch phase {
    case .connecting: return .connecting
    case .ready:
      // A report without a confirmed save is never in sync, whatever the
      // draft says: the device would lose it at the next power loss.
      guard unsavedReports.isEmpty else { return .writeIncomplete }
      if draft.isDirty { return .draftPending }
      // A restore still to be finished is not in sync while the device was
      // read to hold other bytes than its backup, also where no field
      // shows them.
      return unfinishedRestore != nil ? .writeIncomplete : .inSync
    case .writing(let progress): return .writing(progress)
    case .verifyFailed: return .verifyFailed
    case .writeIncomplete: return .writeIncomplete
    case .unreadable(let reason): return .unreadable(reason)
    case .offline: return .offline
    }
  }

  public var isAttached: Bool { transport != nil }

  /// A write or a restore is running: from the call until its outcome,
  /// also when the device is detached meanwhile. It changes together with
  /// `draft.isLocked`, which observers are told of.
  public var isWriting: Bool { isSending }

  /// The app was started read-only: this device is read and never written.
  public var isReadOnly: Bool { environment.isReadOnly }

  /// The wait between a set and the save in this device's writes.
  public var saveDelay: Duration { environment.saveDelay }
  /// The wait before each read-back in this device's writes.
  public var settleTime: Duration { environment.settleTime }

  /// The device runs a firmware the protocol facts were not confirmed on.
  /// Shown as a warning; `canWrite` does not consult it.
  public var firmwareUnverified: Bool {
    guard let snapshot else { return false }
    return !snapshot.firmwareVerified
  }

  /// Warnings do not count, and neither does the firmware.
  ///
  /// A restore to finish is not held up by a block either: no rule is
  /// consulted for a backup, which holds what a device held.
  public var canWrite: Bool {
    guard writeRefusal == nil else { return false }
    if let restoreToFinish { return !restoreToFinish.passes.isEmpty }
    return !draft.hasBlocks && (draft.isDirty || !unsavedReports.isEmpty)
  }

  /// The restore that failed and that `write()` finishes with its backup's
  /// bytes; `nil` without one, and once the draft is edited so that it no
  /// longer equals what the backup holds (`restoreGivenUp`). Its passes are
  /// decided on the bytes of the last read, not on what the fields show: a
  /// report holds more than the app maps.
  public var restoreToFinish: RestoreToFinish? {
    guard case .restore(let backup) = failedJob, let snapshot,
      draft.content == Self.content(of: backup)
    else { return nil }
    let configIsStored = snapshot.config == backup.config && !recordedUnsaved.contains(.config)
    let namesAreStored = snapshot.names == backup.names && !recordedUnsaved.contains(.names)
    let passes: [WriteStage] =
      configIsStored ? (namesAreStored ? [] : [.names]) : [.config, .names]
    return RestoreToFinish(backup: backup, passes: passes)
  }

  /// The backup of a restore that failed and that `write()` no longer
  /// finishes: the draft was edited since, and `write()` sends the draft's
  /// settings onto what the device holds, as for any draft. `nil` again
  /// when the draft equals what the backup holds once more.
  public var restoreGivenUp: Backup? {
    guard case .restore(let backup) = failedJob, restoreToFinish == nil else { return nil }
    return backup
  }

  /// The restore that was begun on this device and is not known to have
  /// ended; `nil` without one. Also `nil` when its backup was found and
  /// nothing of it is left to send: the device was read to hold both
  /// reports as the backup has them, with their saves confirmed. And `nil`
  /// until the device has been read, for a restore on record from an
  /// earlier run. `restoreToFinish` and `restoreGivenUp` agree with it.
  public var unfinishedRestore: UnfinishedRestore? {
    guard let record = restoreRecord, let date = record.date else { return nil }
    let standing: UnfinishedRestore.Standing
    if case .restore(let backup) = failedJob, record.names(backup), snapshot != nil {
      if let finish = restoreToFinish {
        guard !finish.passes.isEmpty else { return nil }
        standing = .finishable(passes: finish.passes)
      } else {
        standing = .givenUp
      }
    } else if case .gone(let reason) = restoreLookup, snapshot != nil {
      standing = .backupGone(reason: reason)
    } else {
      return nil
    }
    return UnfinishedRestore(
      backupSerial: record.backupSerial, date: date,
      crossUnitConfirmed: record.crossUnitConfirmed, standing: standing,
      isFromEarlierRun: failure == nil)
  }

  /// A restore of a backup onto this device is on record as begun and not
  /// ended, whatever is known of it by now. The record outlives this
  /// model; what the model has read about it does not.
  public var hasRestoreOnRecord: Bool { restoreRecord != nil }

  /// Whether this model holds `backup` in memory for the restore on record
  /// that names it, so that the restore can be finished in this run
  /// without the stored backup. `nil` when no restore on record names
  /// `backup`, and when nothing of that restore is left to send.
  public func holdsBackupOfRestoreOnRecord(_ backup: Backup) -> Bool? {
    guard let record = restoreRecord, record.names(backup) else { return nil }
    if case .restore(let taken) = failedJob, record.names(taken) {
      if snapshot != nil, restoreToFinish?.passes.isEmpty == true { return nil }
      return true
    }
    if case .found = restoreLookup { return true }
    return false
  }

  /// The backup `restoreAutomaticBackup(_:)` puts back: what the device held
  /// before the write that failed (`failure.backup`), or, with a save
  /// unconfirmed and no failure of this run, the backup on record as taken
  /// before the write that left it so, found in the store at the attach.
  /// `nil` without either, also when that backup is no longer in the store
  /// or does not load.
  public var automaticBackup: Backup? {
    // `backupOnRecord` goes with the last unsaved report.
    failure?.backup ?? backupOnRecord
  }

  /// `automaticBackup` is not of a failure of this run: it was found by the
  /// record of an earlier one, and its date is all that is known of that
  /// write.
  public var automaticBackupIsFromEarlierRun: Bool {
    failure == nil && automaticBackup != nil
  }

  /// When the backup was taken that the record names as the one from
  /// before the write that left a save unconfirmed, and that the store no
  /// longer has or cannot load: there is nothing to go back to, and this
  /// says which backup that was. `nil` when the record names none, when
  /// its backup is there (`automaticBackup`), and once nothing is unsaved.
  public var automaticBackupGoneDate: Date? {
    automaticBackup == nil ? backupGoneFromRecord?.date : nil
  }

  public var canRevert: Bool { draft.isDirty && !draft.isLocked }

  /// The draft's issues the device does not have: what writing the draft
  /// would bring. With `deviceIssues` it makes up `draft.issues`, each
  /// issue in exactly one of the two, both in the draft's order.
  ///
  /// An issue is the device's when the settings the device held at the
  /// last read raise one of the same kind for the same fan. The kind
  /// includes what a rule names with it: the reason a fan can stop, the
  /// field out of range, the sensor not connected. The fields do not count:
  /// a curve that reaches 0 % at one more point is the warning the device
  /// has. Two exceptions:
  /// - A follower that stops with its leader (`CanStopReason.leaderCanStop`)
  ///   has a new issue when the leader stops for another reason in the
  ///   draft than on the device, a preset of 0 % there and target mode
  ///   here, though kind and fan are the same. The leader's fallback is
  ///   left out of the comparison: no follower stops with it for that.
  /// - A value that does not fit its field (`DraftIssue.Kind.doesNotFit`)
  ///   is the device's only at the same field.
  public var newIssues: [DraftIssue] {
    let onDevice = issuesOfDevice
    return draft.issues.filter { !Self.has($0, of: draft.issues, among: onDevice) }
  }

  /// The draft's issues the device has as well: writing the draft does not
  /// bring them, and does not take them away. What counts as the same issue
  /// is said at `newIssues`. They are the draft's issues, with the draft's
  /// fields, not the device's.
  public var deviceIssues: [DraftIssue] {
    let onDevice = issuesOfDevice
    return draft.issues.filter { Self.has($0, of: draft.issues, among: onDevice) }
  }

  /// Whether `issue`, one of the draft's `issues`, is among `onDevice`, as
  /// `newIssues` defines it.
  private static func has(
    _ issue: DraftIssue, of issues: [DraftIssue], among onDevice: [DraftIssue]
  ) -> Bool {
    let sameKindAndFan = onDevice.contains { $0.kind == issue.kind && $0.fan == issue.fan }
    switch issue.kind {
    case .doesNotFit:
      return onDevice.contains(issue)
    case .rule(.canStop(.leaderCanStop(let leader))):
      return sameKindAndFan
        && sharedStopReasons(ofFan: leader, in: issues)
          == sharedStopReasons(ofFan: leader, in: onDevice)
    case .rule:
      return sameKindAndFan
    }
  }

  /// Why `fan` can stop, as far as a follower stops with it: every reason
  /// but its fallback, in the order `issues` has them.
  private static func sharedStopReasons(
    ofFan fan: Int, in issues: [DraftIssue]
  ) -> [CanStopReason] {
    issues.compactMap { issue in
      guard issue.fan == fan, case .rule(.canStop(let reason)) = issue.kind,
        reason != .fallbackZero
      else { return nil }
      return reason
    }
  }

  /// What the settings the device held at the last read raise, judged with
  /// the status the draft is judged with.
  private var issuesOfDevice: [DraftIssue] {
    guard let device = draft.device else { return [] }
    if let kept = issuesOfDeviceKept, kept.device == device, kept.status == live {
      return kept.issues
    }
    let issues = DraftIssues.check(device, status: live, device: device)
    issuesOfDeviceKept = (device, live, issues)
    return issues
  }

  /// The last answer of `issuesOfDevice` with what it was judged on: it is
  /// asked for at every look at the draft's issues, and changes only with a
  /// read or a status report.
  @ObservationIgnored private var issuesOfDeviceKept:
    (device: DraftContent, status: StatusReport?, issues: [DraftIssue])?

  // MARK: - Attaching

  /// Takes the device over `transport` and reads it. The draft is kept: one
  /// without edits follows the device, one with edits stays as it is. While
  /// there are `unsavedReports` no draft follows the device: it holds what
  /// the device was sent, which a device that lost its power no longer does.
  public func attach(_ transport: any QuadroTransport) async {
    await completeAttach(connect(transport))
  }

  /// The part of `attach` that needs no waiting: from here on the model is
  /// attached. Returns what `completeAttach` is to be called with.
  func connect(
    _ transport: any QuadroTransport, attachment: AttachmentID = AttachmentID()
  ) -> Int {
    connection += 1
    self.transport = transport
    self.attachment = attachment
    isUnreadSinceAttach = true
    session = nil
    phase = .connecting
    followStatus(of: transport)
    return connection
  }

  /// Reads the device, unless a later attach or a detach has overtaken
  /// `connection`.
  func completeAttach(_ connection: Int) async {
    // A write that was running when the device went away still holds the
    // old session, and decides what the new one has to resume.
    await waitUntilIdle()
    guard connection == self.connection else { return }
    // A restore on record that this model did not see fail: its backup is
    // looked up before the device is read, so that the read can take the
    // restore up, or show that it cannot be finished.
    if let record = restoreRecord, !hasTakenUp(record) {
      let lookup = await Self.lookUp(record, in: environment.backups)
      guard connection == self.connection else { return }
      if restoreRecord == record { restoreLookup = lookup }
    }
    // The same for a write an earlier run left with a save unconfirmed:
    // the backup taken before it, if the record names one.
    //
    // Only a backup of this unit: the app records no other, and going back
    // asks no question about another unit's backup. An entry that names
    // one, as an edited or a foreign file can, names nothing here.
    if failure == nil, backupOnRecord == nil, !recordedUnsaved.isEmpty,
      let named = environment.pendingSaves.backupBeforeUnsaved(for: id), named.serial == id
    {
      let found = await Self.lookUp(named, in: environment.backups)
      guard connection == self.connection else { return }
      backupOnRecord = found
      backupGoneFromRecord = found == nil ? named : nil
    }
    guard let transport else { return }
    let session = environment.makeSession(
      transport: transport, resuming: unsavedReports, recordingUnsavedFor: id,
      backupBefore: { [box = backupBeforeTheWrite] in box.backup },
      changesLighting: { [box = writeChangesLighting] in box.isSet })
    self.session = session
    await read(session)
  }

  /// Whether the restore `record` names is the one this model holds as
  /// the job that failed.
  private func hasTakenUp(_ record: RestoreRecord) -> Bool {
    if case .restore(let backup) = failedJob { record.names(backup) } else { false }
  }

  /// The backup `named`, as the store lists it; `nil` when it is not
  /// listed, does not load, or the store cannot be read.
  @concurrent nonisolated private static func lookUp(
    _ named: BackupReference, in store: any BackupStore
  ) async -> Backup? {
    (try? store.list(serial: named.serial))?.first { named.names($0) }
  }

  /// The backup `record` names, as the store lists it. A backup that does
  /// not load is not listed, and counts as gone like one that is not
  /// there; a store that cannot be read gives the reason.
  @concurrent nonisolated private static func lookUp(
    _ record: RestoreRecord, in store: any BackupStore
  ) async -> RestoreLookup {
    do {
      let listed = try store.list(serial: record.backupSerial)
      guard let backup = listed.first(where: { record.names($0) }) else {
        return .gone(reason: nil)
      }
      return .found(backup)
    } catch {
      return .gone(reason: FailureReason.describe(error))
    }
  }

  /// The device is gone. The last read, the draft, `failure` and
  /// `unsavedReports` are kept.
  public func detach() {
    connection += 1
    statusTask?.cancel()
    statusTask = nil
    staleTask?.cancel()
    staleTask = nil
    transport = nil
    attachment = nil
    isUnreadSinceAttach = false
    session = nil
    liveIsStale = true
    phase = .offline
    draft.isLocked = isSending
  }

  /// Reads the device again. Does nothing while detached or busy.
  /// `isReadingAgain` is `true` for as long as it runs.
  public func reload() async {
    guard let session, !isBusy else { return }
    isReadingAgain = true
    defer { isReadingAgain = false }
    await read(session)
  }

  // MARK: - Writing

  /// Sends the draft: the config, then the names if they differ, each with
  /// its own backup, save and read-back. A config that fails stops before
  /// the names. A config that is stored is shown as the device's from then
  /// on, whatever becomes of the names.
  ///
  /// After a restore that failed, while the draft still equals what its
  /// backup holds (`restoreToFinish`), the restore is run again instead:
  /// the backup's reports byte for byte, which the draft's fields could
  /// not put on the device. Like the restore it finishes, that consults
  /// no rule: a block of the draft stops it only once the draft was edited
  /// and is a draft again.
  ///
  /// A restore of another unit's backup is finished only when its record
  /// says that the question about that was answered. Otherwise the call is
  /// refused as `.anotherUnitNotAnswered` and nothing is sent:
  /// `restore(_:)` with a confirmation for that backup is the way on, and
  /// puts the answer on record.
  ///
  /// The same restore given up by an edit leaves a draft that is the other
  /// unit's settings with that edit. It is written only with
  /// `answeredFor`, the backup the question was answered for by whoever
  /// calls; without it the call is refused in the same way. A draft
  /// without edits holds what the device reports, and nothing is asked.
  @discardableResult public func write(answeredFor answered: Backup.ID? = nil) async
    -> WriteOutcome
  {
    forgetNothingSent()
    if let writeRefusal { return .refused(writeRefusal) }
    if let session, let unfinished = restoreToFinish {
      guard !unfinished.passes.isEmpty else { return .refused(.nothingToWrite) }
      guard unfinished.backup.serial == id || confirmedOnRecord(unfinished.backup) else {
        return .refused(.anotherUnitNotAnswered)
      }
      return await perform(
        .restore(unfinished.backup, namesOnly: unfinished.passes == [.names]), on: session)
    }
    if let backup = restoreGivenUp, draft.isDirty, backup.serial != id,
      !confirmedOnRecord(backup), answered != backup.id
    {
      return .refused(.anotherUnitNotAnswered)
    }
    let blocks = draft.issues.filter { $0.severity == .block }
    guard blocks.isEmpty else { return .refused(.blocked(blocks)) }
    guard let session, let content = draft.content,
      draft.isDirty || !unsavedReports.isEmpty
    else { return .refused(.nothingToWrite) }
    // The reports that count as unsaved on account of an unfinished
    // restore alone: the session is told, so that it sends and saves them
    // again though they equal what the device holds.
    return await perform(
      .draft(content), on: session, countingAsUnsaved: unsavedReports.subtracting(recordedUnsaved))
  }

  public func revert() {
    draft.revert()
  }

  /// What to ask before `backup` is restored onto this device; `nil` while
  /// it is detached or has never been read.
  public func confirmation(forRestoring backup: Backup) -> RestoreConfirmation? {
    guard isAttached, let snapshot else { return nil }
    return RestoreConfirmation(
      backup: backup, targetSerial: id, targetFirmware: snapshot.status.firmware,
      discardsDraft: draft.isDirty)
  }

  /// Writes the backup of `confirmation` to the device. Once anything has
  /// been sent the draft is gone, as the confirmation said.
  @discardableResult public func restore(_ confirmation: RestoreConfirmation) async -> WriteOutcome
  {
    forgetNothingSent()
    guard confirmation.targetSerial == id, confirmation.discardsDraft || !draft.isDirty else {
      return .refused(.staleConfirmation)
    }
    if let writeRefusal { return .refused(writeRefusal) }
    guard let session else { return .refused(.notConnected) }
    return await perform(.restore(confirmation.backup), on: session, confirmed: true)
  }

  /// Whether the record of the restore of `backup` says that the question
  /// about another unit's backup was answered.
  private func confirmedOnRecord(_ backup: Backup) -> Bool {
    restoreRecord.map { $0.names(backup) && $0.crossUnitConfirmed } ?? false
  }

  /// What to ask before `automaticBackup` is put back; `nil` without one,
  /// and while the device is detached or has never been read. The draft is
  /// not thrown away by going back.
  public func confirmationForRestoringAutomaticBackup() -> RestoreConfirmation? {
    guard isAttached, let snapshot, let backup = automaticBackup else { return nil }
    return RestoreConfirmation(
      backup: backup, targetSerial: id, targetFirmware: snapshot.status.firmware,
      discardsDraft: false)
  }

  /// Puts back what the device held before the write that failed
  /// (`failure.backup`), as `confirmation` named it: one made for another
  /// device, or for a backup that is not `automaticBackup` any more, is
  /// refused as `.staleConfirmation`. After a failed write of the draft, what the draft
  /// held is kept as edits against the restored device, to be written
  /// again, also when the device had taken all of it. After a failed
  /// restore the draft holds the backup that was to be restored, so that
  /// writing again finishes it; going back gives that up, and the draft
  /// follows the device, unless it was edited since.
  ///
  /// After a relaunch there is no `failure`. The backup is then the one on
  /// record as taken before the write that left a save unconfirmed
  /// (`automaticBackup`), when the store still has it.
  ///
  /// What becomes of the draft is `draftOnGoingBack`; `answeredFor` is the
  /// backup the question about another unit was answered for by whoever
  /// calls, as for `write(answeredFor:)`.
  public func restoreAutomaticBackup(
    _ confirmation: RestoreConfirmation, answeredFor answered: Backup.ID? = nil
  ) async -> WriteOutcome {
    forgetNothingSent()
    guard let backup = automaticBackup else { return .refused(.nothingToWrite) }
    guard confirmation.targetSerial == id, confirmation.backup == backup else {
      return .refused(.staleConfirmation)
    }
    if let writeRefusal { return .refused(writeRefusal) }
    guard let session else { return .refused(.notConnected) }
    answeredForGoingBack = answered
    defer { answeredForGoingBack = nil }
    return await perform(.automaticRestore(backup), on: session)
  }

  /// What going back to the backup from before the write does with the
  /// draft. What a review says of the draft and what the write does with it
  /// are both this.
  ///
  /// After a failed restore the draft is the backup that was to be
  /// restored, so that writing again finishes it. Not edited since, it is
  /// cleared with the restore (`.restoreAbandoned`). Edited since, the
  /// edits are kept and the restore ends all the same
  /// (`.keptRestoreAbandoned`), but for a restore of another unit's backup
  /// that nobody answered the question about (`.editsDiscarded`): the draft
  /// is then that unit's settings with edits, and with the restore gone
  /// nothing would ask before its next write. The question counts as
  /// answered when the record says so, or when `answered` names that backup.
  ///
  /// A restore on record that this model has not taken up, as one whose
  /// backup cannot be found, ends too, and the draft is not its backup
  /// (`.keptRestoreOnRecordAbandoned`).
  public func draftOnGoingBack(answeredFor answered: Backup.ID? = nil) -> DraftOnGoingBack {
    guard case .restore(let restored) = failedJob else {
      // Whatever is written ends a restore on record.
      return restoreRecord == nil ? .kept : .keptRestoreOnRecordAbandoned
    }
    if draft.content == Self.content(of: restored) { return .restoreAbandoned }
    if restored.serial != id, !confirmedOnRecord(restored), answered != restored.id {
      return .editsDiscarded
    }
    return .keptRestoreAbandoned
  }

  /// The write that failed was the draft's, and going back to the backup
  /// from before it leaves what that write sent as changes of the draft.
  /// So also where the device took the settings and the draft, equal to
  /// it, shows no change now. `false` after a failed restore, with nothing
  /// failed, and for a write that sent what the backup holds.
  public var failedWritesSettingsStayOnGoingBack: Bool {
    guard failedJob == .draft, let backup = automaticBackup else { return false }
    return draft.content != Self.content(of: backup)
  }

  // MARK: - Private: reading

  private func read(_ session: QuadroSession) async {
    let started = connection
    isBusy = true
    defer { endOperation() }

    let result: Result<DeviceSnapshot, SessionError>
    do {
      result = .success(try await session.read())
    } catch {
      result = .failure(error)
    }
    // Detached, or attached anew, while the read ran: not this read's device.
    guard started == connection else { return }

    switch result {
    case .success(let read) where read.status.serial != id:
      // One identity for a device: backups and the record of unsaved
      // reports are filed under the serial of the status report, the model
      // under the one it was listed with. A device listed under any other
      // form is not taken, so nothing is ever sent to it.
      phase = .unreadable(
        .readFailed(
          "the device gives the serial \(read.status.serial), and was listed as \(id)"))
      draft.isLocked = true
    case .success(let read):
      // The first read that is answered since the attach says whether the
      // device holds other settings than when it was last read, whether
      // it is the attach's own read or one after that failed.
      if isUnreadSinceAttach {
        if let snapshot {
          deviceChangedWhileAway =
            read.config != snapshot.config || read.names != snapshot.names
        }
        isUnreadSinceAttach = false
        firstReadsAfterAttach += 1
      }
      take(read)
      // Without edits the draft is what the device held at the read before
      // this one. While a save of that is unconfirmed, it is what is to be
      // written, and the device may have lost it. A restore on record
      // whose backup was found is taken up here: its backup is what is to
      // be written, as after the failure itself.
      let takenUp = takeUpRestoreOnRecord()
      draft.rebase(
        onto: Self.content(of: read), discardingEdits: false,
        intended: takenUp.map(Self.content(of:)) ?? intendedAcrossARead)
      forgetAFinishedRestore()
      draft.isLocked = false
      switch phase {
      case .connecting, .unreadable: phase = .ready
      // A failed write stays on show until a write or a restore succeeds.
      case .ready, .writing, .verifyFailed, .writeIncomplete, .offline: break
      }
    case .failure(.unreadable(let error)):
      phase = .unreadable(.malformed(error))
      draft.isLocked = true
    case .failure(.readFailed(let cause)):
      phase = .unreadable(.readFailed(Self.describe(cause)))
      draft.isLocked = true
    case .failure(let error):
      phase = .unreadable(.readFailed(Self.describe(error)))
      draft.isLocked = true
    }
  }

  /// Makes `read`, which the device has just answered with, the snapshot.
  /// The only place that sets `snapshot`, so `settingsReadAt` is its time.
  private func take(_ read: DeviceSnapshot) {
    snapshot = read
    settingsReadAt = environment.now()
    lastReadIsOutdated = false
  }

  /// What a draft without edits holds on after a read instead of following
  /// the device: what the device was sent while a save of it is
  /// unconfirmed, and the backup of a restore that is still to be finished.
  /// `nil` when it follows the device, as it does while reports only count
  /// as unsaved because a restore cannot be finished: what is to be stored
  /// then is what the device reports.
  private var intendedAcrossARead: DraftContent? {
    recordedUnsaved.isEmpty && restoreToFinish == nil ? nil : draft.content
  }

  /// Makes the restore on record the job that failed, once its backup was
  /// found and the device has answered a read: from here on the model
  /// stands as it did after the failure, without a `failure`. Returns the
  /// backup when it did so.
  private func takeUpRestoreOnRecord() -> Backup? {
    guard let record = restoreRecord, case .found(let backup) = restoreLookup,
      record.names(backup)
    else { return nil }
    restoreLookup = nil
    failedJob = .restore(backup)
    return backup
  }

  /// A restore from an earlier run of which nothing is left to send is
  /// over: the device was read to hold both reports as the backup has
  /// them, with their saves confirmed. The record is cleared, unless the
  /// app is read-only, which writes nothing. A restore that failed in this
  /// run stays, with its `failure`, until a write or a restore succeeds.
  private func forgetAFinishedRestore() {
    guard !environment.isReadOnly, failure == nil, restoreRecord != nil,
      case .restore = failedJob, restoreToFinish?.passes.isEmpty == true
    else { return }
    failedJob = nil
    putOnRecord(restore: nil)
  }

  /// Makes `restore` the restore on record for this device; `nil` removes
  /// it. When the record cannot be written `pendingSaveError` says why,
  /// and the model goes on with what it was told: it is what this run
  /// knows.
  private func putOnRecord(restore: RestoreRecord?) {
    guard restore != restoreRecord else { return }
    restoreRecord = restore
    restoreLookup = nil
    do {
      try environment.pendingSaves.recordRestore(restore, for: id)
    } catch {
      pendingSaveError = Self.describe(error)
    }
  }

  private static func content(of snapshot: DeviceSnapshot) -> DraftContent {
    DraftContent(reading: snapshot.config, names: snapshot.names)
  }

  private static func content(of backup: Backup) -> DraftContent {
    DraftContent(reading: backup.config, names: backup.names)
  }

  // MARK: - Private: writing

  /// Why nothing can be sent now, apart from what the draft holds.
  private var writeRefusal: WriteRefusal? {
    if environment.isReadOnly { return .readOnly }
    if isBusy { return .busy }
    guard isAttached else { return .notConnected }
    switch phase {
    case .ready, .verifyFailed, .writeIncomplete: return nil
    case .connecting, .writing: return .busy
    case .unreadable, .offline: return .notConnected
    }
  }

  /// A backup was deleted in the app. The one the record names as taken
  /// before a write of an earlier run, found in the store at the attach,
  /// is then no longer offered: what is said is that it is gone. The backup
  /// of a failure of this run stays; the app keeps that one in memory.
  private func backupWasDeleted(_ backup: Backup) {
    guard backupOnRecord == backup else { return }
    backupOnRecord = nil
    backupGoneFromRecord = BackupReference(backup)
  }

  /// Whether `job` changes a byte of the lighting of what the device was
  /// last read to hold, a byte no field reads too. A restore sends its
  /// backup whole. What cannot be compared counts as a change.
  private func changesLighting(_ job: Job) -> Bool {
    guard let held = snapshot?.config else { return true }
    switch job {
    case .draft(let content):
      var sent = held
      guard (try? sent.apply(content.config)) != nil else { return true }
      return sent.lightingBytes != held.lightingBytes
    case .restore(_, namesOnly: true):
      return false
    case .restore(let backup, namesOnly: false), .automaticRestore(let backup):
      return backup.config.lightingBytes != held.lightingBytes
    }
  }

  /// Called first by each of the three calls that write, before anything
  /// can refuse them.
  private func forgetNothingSent() {
    lastError = nil
    nothingSent = nil
  }

  /// `confirmed` is for a restore that a confirmation started: the answer
  /// to the question about another unit's backup goes on record with it.
  private func perform(
    _ job: Job, on session: QuadroSession, countingAsUnsaved forced: Set<WriteStage> = [],
    confirmed: Bool = false
  ) async -> WriteOutcome {
    // A restore is on record before anything of it is sent, so that one
    // the app does not live to see end is known at the next launch. A
    // names-only finish has its record already.
    var before: (record: RestoreRecord?, lookup: RestoreLookup?)?
    if case .restore(let backup, namesOnly: false) = job {
      let record = RestoreRecord(
        backupSerial: backup.serial, stamp: backup.stamp,
        // A restore that a confirmation started was asked about; one
        // that is being finished keeps what its record says.
        crossUnitConfirmed: confirmed
          ? backup.serial != id
          : confirmedOnRecord(backup))
      if record != restoreRecord {
        do {
          try environment.pendingSaves.recordRestore(record, for: id)
        } catch {
          let reason = Self.restoreNotOnRecord + Self.describe(error)
          lastError = reason
          nothingSent = .other(reason)
          return .failed
        }
        before = (restoreRecord, restoreLookup)
        restoreRecord = record
        restoreLookup = nil
      }
    }

    // Going back takes a backup of the half-written state it replaces.
    // The state before the write is still the one it goes back to.
    if case .automaticRestore(let original) = job { backupBeforeTheWrite.backup = original }
    writeChangesLighting.isSet = changesLighting(job)

    let started = connection
    let phaseBefore = phase
    let unsavedBefore = recordedUnsaved
    isBusy = true
    isSending = true
    draft.isLocked = true
    phase = .writing(WriteProgress(report: .config, step: .reading))
    // What the write or the restore was decided against: the review was
    // built on this read, and the flows checked it against the review.
    let reviewed = snapshot.map { ReviewedState(config: $0.config, names: $0.names) }

    var result: Result<DeviceSnapshot, SessionError>
    /// The backup of a config pass that stored its report, once a names
    /// pass follows it: the device as it was before the write. The names
    /// pass has a backup of its own, which holds the new config.
    var beforeStoredConfig: Backup?
    switch job {
    case .draft(let content):
      if !forced.isEmpty { await session.countAsUnsaved(forced) }
      result = await run(
        .config(content.config, expecting: reviewed), on: session, connection: started)
      if case .success(let written) = result,
        written.names != content.names || recordedUnsaved.contains(.names)
      {
        // The config pass took a backup exactly when it sent the config.
        // The session names it, whether it stored that backup or found it
        // in the store, and only until its next call.
        if let backup = await session.lastBackup {
          // The device holds and has stored the config from here on. It is
          // shown so now, with the names left in the draft: whatever
          // becomes of the names pass starts from what the device holds.
          beforeStoredConfig = backup
          // Also for the record of the names pass: the state before this
          // write is the one before its settings, not the one between.
          backupBeforeTheWrite.backup = backup
          take(written)
          draft.rebase(onto: Self.content(of: written), discardingEdits: false)
          await backups.refresh()
        }
        // The device now holds the config this write stored, and the names
        // that were reviewed.
        result = await run(
          .names(
            content.names,
            expecting: reviewed.map { ReviewedState(config: written.config, names: $0.names) }),
          on: session, connection: started)
      }
    case .restore(let backup, namesOnly: true):
      // The config is the backup's already, by the read this was decided
      // against, and the session sends no names to a device that holds
      // another config than that by now.
      result = await run(
        .names(backup.names, expecting: reviewed), on: session, connection: started)
    case .restore(let backup, namesOnly: false), .automaticRestore(let backup):
      result = await run(
        .restore(backup, expecting: reviewed), on: session, connection: started)
    }

    let outcome = await conclude(
      job, result, on: session, connection: started, phaseBefore: phaseBefore,
      unsavedBefore: unsavedBefore, beforeStoredConfig: beforeStoredConfig)
    // A restore that sent nothing has not begun: what was on record before
    // it is on record again, with what the model knew of its backup.
    if let before, Self.sentNothing(outcome, nothingSent) {
      putOnRecord(restore: before.record)
      restoreLookup = before.lookup
    }

    backupBeforeTheWrite.backup = nil
    writeChangesLighting.isSet = false
    unsavedChangedLighting =
      !recordedUnsaved.isEmpty && environment.pendingSaves.unsavedChangedLighting(for: id)
    isSending = false
    if case .unreadable = phase {
      // Stays locked until a read succeeds.
    } else {
      draft.isLocked = false
    }
    let tookABackup = lastProgress.map { $0.step != .reading } ?? false
    endOperation()
    if tookABackup { await backups.refresh() }
    return outcome
  }

  /// Whether a call that ended with `outcome` sent nothing to the device:
  /// it was refused or cancelled, or failed with a `nothingSent`.
  private static func sentNothing(_ outcome: WriteOutcome, _ reason: NothingSentReason?) -> Bool {
    switch outcome {
    case .written: false
    case .refused, .cancelled: true
    case .failed: reason != nil
    }
  }

  /// Makes one call on the session, shows its steps and keeps the record of
  /// unsaved reports in step with it.
  private func run(
    _ pass: Pass, on session: QuadroSession, connection started: Int
  ) async -> Result<DeviceSnapshot, SessionError> {
    lastProgress = nil
    // The session reports each step from its own actor; they are shown
    // here in order, and all of them before the outcome is.
    let (steps, continuation) = AsyncStream.makeStream(
      of: WriteProgress.self, bufferingPolicy: .bufferingOldest(Self.mostProgressSteps))
    let showing = Task {
      for await step in steps { show(step, connection: started) }
    }
    // The session has put the report on record as unsaved by the time it
    // reports `.writing`, and sends no set it could not put on record: in
    // case the app does not live to see the write end.
    let progress: WriteProgressHandler = { step in continuation.yield(step) }

    let result: Result<DeviceSnapshot, SessionError>
    do {
      switch pass {
      case .config(let config, let expecting):
        result = .success(
          try await session.write(config, expecting: expecting, progress: progress))
      case .names(let names, let expecting):
        result = .success(
          try await session.writeNames(names, expecting: expecting, progress: progress))
      case .restore(let backup, let expecting):
        result = .success(
          try await session.restore(backup, expecting: expecting, progress: progress))
      }
    } catch {
      result = .failure(error)
    }
    continuation.finish()
    await showing.value
    // The record is brought in step with how the call ended.
    setUnsaved(await session.unsavedReports)
    return result
  }

  private func show(_ step: WriteProgress, connection started: Int) {
    lastProgress = step
    // Already on record: the session saw to that before the set.
    if step.step == .writing {
      recordedUnsaved.insert(step.report)
      pendingSaveError = nil
    }
    if started == connection { phase = .writing(step) }
  }

  /// Turns what the session returned into state. `phase` is left alone when
  /// the device was detached during the write; everything else is recorded
  /// all the same. `unsavedBefore` is `unsavedReports` as the write began.
  private func conclude(
    _ job: Job, _ result: Result<DeviceSnapshot, SessionError>, on session: QuadroSession,
    connection started: Int, phaseBefore: Phase, unsavedBefore: Set<WriteStage>,
    beforeStoredConfig: Backup?
  ) async -> WriteOutcome {
    /// The call that failed sent nothing. For the first call of a write
    /// that is back to where the write started from, and `false`. After a
    /// config pass that stored its report it is a write that stopped half
    /// way: `failure` says so, and the config is not pending any more.
    @discardableResult func sentNothing(
      _ reason: String, disconnected: Bool = false, backupFailed: Bool = false,
      cancelled: Bool = false
    ) -> Bool {
      guard let beforeStoredConfig else {
        lastError = reason
        nothingSent =
          cancelled ? .cancelled : backupFailed ? .backupFailed(reason) : .other(reason)
        if started == connection { phase = phaseBefore }
        return false
      }
      failure = WriteFailure(
        report: .names, lastStep: lastProgress?.step ?? .reading, backup: beforeStoredConfig,
        disconnected: disconnected, message: reason, mismatches: [],
        storedMayDifferFromBackup: storedMayDiffer(after: job, unsavedBefore: unsavedBefore))
      failure?.wasCancelled = cancelled
      // Only a draft is sent in two passes.
      failedJob = .draft
      if started == connection { phase = .ready }
      return true
    }

    switch result {
    case .success(let written):
      // A draft whose write failed may equal what the device held since,
      // and so count as without edits. It is still what is to be written,
      // now that the device is back to what it held before.
      let intended = job.keepsDraftWhenWritten && failedJob == .draft ? draft.content : nil
      // After a failed restore the draft holds the backup that was to be
      // restored: what becomes of it is `draftOnGoingBack`.
      let discardsEdits =
        !job.keepsDraftWhenWritten
        || draftOnGoingBack(answeredFor: answeredForGoingBack).clearsDraft
      take(written)
      failure = nil
      failedJob = nil
      deviceChangedWhileAway = false
      // Whatever was written, a restore that was begun before is over: it
      // was finished, or gone back from, or given up for what was written.
      putOnRecord(restore: nil)
      draft.rebase(
        onto: Self.content(of: written), discardingEdits: discardsEdits, intended: intended)
      if started == connection { phase = .ready }
      return .written

    case .failure(.writeFailed(let cause, let stage, let backup)):
      await recordFailure(
        of: job, report: stage, backup: backup,
        disconnected: cause as? TransportError == .disconnected,
        message: Self.describe(cause), mismatches: [], kind: nil, unsavedBefore: unsavedBefore,
        beforeStoredConfig: beforeStoredConfig, phase: .writeIncomplete,
        readsAfter: !(cause is CallDeadlinePassed), on: session, connection: started)
      return .failed

    case .failure(.readBackFailed(let cause, let stage, _, let backup)):
      // The set was sent: this is never a write that failed, whatever the
      // read was answered with. `lastStep` says which read-back it was.
      let disconnected = cause as? TransportError == .disconnected
      await recordFailure(
        of: job, report: stage, backup: backup, disconnected: disconnected,
        message: Self.describe(cause), mismatches: [],
        kind: disconnected ? .disconnected : .readBackFailed, unsavedBefore: unsavedBefore,
        beforeStoredConfig: beforeStoredConfig, phase: .writeIncomplete,
        readsAfter: !(cause is CallDeadlinePassed), on: session, connection: started)
      return .failed

    case .failure(.verifyFailed(let expected, let actual, let stage, let backup)):
      await recordFailure(
        of: job, report: stage, backup: backup, disconnected: false,
        message: "the device read back differently from what was written",
        mismatches: Self.mismatches(
          expected: expected, actual: actual, stage: stage, backup: backup),
        // An answer that is no report at all says nothing of what the
        // device holds.
        kind: Self.isValid(actual, as: stage) ? .mismatch : .readBackFailed,
        unsavedBefore: unsavedBefore, beforeStoredConfig: beforeStoredConfig,
        phase: .verifyFailed, on: session, connection: started)
      return .failed

    case .failure(.blocked(let findings)):
      sentNothing("a setting has a value that cannot be written")
      // Only a draft is checked against the rules.
      let config =
        if case .draft(let content) = job { content.config } else {
          QuadroConfig(sensorOffsets: [], fans: [])
        }
      return .refused(
        .blocked(
          findings.map { finding in
            DraftIssue(
              kind: .rule(finding.code), severity: finding.severity, fan: finding.fan,
              zone: finding.zone, fields: DraftIssues.fields(of: finding, in: config))
          }))

    case .failure(.busy):
      return sentNothing("the device is busy") ? .failed : .refused(.busy)

    case .failure(.deviceChanged(let read)):
      // Something else changed the device since the read this was decided
      // against. What it holds now is shown, with the draft's edits kept
      // against it: the list of changes is the true one again.
      if started == connection {
        take(read)
        draft.rebase(
          onto: Self.content(of: read), discardingEdits: false, intended: intendedAcrossARead)
        deviceChangedWhileAway = false
      }
      guard beforeStoredConfig != nil else {
        // A refusal, like one made before the call: nothing to put on
        // record but what was read.
        if started == connection { phase = phaseBefore }
        return .refused(.deviceChanged)
      }
      // Between the two passes of one write: the settings are stored, and
      // the names were not sent.
      sentNothing("the device’s settings changed since the app last read them")
      return .failed

    case .failure(.cancelled):
      let reason =
        beforeStoredConfig == nil
        ? "cancelled"
        : "cancelled after the settings were saved; the names were not written"
      return sentNothing(reason, cancelled: true) ? .failed : .cancelled

    case .failure(.unreadable(let error)):
      sentNothing(Self.describe(error))
      if started == connection { phase = .unreadable(.malformed(error)) }
      return .failed

    case .failure(.doesNotFit(let error)):
      sentNothing(Self.describe(error))
      return .failed

    case .failure(.readFailed(let cause)):
      sentNothing(
        Self.describe(cause), disconnected: cause as? TransportError == .disconnected)
      return .failed

    case .failure(.backupFailed(let cause)):
      sentNothing(Self.describe(cause), backupFailed: true)
      return .failed

    case .failure(.notRecorded(let cause, let stage, let backup)):
      let reason =
        cause is ExchangeNotLogged
        ? Self.exchangesNotRecorded : Self.notOnRecord + Self.describe(cause)
      switch (job, stage) {
      case (.restore(_, namesOnly: false), .names), (.automaticRestore, .names):
        // Half a restore: its config is on the device and stored, its
        // names were not sent.
        await recordFailure(
          of: job, report: .names, backup: backup, disconnected: false, message: reason,
          mismatches: [], kind: .notSent, unsavedBefore: unsavedBefore,
          beforeStoredConfig: nil, phase: .ready, on: session, connection: started)
      default:
        sentNothing(reason)
      }
      return .failed
    }
  }

  /// How `lastError` begins when a restore was not started because it
  /// could not be put on record as begun first.
  static let restoreNotOnRecord =
    "the app could not note the restore as begun: "

  /// How `lastError` and `WriteFailure.message` begin when a report was not
  /// sent because it could not be put on record as unsaved first.
  static let notOnRecord =
    "the app could not update its list of unconfirmed saves: "

  /// `lastError` when a set was stopped because its bytes could not be
  /// kept in the record of exchanges with real devices.
  static let exchangesNotRecorded =
    "Nothing was sent: the exchange log could not be written."

  /// Whether, after `job` failed, the device may have stored other
  /// settings than `failure.backup`. `unsavedBefore` is `unsavedReports` as
  /// the call began; `unsavedReports` must be as the call left it.
  ///
  /// A report that is not unsaved is stored as the device holds it. For a
  /// draft or a restore the backup is the device as the call found it, so
  /// only a report that was unsaved then, and still is, can be stored as
  /// something else. A restore of the automatic backup goes back to an
  /// older backup: there every report it left unsaved can.
  private func storedMayDiffer(after job: Job, unsavedBefore: Set<WriteStage>) -> Bool {
    !unsavedBefore.isDisjoint(with: recordedUnsaved)
      || (job.keepsDraftWhenWritten && !recordedUnsaved.isEmpty)
  }

  /// `kind` is `nil` for a failure whose kind follows from the rest, as
  /// `WriteFailure.init` says. `unsavedBefore` is `unsavedReports` as the
  /// call began. `backup` is the one the failed call took;
  /// `beforeStoredConfig` the one of a config pass before it. Without
  /// `readsAfter` the device is not read once the failure is on record, and
  /// `deviceEqualsBackup` stays `nil`: after a call the session gave up at
  /// its deadline, which may still be under way on a device that has
  /// stopped answering.
  private func recordFailure(
    of job: Job, report: WriteStage, backup: Backup, disconnected: Bool, message: String,
    mismatches: [FieldChange], kind: WriteFailure.Kind?, unsavedBefore: Set<WriteStage>,
    beforeStoredConfig: Backup?, phase failed: Phase, readsAfter: Bool = true,
    on session: QuadroSession, connection started: Int
  ) async {
    // A draft sent in two passes took two backups, and the second holds
    // the config the first pass stored.
    var beforeTheWrite = beforeStoredConfig ?? backup
    // A restore of the automatic backup that fails took a backup of the
    // half-written state. The one worth going back to is still the first.
    if case .automaticRestore(let original) = job { beforeTheWrite = original }
    failure = WriteFailure(
      report: report, lastStep: lastProgress?.step ?? .writing, backup: beforeTheWrite,
      disconnected: disconnected, message: message, mismatches: mismatches, kind: kind,
      storedMayDifferFromBackup: storedMayDiffer(after: job, unsavedBefore: unsavedBefore))
    failure?.callDidNotReturn = !readsAfter
    switch job {
    case .draft: failedJob = .draft
    case .restore(let restored, _): failedJob = .restore(restored)
    case .automaticRestore: break
    }

    var held: DeviceSnapshot?
    if started == connection {
      phase = failed
      // What the device holds now, if it still answers; if not, the last
      // read stays.
      if readsAfter { held = try? await session.read() }
    }
    if let held {
      failure?.deviceEqualsBackup =
        held.config == beforeTheWrite.config && held.names == beforeTheWrite.names
    } else {
      // Something may have reached the device, and nothing was read since.
      lastReadIsOutdated = true
    }
    switch (job, held) {
    case (.draft(let sent), let held?):
      take(held)
      // A device that did not take the report, or had lost an earlier one
      // unseen, answers with other settings than it was sent.
      draft.rebase(onto: Self.content(of: held), discardingEdits: false, intended: sent)
    case (.automaticRestore, let held?):
      take(held)
      draft.rebase(onto: Self.content(of: held), discardingEdits: false, intended: draft.content)
    case (.restore(let restored, _), let held?):
      take(held)
      // The draft is gone, as the confirmation said. What is to be written
      // from here on is the whole backup, its names included, whichever
      // report the restore stopped at: writing again finishes the restore.
      draft.rebase(
        onto: Self.content(of: held), discardingEdits: true, intended: Self.content(of: restored))
    case (.restore(let restored, _), nil):
      // The draft is gone all the same. With no answer, the whole backup is
      // shown against the last read.
      guard let device = draft.device else { break }
      draft.rebase(onto: device, discardingEdits: true, intended: Self.content(of: restored))
    case (.draft, nil), (.automaticRestore, nil):
      // The last read stays, and the draft with it.
      break
    }
  }

  /// The fields in which the device's answer differs from what was sent.
  /// The other report is the backup's on both sides, so only fields of
  /// `stage` can differ.
  private static func mismatches(
    expected: [UInt8], actual: [UInt8], stage: WriteStage, backup: Backup
  ) -> [FieldChange] {
    switch stage {
    case .config:
      guard let sent = try? ConfigBlob(validating: expected),
        let answered = try? ConfigBlob(validating: actual)
      else { return [] }
      return DraftDiff.changes(
        from: DraftContent(reading: sent, names: backup.names),
        to: DraftContent(reading: answered, names: backup.names))
    case .names:
      guard let sent = try? NameTable(validating: expected),
        let answered = try? NameTable(validating: actual)
      else { return [] }
      let config = backup.config.decode()
      return DraftDiff.changes(
        from: DraftContent(config: config, names: sent),
        to: DraftContent(config: config, names: answered))
    }
  }

  /// Whether `bytes` are a valid report of the kind `stage` sends.
  private static func isValid(_ bytes: [UInt8], as stage: WriteStage) -> Bool {
    switch stage {
    case .config: (try? ConfigBlob(validating: bytes)) != nil
    case .names: (try? NameTable(validating: bytes)) != nil
    }
  }

  private func setUnsaved(_ reports: Set<WriteStage>) {
    guard reports != recordedUnsaved else { return }
    recordedUnsaved = reports
    // With nothing unsaved the record names no backup any more, and says
    // nothing of the lighting.
    if reports.isEmpty {
      backupOnRecord = nil
      backupGoneFromRecord = nil
      unsavedChangedLighting = false
    }
    do {
      try environment.pendingSaves.record(reports, for: id)
      pendingSaveError = nil
    } catch {
      pendingSaveError = Self.describe(error)
    }
  }

  private static func describe(_ error: any Error) -> String {
    FailureReason.describe(error)
  }

  // MARK: - Private: one operation at a time

  private func waitUntilIdle() async {
    while isBusy {
      await withCheckedContinuation { idleWaiters.append($0) }
    }
  }

  private func endOperation() {
    isBusy = false
    let waiters = idleWaiters
    idleWaiters = []
    for waiter in waiters { waiter.resume() }
  }

  // MARK: - Private: status

  /// Shows every valid status report of `transport` until `detach`. When
  /// the stream ends, `live` is marked stale and the stream is asked for
  /// again after a wait that doubles from 0.5 s to 5 s.
  private func followStatus(of transport: any QuadroTransport) {
    statusTask?.cancel()
    statusTask = Task { [weak self, sleep = environment.sleep] in
      var delay = Self.firstResubscribeDelay
      while !Task.isCancelled {
        do {
          for try await bytes in await transport.statusReports() {
            if Task.isCancelled || self == nil { return }
            // A report of the wrong length or ID is dropped.
            guard let report = try? StatusReport(validating: bytes) else { continue }
            self?.show(report)
            delay = Self.firstResubscribeDelay
          }
        } catch {
          // The stream ends by throwing when the device goes away: handled
          // below, like a stream that ends without a word.
        }
        if Task.isCancelled || self == nil { return }
        self?.liveIsStale = true
        do {
          try await sleep(delay)
        } catch {
          // The wait throws when `detach` cancels this task.
          return
        }
        delay = min(delay * 2, Self.longestResubscribeDelay)
      }
    }
  }

  private func show(_ report: StatusReport) {
    live = report
    liveIsStale = false
    lastReportAt = environment.now()
    draft.setStatus(report)
    watchForStaleReadings()
  }

  /// Marks the readings stale when no report follows the one just shown
  /// within `AppEnvironment.readingsStaleAfter`: a device that stays
  /// listed and stops sending is not shown as current for ever. Each
  /// report starts the wait anew.
  private func watchForStaleReadings() {
    staleTask?.cancel()
    guard let limit = environment.readingsStaleAfter else { return }
    staleTask = Task { [weak self, sleep = environment.sleep] in
      do {
        try await sleep(limit)
      } catch {
        // Cancelled: a newer report came, or the device went.
        return
      }
      if Task.isCancelled { return }
      self?.liveIsStale = true
    }
  }
}

/// One flag, set on the main actor and read from a session's actor.
private final class FlagBox: Sendable {
  private let held = Mutex(false)

  var isSet: Bool {
    get { held.withLock { $0 } }
    set { held.withLock { $0 = newValue } }
  }
}

/// One backup, set on the main actor and read from a session's actor.
private final class BackupBox: Sendable {
  private let held = Mutex<Backup?>(nil)

  var backup: Backup? {
    get { held.withLock { $0 } }
    set { held.withLock { $0 = newValue } }
  }
}

/// What `lastError`, `NothingSentReason`, `UnreadableReason.readFailed`,
/// `WriteFailure.message` and `pendingSaveError` say of an error: words a
/// person can read, never a dump of the error's fields, and never nothing.
enum FailureReason {
  static func describe(_ error: any Error) -> String {
    let reason =
      switch error {
      case let error as SessionError: describe(error)
      case let error as TransportError: describe(error)
      case is ExchangeNotLogged: "the exchange log could not be written"
      case is CallDeadlinePassed:
        "the device has not answered a request; disconnect the device and connect it again"
      case is SessionEnded:
        "the device has not answered an earlier request; disconnect the device and connect it again"
      case let error as StoreError: describe(error)
      case let error as ReportError: describe(error)
      case let error as ApplyError: describe(error)
      case let error as BackupError: describe(error)
      case let error as BackupStampsTaken: describe(error)
      case is BackupNotReadBack:
        "the backup of the current settings could not be read back after it was saved"
      case let error as DecodingError: describe(error)
      case is CancellationError: "cancelled"
      default: describeForeign(error)
      }
    return reason.isEmpty ? String(describing: type(of: error)) : reason
  }

  private static func describe(_ error: SessionError) -> String {
    switch error {
    case .busy: "the device is busy"
    case .cancelled: "cancelled"
    case .readFailed(let cause): describe(cause)
    case .deviceChanged: "the device’s settings changed since the app last read them"
    case .unreadable(let error): describe(error)
    case .blocked: "a setting has a value that cannot be written"
    case .doesNotFit(let error): describe(error)
    case .backupFailed(let cause): describe(cause)
    case .notRecorded(let cause, _, _): describe(cause)
    case .writeFailed(let cause, _, _): describe(cause)
    case .readBackFailed(let cause, _, _, _): describe(cause)
    case .verifyFailed: "the device read back differently from what was written"
    }
  }

  private static func describe(_ error: TransportError) -> String {
    switch error {
    case .disconnected: "the device is not connected"
    case .timedOut: "the device did not answer in time"
    case .rejected(let reason): naming("the device refused the request", reason)
    }
  }

  private static func describe(_ error: StoreError) -> String {
    switch error {
    case .io(let what): naming("a file could not be read or written", what)
    case .malformed(let what): naming("not in the expected format", brief(what))
    case .invalidSerial: "not a serial number"
    case .nameEmpty: "the name is empty"
    case .nameTooLong: "the name is too long"
    case .nameTaken(let name): naming("the name is taken", name)
    case .notFound: "not found"
    }
  }

  private static func describe(_ error: ReportError) -> String {
    switch error {
    case .wrongLength(let expected, let actual):
      "data of the wrong size (\(actual) bytes, not \(expected))"
    case .wrongReportID(let expected, let actual):
      "data of the wrong kind (ID \(actual), not \(expected))"
    case .badChecksum:
      "damaged data (checksum mismatch)"
    case .unknownStructure:
      "data in a format this app does not know"
    }
  }

  private static func describe(_ error: ApplyError) -> String {
    switch error {
    case .valueDoesNotFit(let field, let value):
      "the value \(value) does not fit \(field)"
    case .wrongCount(let field, let expected, let actual):
      "\(field) has \(actual) values, expected \(expected)"
    }
  }

  private static func describe(_ error: BackupError) -> String {
    switch error {
    case .alreadyExists(let id): naming("already exists", id)
    case .notFound(let id): naming("not found", id)
    // The payload can be the path of a stored backup: its last two parts
    // name the device and the backup, and the rest is where the person
    // keeps their files.
    case .malformed(let what):
      naming(
        "malformed",
        what.hasPrefix("/")
          ? URL(fileURLWithPath: what).pathComponents.suffix(2).joined(separator: "/") : what)
    }
  }

  /// Whole sentences, unlike the rest: this one is something a person can
  /// do something about, and has to say what.
  private static func describe(_ error: BackupStampsTaken) -> String {
    "A backup name for this moment is already in use. Wait a minute, or delete old backups of"
      + " this device."
  }

  /// What was expected and where, without the context Swift prints with it.
  private static func describe(_ error: DecodingError) -> String {
    func place(_ context: DecodingError.Context) -> String {
      let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }
      return path.isEmpty ? "" : " at " + path.joined(separator: ".")
    }
    switch error {
    case .keyNotFound(let key, let context):
      return "the key \"\(key.stringValue)\" is missing" + place(context)
    case .typeMismatch(let type, let context):
      return "expected \(type)" + place(context)
    case .valueNotFound(let type, let context):
      return "expected \(type)" + place(context) + ", found nothing"
    case .dataCorrupted(let context):
      return "the data cannot be read" + place(context)
    @unknown default:
      return "the data cannot be read"
    }
  }

  /// A `DecodingError` as Swift prints it starts with the name of its
  /// case: `keyNotFound(…` with all its fields, or, from newer versions of
  /// Swift, `DecodingError.keyNotFound: …`.
  private static let printedDecodingErrors = [
    "keyNotFound": "a key is missing",
    "typeMismatch": "a value has another type than expected",
    "valueNotFound": "a value is missing",
    "dataCorrupted": "the data cannot be read",
  ]

  /// `text`, a payload other code made, cut down to what can be shown: its
  /// first sentence, or for a printed `DecodingError`, which the stores
  /// pass on whole, what kind it is.
  private static func brief(_ text: String) -> String {
    let print =
      text.hasPrefix("DecodingError.") ? text.dropFirst("DecodingError.".count) : text[...]
    let printed = printedDecodingErrors.first { name, _ in
      print.hasPrefix(name + "(") || print.hasPrefix(name + ":")
    }
    if let printed { return printed.value }
    let firstLine = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
    return firstLine.range(of: ". ").map { String(firstLine[..<$0.lowerBound]) } ?? firstLine
  }

  /// An error that is none of the above. One that describes itself is given
  /// in its own words, followed by the reason of the error underneath it
  /// when that has one: the system's sentence for a file names the file and
  /// its folder, never the path. One that does not is shown as Swift
  /// prints it.
  private static func describeForeign(_ error: any Error) -> String {
    let bridged = error as NSError
    guard let sentence = ownWords(of: bridged) else { return printed(error) }
    guard let underlying = bridged.userInfo[NSUnderlyingErrorKey] as? NSError,
      let reason = trimmed(underlying.localizedFailureReason) ?? ownWords(of: underlying),
      !sentence.contains(reason)
    else { return sentence }
    return [sentence, reason].map(closed).joined(separator: " ")
  }

  /// What `error` says of itself; `nil` when that is nothing, or only the
  /// system's stand-in for an error without a description, which numbers
  /// the error within its domain ("The operation couldn’t be completed.
  /// (… error 1.)", in the language of the system).
  private static func ownWords(of error: NSError) -> String? {
    guard let sentence = trimmed(error.localizedDescription), !sentence.contains(error.domain)
    else { return nil }
    return sentence
  }

  /// `error` as Swift prints it. For an error object that is its domain,
  /// code and user info: only the first two are given. The marker Swift
  /// puts into the name of a private type changes from build to build and
  /// is left out.
  private static func printed(_ error: any Error) -> String {
    let text = String(describing: error)
    guard !text.hasPrefix("Error Domain=") else {
      let bridged = error as NSError
      return "\(bridged.domain) error \(bridged.code)"
    }
    return text.replacing(/\(unknown context at \$[0-9a-fA-F]+\)\./, with: "")
  }

  /// `prefix`, followed by `detail` when there is any.
  private static func naming(_ prefix: String, _ detail: String) -> String {
    trimmed(detail).map { "\(prefix): \($0)" } ?? prefix
  }

  private static func trimmed(_ text: String?) -> String? {
    guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
    else { return nil }
    return text
  }

  /// `sentence` with a full stop, unless it ends in a mark already.
  private static func closed(_ sentence: String) -> String {
    guard let last = sentence.last, !".!?…".contains(last) else { return sentence }
    return sentence + "."
  }
}
