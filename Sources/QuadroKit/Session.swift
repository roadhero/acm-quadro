import Foundation
import Synchronization

/// The config, names and status of one device, read together.
public struct DeviceSnapshot: Equatable, Sendable {
  /// The only firmware the protocol facts were confirmed on. Other versions
  /// are written to all the same; the app shows a warning instead.
  public static let verifiedFirmware = 1034

  public var config: ConfigBlob
  public var names: NameTable
  public var status: StatusReport

  public var firmwareVerified: Bool { status.firmware == Self.verifiedFirmware }

  public init(config: ConfigBlob, names: NameTable, status: StatusReport) {
    self.config = config
    self.names = names
    self.status = status
  }
}

/// The two reports a caller last read from a device, and decided on: a
/// write or a restore that is given one sends nothing to a device that
/// holds anything else by then.
public struct ReviewedState: Equatable, Sendable {
  public var config: ConfigBlob
  public var names: NameTable

  public init(config: ConfigBlob, names: NameTable) {
    self.config = config
    self.names = names
  }
}

/// Which of the two reports a write was sending when it failed.
public enum WriteStage: Sendable, Equatable { case config, names }

/// One step of a write, in the order the session takes them.
public enum WriteStep: Sendable, Equatable, CaseIterable {
  /// Reading the config, names and status the device holds.
  case reading
  /// Storing what was read as a backup.
  case backingUp
  /// Setting the report.
  case writing
  /// Reading the report back before the save. Only with `verifyBeforeSave`.
  case verifyingWrite
  /// Waiting between the set and the save.
  case waiting
  /// Sending the save.
  case saving
  /// Reading the report back after the save.
  case verifyingSave
}

/// The step a write is about to start, and the report it belongs to.
/// `.reading` and `.backingUp` carry the report about to be sent: `.config`
/// for a restore, which sends both.
public struct WriteProgress: Sendable, Equatable {
  public var report: WriteStage
  public var step: WriteStep

  public init(report: WriteStage, step: WriteStep) {
    self.report = report
    self.step = step
  }
}

/// Called on the session's actor immediately before each step starts, in
/// order, and never for a step that did not start. It is synchronous and
/// holds up the write while it runs, so it must return quickly: hand the
/// value on (to a `Task` on another actor, or a stream) and return. It must
/// not wait on the session it was called by.
public typealias WriteProgressHandler = @Sendable (WriteProgress) -> Void

public enum SessionError: Error, Sendable {
  /// Another call on this session is still running.
  case busy
  /// The task was cancelled before anything was sent to the device.
  case cancelled
  /// The device could not be read: the transport threw, or its status report
  /// was not valid. Nothing was sent and no backup was taken.
  case readFailed(any Error)
  /// The device's config or names failed validation: never written.
  case unreadable(ReportError)
  /// The device holds other settings or names than the caller expected
  /// (`expecting:`): something else changed it since the caller read it.
  /// Nothing was sent and no backup was taken. The payload is what the
  /// device was read to hold now.
  case deviceChanged(DeviceSnapshot)
  /// The blocks `Rules` found. Nothing was sent.
  case blocked([Finding])
  /// The config has a value its field cannot hold. Nothing was sent.
  case doesNotFit(ApplyError)
  /// The state of the device could not be stored first. Nothing was sent.
  case backupFailed(any Error)
  /// The caller's record of `stage` as unsaved could not be made
  /// (`recordingUnsaved` threw), so that report was not set. In a restore
  /// whose `stage` is `.names` the config was set, saved and verified
  /// before; in every other call nothing was sent. `backup` is the state
  /// before the call, and is in the store.
  case notRecorded(any Error, stage: WriteStage, backup: Backup)
  /// The set, the wait or the save threw. After a failed set or wait the
  /// save was not sent. `backup` is the state before the call.
  case writeFailed(any Error, stage: WriteStage, backup: Backup)
  /// The set was sent and taken without an error, and the report could not
  /// be read back: the read threw. Nothing says what the device holds.
  /// With `afterSave` the save was sent and taken too; without, the save
  /// was not sent. `backup` is the state before the call.
  case readBackFailed(any Error, stage: WriteStage, afterSave: Bool, backup: Backup)
  /// The device answered a read-back with other bytes than were sent. When
  /// that was the read-back before the save, the save was not sent.
  case verifyFailed(expected: [UInt8], actual: [UInt8], stage: WriteStage, backup: Backup)
}

/// Why a call on the transport failed: it had not returned when the
/// session's deadline passed, and the session stopped waiting for it. The
/// cause a `SessionError` carries then. Unlike `TransportError.timedOut`,
/// which a transport throws when its own call has ended, this says nothing
/// of the call: it may still be carried out.
public struct CallDeadlinePassed: Error, Equatable, Sendable {
  public var deadline: Duration

  public init(deadline: Duration) {
    self.deadline = deadline
  }
}

/// Why a call on a session failed at once, with nothing asked of the
/// device: an earlier call on it was given up at its deadline and may still
/// be under way. The session is of no further use; the device is to be
/// disconnected and connected again, which gives it a new one.
public struct SessionEnded: Error, Equatable, Sendable {
  public var after: CallDeadlinePassed

  public init(after: CallDeadlinePassed) {
    self.after = after
  }
}

/// Why a backup could not be stored: every stamp tried for it, a second
/// apart from the time of the call on, is taken by a backup of other
/// settings. Carried by `SessionError.backupFailed`.
public struct BackupStampsTaken: Error, Equatable, Sendable {
  /// How many stamps were tried.
  public var attempts: Int
  /// The backup that has the last of them.
  public var lastID: String

  public init(attempts: Int, lastID: String) {
    self.attempts = attempts
    self.lastID = lastID
  }
}

/// Why a backup does not count as stored: the store took it without an
/// error and did not give it back, in the same reports under the same
/// stamp, when it was loaded straight after. Carried by
/// `SessionError.backupFailed`.
public struct BackupNotReadBack: Error, Equatable, Sendable {
  /// The backup that was stored.
  public var id: String

  public init(id: String) {
    self.id = id
  }
}

/// The only way the kit writes to a device: read, back up, set, read back
/// and compare, wait, save, read back and compare again. One call runs at a
/// time.
///
/// The device is given time. A read 2 ms after a set was refused on a
/// device, and a set straight after refused reads hung and left it refusing
/// everything. So every read-back comes `settleTime` after its set or save,
/// a refused read-back is tried once more after `readRetryPause`, and after
/// a set, a save or a refused read-back that no read has followed, the next
/// request of any call waits out the longer of the two first.
public actor QuadroSession {
  private let transport: any QuadroTransport
  private let backups: any BackupStore
  private let saveDelay: Duration
  private let settleTime: Duration
  private let readRetryPause: Duration
  private let callDeadline: Duration?
  private let verifyBeforeSave: Bool
  private let sleep: @Sendable (Duration) async throws -> Void
  private let now: @Sendable () -> Date
  private let recordUnsaved: (@Sendable (Set<WriteStage>, Backup) throws -> Void)?
  /// The actor is reentrant at every `await`, so isolation alone does not
  /// keep two write sequences apart.
  private var busy = false
  /// The reports that were set without a save that is known to have stored
  /// them: the device may hold them live only, so writing the same bytes
  /// again is not a no-op.
  private var unsaved: Set<WriteStage> = []
  /// A set, a save or a refused read-back went out and no read has been
  /// answered since: the device is owed a pause before the next request.
  /// Raised before the request, so one that throws or never returns leaves
  /// it raised.
  private var owesPause = false
  /// Set when a call was given up at its deadline: that call may still be
  /// under way, and anything sent now would queue behind it and reach the
  /// device straight after it. The session takes no further call.
  private var ended: SessionEnded?
  /// How many stamps, a second apart, a backup is tried under before the
  /// write gives up.
  private static let backupStampAttempts = 60
  private var storedBackup: Backup?

  /// `saveDelay` is the wait between a set and the save; shorter gaps than
  /// the default are untested on a device. `settleTime` is the wait between
  /// a set or a save and its read-back, and `readRetryPause` the wait
  /// before the one second try of a read-back that was refused; the least
  /// that holds on a device is not measured, and the defaults are a guess
  /// with margin. A time of zero is not slept. With a `callDeadline`, a
  /// call on the transport that has not returned by then is given up and
  /// fails with `CallDeadlinePassed`; the deadline is timed by `sleep`,
  /// so it is for a `sleep` that takes the time it is asked for, and it
  /// should be longer than the transport's own timeout. Without one a call
  /// that never returns is waited for for ever. After a call was given up
  /// the session takes no further call: each fails at once with
  /// `.readFailed(SessionEnded)`. With `verifyBeforeSave` a set
  /// that the device did not take is never saved; without it the sequence
  /// is set, wait, save, read back. `resuming` names the reports an earlier
  /// session set without a confirmed save (its `unsavedReports`): they are
  /// sent and saved again even when they equal what the device holds.
  /// `recordingUnsaved` is called on the session's actor immediately before
  /// each set, with every report that will be unsaved once the set is out
  /// and the backup the call took before it, which is in the store, so
  /// that the caller can put both on record where they outlive it. When
  /// it throws, the report is not set and the call fails with
  /// `.notRecorded`. It is synchronous and holds up the write while it runs.
  public init(
    transport: any QuadroTransport, backups: any BackupStore,
    saveDelay: Duration = .seconds(4),
    settleTime: Duration = .seconds(1),
    readRetryPause: Duration = .seconds(1),
    callDeadline: Duration? = nil,
    verifyBeforeSave: Bool = true,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    now: @escaping @Sendable () -> Date = Date.init,
    resuming unsaved: Set<WriteStage> = [],
    recordingUnsaved: (@Sendable (Set<WriteStage>, Backup) throws -> Void)? = nil
  ) {
    self.transport = transport
    self.backups = backups
    self.saveDelay = saveDelay
    self.settleTime = settleTime
    self.readRetryPause = readRetryPause
    self.callDeadline = callDeadline
    self.verifyBeforeSave = verifyBeforeSave
    self.sleep = sleep
    self.now = now
    self.unsaved = unsaved
    self.recordUnsaved = recordingUnsaved
  }

  /// The reports that were set without a save that is known to have stored
  /// them. Not empty after a write that failed between its set and its last
  /// read-back; hand it to `resuming:` of the next session for this device.
  public var unsavedReports: Set<WriteStage> { unsaved }

  /// Makes `reports` count as set without a confirmed save, as `resuming:`
  /// does for a new session: the next `write` or `writeNames` sends and
  /// saves them again even when they equal what the device holds. For a
  /// caller that has reason to doubt what the device has stored and no
  /// other session to make: this one keeps what it owes the device and
  /// whether it has ended. Nothing is sent or put on record by this: the
  /// next call that sets a report does both.
  public func countAsUnsaved(_ reports: Set<WriteStage>) {
    unsaved.formUnion(reports)
  }

  /// The backup of what the device held before the last `write`,
  /// `writeNames` or `restore`, as the store has it: stored by that call, or
  /// one already there that holds the same state. `nil` when that call
  /// stored none, and then it sent nothing either. It is the backup the
  /// call's `writeFailed` or `verifyFailed` carries. A `read` leaves it be.
  ///
  /// Its date is the time of the call unless that stamp was taken by a
  /// backup of another state: then it is up to 59 seconds later.
  public var lastBackup: Backup? { storedBackup }

  public func read() async throws(SessionError) -> DeviceSnapshot {
    try begin()
    defer { busy = false }
    return try await load()
  }

  /// Writes `config` onto the config the device holds now, saves it and
  /// verifies it. A config that changes nothing is not sent, unless an
  /// earlier config write ended without a confirmed save. Warnings from
  /// `Rules` do not stop a write. With `expecting`, a device that is read to
  /// hold another config or other names than those is not written:
  /// `config` is a whole config and would put back whatever was changed
  /// behind the caller's last read.
  public func write(
    _ config: QuadroConfig, expecting: ReviewedState? = nil,
    progress: WriteProgressHandler? = nil
  ) async throws(SessionError) -> DeviceSnapshot {
    try begin()
    defer { busy = false }
    storedBackup = nil
    progress?(WriteProgress(report: .config, step: .reading))
    let current = try await load()
    try check(current, holds: expecting)

    // With the config just read: a lighting record the write does not
    // change never blocks it.
    let context = RuleContext(status: current.status, device: current.config.decode())
    let blocks = Rules.check(config, context: context).filter { $0.severity == .block }
    guard blocks.isEmpty else { throw .blocked(blocks) }

    // Patched onto the blob just read, so every unmapped byte is kept.
    var patched = current.config
    do {
      try patched.apply(config)
    } catch {
      throw .doesNotFit(error)
    }
    guard patched != current.config || unsaved.contains(.config) else { return current }

    progress?(WriteProgress(report: .config, step: .backingUp))
    let backup = try saveBackup(of: current)
    try checkNotCancelled()
    try await send(patched.bytes, stage: .config, backup: backup, progress: progress)
    return DeviceSnapshot(
      config: patched, names: current.names, status: await latestStatus(or: current.status))
  }

  /// Writes the name table, saves it and verifies it. A table equal to the
  /// device's is not sent, unless an earlier names write ended without a
  /// confirmed save. `expecting` as for `write`.
  public func writeNames(
    _ names: NameTable, expecting: ReviewedState? = nil, progress: WriteProgressHandler? = nil
  ) async throws(SessionError) -> DeviceSnapshot {
    try begin()
    defer { busy = false }
    storedBackup = nil
    progress?(WriteProgress(report: .names, step: .reading))
    let current = try await load()
    try check(current, holds: expecting)
    guard names != current.names || unsaved.contains(.names) else { return current }

    progress?(WriteProgress(report: .names, step: .backingUp))
    let backup = try saveBackup(of: current)
    try checkNotCancelled()
    try await send(names.bytes, stage: .names, backup: backup, progress: progress)
    return DeviceSnapshot(
      config: current.config, names: names, status: await latestStatus(or: current.status))
  }

  /// Writes the config of `backup`, then its names, each saved and verified.
  /// Both are always sent, and `Rules` are not consulted: a backup holds what
  /// a device held, which other software may have written against them. The state
  /// being replaced is backed up first, and errors carry that backup, which
  /// is in the store. `expecting` as for `write`: what the restore was
  /// decided against.
  public func restore(
    _ backup: Backup, expecting: ReviewedState? = nil, progress: WriteProgressHandler? = nil
  ) async throws(SessionError) -> DeviceSnapshot {
    try begin()
    defer { busy = false }
    storedBackup = nil
    progress?(WriteProgress(report: .config, step: .reading))
    let current = try await load()
    try check(current, holds: expecting)

    progress?(WriteProgress(report: .config, step: .backingUp))
    let fresh = try saveBackup(of: current)
    try checkNotCancelled()
    try await send(backup.config.bytes, stage: .config, backup: fresh, progress: progress)
    try await send(backup.names.bytes, stage: .names, backup: fresh, progress: progress)
    return DeviceSnapshot(
      config: backup.config, names: backup.names, status: await latestStatus(or: current.status))
  }

  // MARK: - Private

  private func begin() throws(SessionError) {
    try checkNotCancelled()
    // Nothing more on a transport with a call still out on it.
    if let ended { throw .readFailed(ended) }
    guard !busy else { throw .busy }
    busy = true
  }

  /// Before the rules, the backup and anything that is sent: both reports
  /// are compared, whichever of them the call sends.
  private func check(
    _ current: DeviceSnapshot, holds expected: ReviewedState?
  ) throws(SessionError) {
    guard let expected else { return }
    if current.config != expected.config || current.names != expected.names {
      throw .deviceChanged(current)
    }
  }

  /// Called while nothing has been sent yet. A cancellation that arrives
  /// after the first set surfaces as `.writeFailed` instead, since by then
  /// the device has changed.
  private func checkNotCancelled() throws(SessionError) {
    if Task.isCancelled { throw .cancelled }
  }

  private func load() async throws(SessionError) -> DeviceSnapshot {
    let config: [UInt8]
    let names: [UInt8]
    let status: StatusReport
    try await payPause()
    do {
      config = try await get(Report.config, length: ConfigBlob.size)
      names = try await get(Report.names, length: NameTable.size)
      status = try StatusReport(validating: try await nextStatus())
    } catch is CancellationError {
      owesPause = true
      throw .cancelled
    } catch {
      // A read the device refused is as much a sign of one that is not
      // ready as a set is a cause of one: whatever is asked next waits.
      owesPause = true
      throw .readFailed(error)
    }
    do {
      return DeviceSnapshot(
        config: try ConfigBlob(validating: config), names: try NameTable(validating: names),
        status: status)
    } catch {
      throw .unreadable(error)
    }
  }

  /// Stores what was read as a backup stamped with the current time, and
  /// returns the backup that is in the store. The stamp can be taken: by a
  /// write that failed and is retried in the same second, by two writes that
  /// fall in one second, or by the backup a restore is restoring. A stored
  /// backup equal to the new one will do, and is returned as the store has
  /// it, with its own origin; past any other the date moves on a second at a
  /// time, so the state being replaced is always in the store, under a date
  /// up to 59 seconds ahead of the clock. Only the stamp being tried is
  /// compared: a backup of the same state under another stamp is not looked
  /// for. When every stamp tried is taken this throws `BackupStampsTaken`, and
  /// nothing is sent.
  ///
  /// A backup this call stored is loaded from the store before it counts:
  /// one the store does not give back as it was stored throws
  /// `BackupNotReadBack`, and nothing is sent.
  /// The backup returned is `lastBackup` from then on.
  private func saveBackup(of snapshot: DeviceSnapshot) throws(SessionError) -> Backup {
    var backup = makeBackup(of: snapshot, date: now())
    for attempt in 1...Self.backupStampAttempts {
      do {
        try backups.save(backup)
        guard let stored = try stored(backup) else {
          throw BackupNotReadBack(id: backup.id)
        }
        storedBackup = stored
        return stored
      } catch BackupError.alreadyExists(backup.id) {
        let stored: Backup?
        do {
          stored = try self.stored(backup)
        } catch {
          throw .backupFailed(error)
        }
        if let stored {
          storedBackup = stored
          return stored
        }
        if attempt < Self.backupStampAttempts {
          backup = makeBackup(of: snapshot, date: backup.date + 1)
        }
      } catch {
        throw .backupFailed(error)
      }
    }
    throw .backupFailed(
      BackupStampsTaken(attempts: Self.backupStampAttempts, lastID: backup.id))
  }

  /// `backup` as the store lists it: the same reports of the same device
  /// under the same stamp. `nil` when the store has no such backup that
  /// loads.
  private func stored(_ backup: Backup) throws -> Backup? {
    try backups.list(serial: backup.serial).first { $0 == backup }
  }

  private func makeBackup(of snapshot: DeviceSnapshot, date: Date) -> Backup {
    Backup(
      serial: snapshot.status.serial, date: date, firmware: snapshot.status.firmware,
      config: snapshot.config, names: snapshot.names, origin: .automatic)
  }

  /// Sets `report` (a config or a name table), reads it back and compares
  /// (unless `verifyBeforeSave` is off), waits, saves, then reads it back
  /// and compares again.
  private func send(
    _ report: [UInt8], stage: WriteStage, backup: Backup, progress: WriteProgressHandler?
  ) async throws(SessionError) {
    // Never a set on the heels of a set or a refused read. The read this
    // call began with has paid already, and a pass that verified owes
    // nothing, so this waits only if a path is ever added that skips both.
    try await payPause()
    // Cleared only at the end: until then a retry must send and save again.
    let wasUnsaved = unsaved.contains(stage)
    unsaved.insert(stage)
    do {
      // On record before the set: no set whose trace a crash could lose.
      try recordUnsaved?(unsaved, backup)
    } catch {
      if !wasUnsaved { unsaved.remove(stage) }
      throw .notRecorded(error, stage: stage, backup: backup)
    }
    progress?(WriteProgress(report: stage, step: .writing))
    do {
      owesPause = true
      try await bounded { [transport] in try await transport.setFeatureReport(report) }
    } catch let notLogged as ExchangeNotLogged {
      // Stopped before the device: nothing was sent, so nothing is unsaved
      // that was not before.
      if !wasUnsaved { unsaved.remove(stage) }
      throw .notRecorded(notLogged, stage: stage, backup: backup)
    } catch {
      throw .writeFailed(error, stage: stage, backup: backup)
    }
    if verifyBeforeSave {
      // A set the device mangled or ignored is caught here, before the save
      // would store it. So is one that could not be read back: its save is
      // not sent.
      progress?(WriteProgress(report: stage, step: .verifyingWrite))
      try await verify(report, stage: stage, afterSave: false, backup: backup)
    }
    do {
      // A throw here, cancellation included, leaves the save unsent.
      progress?(WriteProgress(report: stage, step: .waiting))
      try await sleep(saveDelay)
      progress?(WriteProgress(report: stage, step: .saving))
      owesPause = true
      try await bounded { [transport] in try await transport.setOutputReport(Report.save) }
    } catch {
      throw .writeFailed(error, stage: stage, backup: backup)
    }
    progress?(WriteProgress(report: stage, step: .verifyingSave))
    try await verify(report, stage: stage, afterSave: true, backup: backup)
    unsaved.remove(stage)
  }

  /// Reads `report` back from the device, `settleTime` after the set or the
  /// save before it, and compares. A read the device refuses is tried once
  /// more after `readRetryPause`. An answer with other bytes is an answer:
  /// it is not asked for again.
  private func verify(
    _ report: [UInt8], stage: WriteStage, afterSave: Bool, backup: Backup
  ) async throws(SessionError) {
    let readBack: [UInt8]
    do {
      try await pause(settleTime)
      readBack = try await readTwiceIfRefused(report)
    } catch {
      // A settle that was cut short is this too: the set is out.
      throw .readBackFailed(error, stage: stage, afterSave: afterSave, backup: backup)
    }
    guard readBack == report else {
      throw .verifyFailed(expected: report, actual: readBack, stage: stage, backup: backup)
    }
  }

  /// One read of the report `report` is, and a second after
  /// `readRetryPause` when the device refused the first. Only a refusal is
  /// tried again: a device that is gone or did not answer in time is not
  /// asked twice, and neither is one whose read is still under way.
  private func readTwiceIfRefused(_ report: [UInt8]) async throws -> [UInt8] {
    owesPause = false
    do {
      return try await get(report[0], length: report.count)
    } catch TransportError.rejected {
      owesPause = true
      try await pause(readRetryPause)
      owesPause = false
      do {
        return try await get(report[0], length: report.count)
      } catch {
        owesPause = true
        throw error
      }
    } catch {
      owesPause = true
      throw error
    }
  }

  /// Waits out what the device is owed before the next request, if anything.
  private func payPause() async throws(SessionError) {
    guard owesPause else { return }
    do {
      try await pause(max(settleTime, readRetryPause))
    } catch {
      // Nothing has been sent in this call yet.
      throw .cancelled
    }
    owesPause = false
  }

  /// `sleep`, unless there is nothing to wait for.
  private func pause(_ duration: Duration) async throws {
    guard duration > .zero else { return }
    try await sleep(duration)
  }

  private func get(_ id: UInt8, length: Int) async throws -> [UInt8] {
    try await bounded { [transport] in
      try await transport.getFeatureReport(id: id, length: length)
    }
  }

  /// A status report that does not come ends the wait and not the session:
  /// it is no request to the device, and nothing queues behind it.
  private func nextStatus() async throws -> [UInt8] {
    try await bounded(endsSession: false) { [transport] in try await transport.nextStatus() }
  }

  /// `call`, given up with `CallDeadlinePassed` when it has not returned
  /// within `callDeadline`. A call that is given up is cancelled
  /// and otherwise left to itself: a transport that ignores cancellation
  /// may still carry it out later. Cancelling the caller cancels the call
  /// and waits for it, as without a deadline.
  private func bounded<Value: Sendable>(
    endsSession: Bool = true, _ call: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    guard let callDeadline else { return try await call() }
    if let ended { throw ended }
    let first = FirstResult<Value>()
    let calling = Task {
      do {
        first.resolve(.success(try await call()))
      } catch {
        first.resolve(.failure(error))
      }
    }
    let timing = Task { [sleep] in
      // A sleep that throws was cancelled: the call returned first.
      guard (try? await sleep(callDeadline)) != nil else { return }
      first.resolve(.failure(CallDeadlinePassed(deadline: callDeadline)))
    }
    defer {
      timing.cancel()
      calling.cancel()
    }
    do {
      return try await withTaskCancellationHandler {
        try await first.value()
      } onCancel: {
        calling.cancel()
      }
    } catch let passed as CallDeadlinePassed {
      if endsSession { ended = SessionEnded(after: passed) }
      throw passed
    }
  }

  /// A new status report, or `earlier` if none can be had: the write is
  /// already verified, and a missing status must not turn it into a failure.
  private func latestStatus(or earlier: StatusReport) async -> StatusReport {
    guard let bytes = try? await nextStatus(),
      let status = try? StatusReport(validating: bytes)
    else { return earlier }
    return status
  }
}

/// The first of several results, for the one caller that waits for it.
private final class FirstResult<Value: Sendable>: Sendable {
  private enum State {
    case empty
    case waited(CheckedContinuation<Value, any Error>)
    case resolved(Result<Value, any Error>)
    case taken
  }

  private let state = Mutex(State.empty)

  /// Later results than the first are dropped.
  func resolve(_ result: Result<Value, any Error>) {
    let waiter: CheckedContinuation<Value, any Error>? = state.withLock { state in
      switch state {
      case .empty:
        state = .resolved(result)
        return nil
      case .waited(let waiter):
        state = .taken
        return waiter
      case .resolved, .taken:
        return nil
      }
    }
    waiter?.resume(with: result)
  }

  /// To be called once.
  func value() async throws -> Value {
    try await withCheckedThrowingContinuation { waiter in
      let result: Result<Value, any Error>? = state.withLock { state in
        guard case .resolved(let result) = state else {
          state = .waited(waiter)
          return nil
        }
        state = .taken
        return result
      }
      if let result { waiter.resume(with: result) }
    }
  }
}
