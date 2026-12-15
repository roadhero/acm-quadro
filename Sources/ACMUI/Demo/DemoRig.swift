import Foundation
import Observation
import QuadroAppCore
import QuadroKit
import Synchronization

public enum DemoRigError: Error, Equatable {
  /// What was waited for did not come within the timeout.
  case timedOut
  /// The rig has no unit with this serial.
  case unknownUnit(String)
  /// The scenario with this id did not reach its `expected` within the timeout.
  case expectedNotReached(scenario: String)
}

/// A way a write of the draft fails on a simulated unit. `DemoRig.arm`
/// prepares one; the write itself is the app's own, through
/// `FlowController.confirm`, and every state below is what the models make
/// of it. Nothing sets a model's state directly.
///
/// The draft is taken to change at least one setting and one name, like
/// `DemoFixtures.applyFrameEdits`, so that a write has two passes.
public enum DemoWriteFault: Sendable, CaseIterable {
  /// The device ignores what it is sent (`SimulatedQuadro.Fault.ignoreWrites`,
  /// until its `clearFaults()`): the settings read back as they were, before
  /// the save. Then: `.verifyFailed`; `failure.report == .config`,
  /// `lastStep == .verifyingWrite`, `configSavedBeforeFailure == false`,
  /// `mismatches` name the fields; `unsavedReports == [.config]`; the device
  /// equals `failure.backup`; the draft is kept whole.
  case verifyFailedBeforeSave
  /// From the read-back after the save on, the settings read differently
  /// (`DemoFaultTransport.Fault.alterConfigRead(from: 3)`, until the
  /// transport's `clearFaults()`). Then: `.verifyFailed`;
  /// `failure.report == .config`, `lastStep == .verifyingSave`,
  /// `configSavedBeforeFailure == true`, `mismatches` are Fan 1's maximum
  /// power; `unsavedReports == [.config]`. The device keeps reading that
  /// way: the model's read after the failure shows the settings that were
  /// sent with that maximum, which is neither the draft nor
  /// `failure.backup`; the draft holds the maximum and the names, which
  /// were not sent. Clear the fault (`faults(_:)?.clearFaults()`) before a
  /// retry or a restore that is to succeed.
  case verifyFailedAfterSave
  /// The names are not taken (`DemoFaultTransport.Fault.dropNamesSet`), after
  /// a settings pass that was written, saved and verified. Then:
  /// `.verifyFailed`; `failure.report == .names`,
  /// `lastStep == .verifyingWrite`, `mismatches` are the names;
  /// `unsavedReports == [.names]`; `failure.backup` is from before the whole
  /// write; the draft holds the names only. Writing again succeeds.
  case namesPassFailed
  /// The device goes away once it has taken the settings
  /// (`SimulatedQuadro.Fault.disconnectAfterNextSet`). Then:
  /// `.writeIncomplete`; `failure.disconnected == true`,
  /// `failure.report == .config`; `unsavedReports == [.config]`; the draft is
  /// kept. Follow it with `detach(_:)`, as the device list would: the state
  /// is `.offline`. From there `reconnect(_:afterPowerLoss:)` gives the two
  /// reconnected states, both `.writeIncomplete` with the failure kept: with
  /// a power loss the device equals `failure.backup`; without, it holds the
  /// new settings, unsaved, and `deviceChangedWhileAway` is `true`.
  case disconnectedMidWrite
  /// The backup before the write cannot be stored (`failBackups()`, for
  /// every unit and from then on). Then: nothing is sent;
  /// `nothingSent == .backupFailed`, `failure == nil`, the state is back to
  /// `.draftPending`, `unsavedReports` is empty.
  case backupFailed
}

/// The simulated devices of a scenario and the environments its models run
/// in. Nothing of it reaches a real device, the app's own directories or the
/// system's clock.
///
/// - **Files.** Backups, presets, labels and the record of unconfirmed saves
///   are real files below a temporary root of the rig's own, which `make`
///   fills with the fixture's four backups, three presets and the units'
///   labels. A demo backup carries a serial as a real unit's does, so none
///   of it may reach `AppDirectories.standard`.
/// - **Time.** The clock is `DemoFixtures.clock` while the units are first
///   read, a second after the newest fixture backup, so that a write before
///   anything is arranged does not meet that backup's name. Arranging a
///   scenario moves it on to `DemoFixtures.writeClock`, and never back.
///   After that it moves only with a backup that is stored (by
///   `DemoFixtures.backupDuration`), at the end of a save delay (by
///   `DemoFixtures.saveDelayDuration`) and by `setClock(_:)`. A backup is
///   named by the second it is taken in, so on a clock that never moved the
///   second pass of a write, or a second try, would find its backup's name
///   taken and send nothing.
/// - **Waiting.** The save delay takes no time, unless it is parked
///   (`parkSaveDelay(atPass:)`). Every other wait is the system's. The
///   rig's own waits (`wait`, `stage`, `arrange`, `attach`, `detach`,
///   `reconnect`) end with a change of the models, never with the time;
///   `waitLimit` only ends one that would not end at all.
/// - **The world outside.** `ui` announces, reveals and terminates nothing,
///   and its `trash` deletes. A test that has to see what was announced,
///   revealed or trashed builds its own `AppRoot` on `environment` with a
///   `UIEnvironment` that records, and calls `arrange(_:in:timeout:)`.
///
/// What a scenario's `arrange` has to build a state from:
/// - the units it lists (`DemoFixtures.workstation`, `.testBench`,
///   `.unverifiedFirmware`), read and in sync before `arrange` runs;
/// - `DemoFixtures.applyFrameEdits(to:)` for the draft of the frames;
/// - `arm(_:on:)` before a write, for the states of `DemoWriteFault`;
/// - `parkSaveDelay(atPass:)` before a write, for a write that stays at
///   "Waiting before saving";
/// - `detach(_:)` for offline, `reconnect(_:afterPowerLoss:)` after it;
/// - no units and `attach(_:unreadable:)` for a device that was never read,
///   or for one a relaunch finds with an unconfirmed save;
/// - `simulator(_:)` for readings (`setTemperature`, `setFanPresent`).
@MainActor public final class DemoRig {
  /// The wait between a set and the save in a rig's sessions. Off the 4 s a
  /// device needs by a millisecond, so that the rig's `sleep` can tell it
  /// from every wait of the status stream, which doubles from 0.5 s through
  /// 4 s to 5 s and is asked of the same closure.
  public nonisolated static let saveDelay = Duration.milliseconds(4001)
  /// The settle time and the retry pause of a rig's sessions, which its
  /// `sleep` does not wait out.
  public nonisolated static let settleTime = Duration.milliseconds(1001)
  public nonisolated static let readRetryPause = Duration.milliseconds(1002)

  public let provider: SimulatedDeviceProvider
  public let environment: AppEnvironment
  public let ui: UIEnvironment
  /// The units `make` was given: attached from the start.
  public let units: [DemoUnit]
  /// How long the rig waits for a state that does not come before it gives
  /// up by throwing. Nothing is measured against it: a wait ends the moment
  /// its condition holds, however long that took.
  ///
  /// It is real time, and the models of every rig in a process take turns
  /// on the one main actor: how long a wait takes follows from how much
  /// else is running, not from what is waited for. So whoever runs many
  /// rigs at once, as a test may, sets it far above anything a run could
  /// take, and whoever launches one scenario keeps `make`'s ten seconds.
  public let waitLimit: Duration
  /// When the simulated units' LEDs take a written lighting: at the save,
  /// or already at the set.
  private let lightsFollow: SimulatedQuadro.LightsFollow

  private struct Device {
    var simulator: SimulatedQuadro
    var transport: DemoFaultTransport
  }

  private var devices: [String: Device]
  private let clock: DemoClock
  private let gate: SaveDelayGate
  private let store: DemoBackupStore
  private let pending: DemoPendingSaves
  /// The model that `stage` or `arrange` was last given, so that `attach`
  /// and `detach` can wait for it to follow.
  private weak var model: AppModel?
  private var running: Task<Void, Never>?
  /// Held until the rig is discarded, so that no sweep takes the root of a
  /// rig that is in use for one left behind.
  private var lock: DemoRootLock?

  private init(
    provider: SimulatedDeviceProvider, environment: AppEnvironment, ui: UIEnvironment,
    units: [DemoUnit], waitLimit: Duration, lightsFollow: SimulatedQuadro.LightsFollow,
    devices: [String: Device], clock: DemoClock,
    gate: SaveDelayGate, store: DemoBackupStore, pending: DemoPendingSaves, lock: DemoRootLock
  ) {
    self.lock = lock
    self.lightsFollow = lightsFollow
    self.provider = provider
    self.environment = environment
    self.ui = ui
    self.units = units
    self.waitLimit = waitLimit
    self.devices = devices
    self.clock = clock
    self.gate = gate
    self.store = store
    self.pending = pending
  }

  /// A rig with `units` attached, each holding `DemoFixtures.content(of:)`
  /// and measuring `DemoFixtures.readings`, and with the fixture's files in
  /// a new temporary root, which the rig keeps locked (`DemoRootLock`) until
  /// it is discarded. Synchronous: faults, edits, selection and sheets
  /// are a scenario's `arrange`. `waitLimit` is the rig's `waitLimit`.
  ///
  /// Throws `DemoError` for a serial or a firmware no status report can
  /// hold, and whatever keeps the files from being written.
  ///
  /// `lightsFollow` is when the units' LEDs take a written lighting.
  public static func make(
    units: [DemoUnit], waitLimit: Duration = .seconds(10),
    lightsFollow: SimulatedQuadro.LightsFollow = .theSave
  ) throws -> DemoRig {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("ACM Demo \(UUID().uuidString)", isDirectory: true)
    let directories = AppDirectories(root: root)
    let clock = DemoClock(DemoFixtures.clock)
    let gate = SaveDelayGate()

    var environment = AppEnvironment.live(directories: directories)
    let files = environment.backups
    let store = DemoBackupStore(files, clock: clock)
    environment.backups = store
    let pending = DemoPendingSaves(environment.pendingSaves)
    environment.pendingSaves = pending
    environment.now = { clock.now }
    environment.saveDelay = saveDelay
    // The times a write is stated to take are the live ones, so a review
    // says what the app says. Each is off by a millisecond or two, like
    // the save delay, so that the rig's `sleep` can tell them from a wait
    // of the status stream and return at once.
    environment.settleTime = settleTime
    environment.readRetryPause = readRetryPause
    // No deadline on a call either. A call with one runs in a task of its
    // own, and the gate knows whose save delay it is by the task that set
    // the report.
    environment.transportDeadline = nil
    environment.sleep = { duration in
      // The simulated device needs no time after a set.
      if duration == settleTime || duration == readRetryPause { return }
      guard duration == saveDelay else { return try await Task.sleep(for: duration) }
      try await gate.pass()
      clock.advance(by: DemoFixtures.saveDelayDuration)
    }
    let ui = UIEnvironment(
      directories: directories, now: { clock.now }, timeZone: .gmt,
      locale: Locale(identifier: "en_GB"), announce: { _ in }, terminate: {}, reveal: { _ in },
      trash: { url in
        // The demo's Trash: gone, and only what lies below the rig's root.
        // The folder the entry is in is the real one on both sides, so a
        // link below the root does not lead out of it, and a link itself is
        // removed as a link.
        let entry = url.standardized
        let folder = entry.deletingLastPathComponent().resolvingSymlinksInPath()
        let base = root.resolvingSymlinksInPath().path
        guard folder.path == base || folder.path.hasPrefix(base + "/") else {
          throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.removeItem(
          at: folder.appendingPathComponent(entry.lastPathComponent))
      },
      // The same on every machine, whatever its own setting is.
      isFullKeyboardAccessEnabled: { false })

    var devices: [String: Device] = [:]
    var attached: [AttachedDevice] = []
    for unit in units {
      let device = try makeDevice(unit, gate: gate, lightsFollow: lightsFollow)
      devices[unit.serial] = device
      attached.append(AttachedDevice(id: unit.serial, transport: device.transport))
    }

    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let lock: DemoRootLock
    do {
      lock = try DemoRootLock.make(in: root)
    } catch {
      // Nothing is in the root yet, and without its lock it is no rig's.
      try? FileManager.default.removeItem(at: root)
      throw error
    }
    let labels = DeviceLabels(file: directories.labelsFile)
    for unit in units {
      if let label = unit.label { try labels.setLabel(label, for: unit.serial) }
    }
    // Not through the rig's store: these were not taken on its clock.
    for backup in try DemoFixtures.backups() { try files.save(backup) }
    let presets = FanPresetLibrary(directory: directories.presets, now: { clock.now })
    for preset in DemoFixtures.presets() {
      try presets.save(name: preset.name, channel: preset.channel)
    }

    return DemoRig(
      provider: SimulatedDeviceProvider(attached), environment: environment, ui: ui,
      units: units, waitLimit: waitLimit, lightsFollow: lightsFollow, devices: devices,
      clock: clock, gate: gate, store: store, pending: pending, lock: lock)
  }

  /// The models of a scenario, without a window: an `AppModel` on this rig
  /// that follows its devices until `discard()`, and the scenario arranged
  /// in it as `arrange(_:in:timeout:)` does.
  public func stage(
    _ scenario: DemoScenario, timeout: Duration? = nil
  ) async throws -> AppRoot {
    let model = AppModel(provider: provider, environment: environment)
    let root = AppRoot(model: model, environment: ui(for: scenario))
    running?.cancel()
    running = Task { await model.run() }
    try await arrange(scenario, in: root, timeout: timeout)
    return root
  }

  /// The rig's environment for the views of `scenario`. A capture of a
  /// frame (a picture, a dump, a comparison, or the models staged without
  /// a window) is drawn as the design has it, and says that its devices
  /// are simulated only for a scenario that asks for it. A window opened
  /// for a person to use always says so.
  public func ui(for scenario: DemoScenario, capturing: Bool = true) -> UIEnvironment {
    var ui = ui
    ui.isSimulated = scenario.marksDemo || !capturing
    return ui
  }

  /// Brings `root`, whose model runs on this rig, to the scenario's state:
  /// waits until every unit of the rig has been read, lists the stored
  /// backups, shows the first device's first page as the window does, moves
  /// the clock on to `DemoFixtures.writeClock` unless it is past it already,
  /// runs the scenario's `arrange` and waits until its `expected`
  /// `isReached(in:)`.
  ///
  /// `timeout` bounds that last wait, which ends by throwing
  /// `DemoRigError.expectedNotReached`; without one it is the rig's
  /// `waitLimit`. A unit that is not read within `waitLimit` ends the call
  /// with `DemoRigError.timedOut`.
  public func arrange(
    _ scenario: DemoScenario, in root: AppRoot, timeout: Duration? = nil
  ) async throws {
    let model = root.model
    self.model = model
    for unit in units {
      try await wait { Self.isRead(unit.serial, in: model) }
    }
    await model.backups.refresh()
    root.window.reconcile(with: model.devices.map(\.id))
    clock.advance(to: DemoFixtures.writeClock)

    try await scenario.arrange(root, self)
    do {
      try await wait(timeout: timeout) { scenario.expected.isReached(in: root) }
    } catch DemoRigError.timedOut {
      throw DemoRigError.expectedNotReached(scenario: scenario.id)
    }
  }

  /// Suspends until `condition` holds, checking again whenever observable
  /// state it read changes: a condition has to read such state, since
  /// nothing else brings it up again. Throws `DemoRigError.timedOut` after
  /// `timeout`, or after the rig's `waitLimit` without one, which only
  /// bounds a wait that would otherwise never end.
  public func wait(
    timeout: Duration? = nil, until condition: @escaping @MainActor @Sendable () -> Bool
  ) async throws {
    let signal = WaitSignal()
    // Not a polling sleep: it only ends a wait that nothing else ends.
    let deadline = Task { @MainActor [timeout = timeout ?? waitLimit] in
      try await Task.sleep(for: timeout)
      signal.giveUp()
    }
    defer { deadline.cancel() }
    try await withTaskCancellationHandler {
      while true {
        // Tracked anew on every pass: one registration announces one change.
        let isMet = withObservationTracking {
          condition()
        } onChange: {
          // Announced before the change; the re-check runs on the main
          // actor once the change is in place.
          Task { @MainActor in signal.wake() }
        }
        if isMet { return }
        try Task.checkCancellation()
        if signal.hasGivenUp { throw DemoRigError.timedOut }
        await signal.wait()
      }
    } onCancel: {
      Task { @MainActor in signal.giveUp() }
    }
  }

  /// Ends the rig: its model stops following the devices and the temporary
  /// root is removed. So that nothing brings the root back, the rig's backup
  /// store and its record of unconfirmed saves refuse to write from here
  /// on, and a parked write ends as a cancelled one does, by throwing,
  /// instead of going on to its save; so does any save delay after it.
  ///
  /// Labels and presets are the model's own stores on the rig's
  /// directories: they write only when a test or a scenario tells them to.
  public func discard() {
    running?.cancel()
    running = nil
    store.close()
    pending.close()
    gate.close()
    try? FileManager.default.removeItem(at: environment.directories.root)
    // After the root has gone: nothing is left that a sweep could take.
    lock = nil
  }

  // MARK: - Private

  private static func isRead(_ serial: String, in model: AppModel) -> Bool {
    guard let device = model.device(serial: serial), device.isAttached else { return false }
    return device.state != .connecting
  }

  /// A simulator holding the unit's fixture behind a fault transport that
  /// gives it the fixture's readings. Everything `SimulatedQuadro.init`
  /// would trap on is checked first and thrown instead.
  private static func makeDevice(
    _ unit: DemoUnit, gate: SaveDelayGate, lightsFollow: SimulatedQuadro.LightsFollow
  ) throws -> Device {
    let halves = unit.serial.split(separator: "-", omittingEmptySubsequences: false)
    guard halves.count == 2,
      halves.allSatisfy({ half in
        half.count == 5
          && half.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
          && UInt16(half) != nil
      })
    else { throw DemoError.invalidSerial(unit.serial) }
    guard UInt16(exactly: unit.firmware) != nil else {
      throw DemoError.invalidFirmware(unit.firmware)
    }
    let content = try DemoFixtures.content(of: unit)
    let simulator = SimulatedQuadro(
      config: content.config.bytes, names: content.names.bytes, serial: unit.serial,
      firmware: unit.firmware, lightsFollow: lightsFollow)
    return Device(
      simulator: simulator,
      transport: DemoFaultTransport(
        simulator, readings: DemoFixtures.readings,
        // Called in the task that sets a report: the task whose save delay
        // comes next, which is how the gate knows whose pass it is.
        beforeSet: { gate.noteSet(byUnit: unit.serial) }))
  }

  private func device(_ serial: String) throws -> Device {
    guard let device = devices[serial] else { throw DemoRigError.unknownUnit(serial) }
    return device
  }
}

// MARK: - What a scenario arranges with

extension DemoRig {
  /// The simulator of a unit, for its readings and its own faults.
  ///
  /// Set readings once the unit has been read, as a scenario's `arrange`
  /// does. The fixture's readings are given to the simulator in the
  /// background from `make` on and are in place before the transport's
  /// first answer; a reading set earlier than that can be overwritten by
  /// them.
  public func simulator(_ serial: String) -> SimulatedQuadro? {
    devices[serial]?.simulator
  }

  /// The transport of a unit, which the models talk to.
  public func faults(_ serial: String) -> DemoFaultTransport? {
    devices[serial]?.transport
  }

  /// Makes the next write of the draft on the unit end as `fault` says.
  public func arm(_ fault: DemoWriteFault, on serial: String) async throws {
    let device = try device(serial)
    switch fault {
    case .verifyFailedBeforeSave: await device.simulator.inject(.ignoreWrites)
    case .verifyFailedAfterSave: await device.transport.inject(.alterConfigRead(from: 3))
    case .namesPassFailed: await device.transport.inject(.dropNamesSet)
    case .disconnectedMidWrite: await device.simulator.inject(.disconnectAfterNextSet)
    case .backupFailed: failBackups()
    }
  }

  /// From now on, the `pass`-th save delay of a unit, counted from 1 and
  /// from this call, does not end: the write stays at `.waiting` of that
  /// pass, with its report set and not saved, until `releaseSaveDelay()` or
  /// until its task is cancelled. A draft with settings and names is two
  /// passes, settings first; so is a restore.
  ///
  /// Passes are counted for each unit on its own, so two units that write
  /// at once both park at their `pass`-th. Calling this again starts the
  /// counts anew and leaves every write that is already parked where it is.
  ///
  /// Only the save delay is held. Status reports keep arriving, so the
  /// readings stay live and a scenario can still move them.
  public func parkSaveDelay(atPass pass: Int) {
    gate.park(atPass: pass)
  }

  /// Lets every parked write go on, and parks none after them.
  public func releaseSaveDelay() {
    gate.release()
  }

  /// The store's `save` throws from now on: a write stops at "Backing up",
  /// having sent nothing.
  public func failBackups() {
    store.failSaves()
  }

  /// Sets the rig's clock, which both environments read.
  public func setClock(_ date: Date) {
    clock.set(date)
  }

  /// Connects a unit: one the rig does not have yet, or again one that was
  /// detached. With `unreadable`, its config fails validation at the next
  /// read, once; a unit that is new to the model then shows as never read.
  /// Its label is stored as `make` stores it, unless the serial has one
  /// already: a label a scenario changed is kept.
  ///
  /// A unit whose serial has reports on record in
  /// `environment.pendingSaves` when the model first sees it starts as a
  /// relaunch finds it: `.writeIncomplete` with no `failure`.
  ///
  /// Once the rig has a model, returns when the model has read the unit, or
  /// found that it cannot.
  public func attach(_ unit: DemoUnit, unreadable: Bool = false) async throws {
    let device =
      try devices[unit.serial]
      ?? Self.makeDevice(unit, gate: gate, lightsFollow: lightsFollow)
    devices[unit.serial] = device
    let labels = model?.labels ?? DeviceLabels(file: environment.directories.labelsFile)
    if let label = unit.label, labels.label(for: unit.serial) == nil {
      try labels.setLabel(label, for: unit.serial)
    }
    if unreadable { await device.simulator.inject(.corruptNextConfigRead) }
    await provider.attach(AttachedDevice(id: unit.serial, transport: device.transport))
    if let model {
      try await wait { Self.isRead(unit.serial, in: model) }
    }
  }

  /// Takes a unit off the device list, as when it is disconnected. Once the
  /// rig has a model, returns when the model shows the unit as not attached.
  public func detach(_ serial: String) async throws {
    await provider.detach(serial: serial)
    if let model {
      try await wait { model.device(serial: serial)?.isAttached != true }
    }
  }

  /// Connects a unit again after `detach(_:)`, or after a write that
  /// disconnected it and the `detach(_:)` that followed. With
  /// `afterPowerLoss` the unit has lost what was set and not saved.
  public func reconnect(_ serial: String, afterPowerLoss: Bool) async throws {
    let device = try device(serial)
    await device.simulator.reconnect()
    if afterPowerLoss { await device.simulator.powerCycle() }
    await provider.attach(AttachedDevice(id: serial, transport: device.transport))
    if let model {
      try await wait { Self.isRead(serial, in: model) }
    }
  }
}

// MARK: - Parts

/// The rig's time. It stands still unless it is set or moved on.
private final class DemoClock: Sendable {
  private let date: Mutex<Date>

  init(_ start: Date) {
    date = Mutex(start)
  }

  var now: Date { date.withLock { $0 } }

  func set(_ date: Date) {
    self.date.withLock { $0 = date }
  }

  /// Moves on to `date`; a clock that is past it stays where it is.
  func advance(to date: Date) {
    self.date.withLock { $0 = max($0, date) }
  }

  func advance(by interval: TimeInterval) {
    date.withLock { $0 += interval }
  }
}

/// What every save delay of a rig goes through: it returns at once, except
/// for the pass of each unit that a scenario parks.
///
/// A save delay is asked for by a closure that all units share, which is
/// not told whose it is. The unit's transport is: it reports each set of a
/// report from the task that makes it, and a session's save delay follows
/// its set in the same task.
private final class SaveDelayGate: Sendable {
  private typealias Continuation = CheckedContinuation<Void, any Error>

  private struct State {
    /// The unit whose report each task set last.
    var unitOfTask: [Int: String] = [:]
    /// The save delays of each unit that began since the last `park`.
    var passes: [String: Int] = [:]
    var parkedPass: Int?
    var waiters: [Int: Continuation] = [:]
    var lastWaiter = 0
    var isClosed = false

    mutating func takeWaiters() -> [Continuation] {
      defer { waiters = [:] }
      return Array(waiters.values)
    }
  }

  private let state = Mutex(State())

  /// What tells the tasks of two writes apart, for as long as both run.
  private static var currentTask: Int? {
    withUnsafeCurrentTask { $0?.hashValue }
  }

  /// The task calling this has set a report of the unit `serial`.
  func noteSet(byUnit serial: String) {
    guard let task = Self.currentTask else { return }
    state.withLock { $0.unitOfTask[task] = serial }
  }

  func park(atPass pass: Int) {
    state.withLock { state in
      state.passes = [:]
      state.parkedPass = pass
    }
  }

  /// Lets every parked pass go on, and parks none after them.
  func release() {
    let waiters: [Continuation] = state.withLock { state in
      state.parkedPass = nil
      return state.takeWaiters()
    }
    for waiter in waiters { waiter.resume() }
  }

  /// Ends every parked pass, and every pass from now on, by throwing.
  func close() {
    let waiters: [Continuation] = state.withLock { state in
      state.isClosed = true
      state.parkedPass = nil
      return state.takeWaiters()
    }
    for waiter in waiters { waiter.resume(throwing: CancellationError()) }
  }

  /// One save delay. Like `Task.sleep`, it throws `CancellationError` when
  /// its task is cancelled.
  func pass() async throws {
    try Task.checkCancellation()
    let task = Self.currentTask
    /// Its number among the waiters, if this pass is one to park; `nil` if
    /// it goes through.
    let parked: Result<Int?, CancellationError> = state.withLock { state in
      guard !state.isClosed else { return .failure(CancellationError()) }
      let unit = task.flatMap { state.unitOfTask.removeValue(forKey: $0) } ?? ""
      let count = state.passes[unit, default: 0] + 1
      state.passes[unit] = count
      guard count == state.parkedPass else { return .success(nil) }
      state.lastWaiter += 1
      return .success(state.lastWaiter)
    }
    guard let waiter = try parked.get() else { return }

    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: Continuation) in
        // Decided under one lock, so neither a release, a close nor a
        // cancellation can slip in between the check and the suspension.
        let outcome: Result<Void, CancellationError>? = state.withLock { state in
          if Task.isCancelled || state.isClosed { return .failure(CancellationError()) }
          if state.parkedPass == nil { return .success(()) }
          state.waiters[waiter] = continuation
          return nil
        }
        switch outcome {
        case .success: continuation.resume()
        case .failure(let error): continuation.resume(throwing: error)
        case nil: break
        }
      }
    } onCancel: {
      let own = state.withLock { $0.waiters.removeValue(forKey: waiter) }
      own?.resume(throwing: CancellationError())
    }
  }
}

/// The claim of a process on a rig's root: an exclusive lock (`flock`) on a
/// file in the root, held for as long as this object lives. The system
/// releases it when the process ends, however it ends, so a root whose lock
/// can be taken belongs to nobody.
///
/// The lock is on the open file and not on the process: a second claim on
/// the same root is refused within one process as well as from another.
final class DemoRootLock: Sendable {
  /// The file in a rig's root that the lock is on.
  static let fileName = "rig.lock"

  /// What an attempt to take a root's lock found.
  enum Claim {
    /// Nobody held it; it is held now, until the object is let go.
    case taken(DemoRootLock)
    /// Somebody holds it, or it could not be asked: the root is in use.
    case held
    /// The root has no lock file: a build before the lock made it.
    case absent
  }

  private let descriptor: Int32

  private init(descriptor: Int32) {
    self.descriptor = descriptor
  }

  deinit {
    close(descriptor)
  }

  /// Makes the lock file of a new root and holds its lock, asked for in one
  /// call. Should a sweep take the lock in the moment between the file
  /// being made and being locked, this throws, and no rig is made on the
  /// root.
  static func make(in root: URL) throws -> DemoRootLock {
    let descriptor = open(
      root.appendingPathComponent(fileName, isDirectory: false).path,
      O_WRONLY | O_CREAT | O_EXCL | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return DemoRootLock(descriptor: descriptor)
  }

  /// Takes the lock of the root at `root` if nobody holds it, without
  /// waiting.
  static func claim(_ root: URL) -> Claim {
    let descriptor = open(
      root.appendingPathComponent(fileName, isDirectory: false).path,
      O_RDONLY | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    if descriptor >= 0 { return .taken(DemoRootLock(descriptor: descriptor)) }
    return errno == ENOENT ? .absent : .held
  }
}

/// The rig's backup store: the files below its root, until it is told to
/// fail or the rig is discarded. Every backup it stores moves the rig's
/// clock on.
private final class DemoBackupStore: BackupStore {
  private struct State {
    var failsSaves = false
    var isClosed = false
  }

  private let store: any BackupStore
  private let clock: DemoClock
  private let state = Mutex(State())

  init(_ store: any BackupStore, clock: DemoClock) {
    self.store = store
    self.clock = clock
  }

  func failSaves() {
    state.withLock { $0.failsSaves = true }
  }

  /// Nothing is written or removed from now on.
  func close() {
    state.withLock { $0.isClosed = true }
  }

  func save(_ backup: Backup) throws {
    let state = state.withLock { $0 }
    if state.isClosed { throw CocoaError(.fileWriteNoPermission) }
    // The system's own error for a full disk, so the app shows its reason.
    if state.failsSaves { throw CocoaError(.fileWriteOutOfSpace) }
    try store.save(backup)
    clock.advance(by: DemoFixtures.backupDuration)
  }

  func list(serial: String) throws -> [Backup] { try store.list(serial: serial) }
  func listAll() throws -> [Backup] { try store.listAll() }

  func delete(_ backup: Backup) throws {
    if state.withLock({ $0.isClosed }) { throw CocoaError(.fileWriteNoPermission) }
    try store.delete(backup)
  }
}

/// The rig's record of unconfirmed saves: the file below its root, until the
/// rig is discarded.
private final class DemoPendingSaves: PendingSaves {
  private let saves: any PendingSaves
  private let isClosed = Mutex(false)

  init(_ saves: any PendingSaves) {
    self.saves = saves
  }

  /// Nothing is written from now on.
  func close() {
    isClosed.withLock { $0 = true }
  }

  func reports(for serial: String) -> Set<WriteStage> { saves.reports(for: serial) }
  var isDamaged: Bool { saves.isDamaged }

  func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, for serial: String
  ) throws(StoreError) {
    if isClosed.withLock({ $0 }) { throw .io("the demo rig was discarded") }
    try saves.record(reports, before: backup, for: serial)
  }

  func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, changesLighting: Bool,
    for serial: String
  ) throws(StoreError) {
    if isClosed.withLock({ $0 }) { throw .io("the demo rig was discarded") }
    try saves.record(reports, before: backup, changesLighting: changesLighting, for: serial)
  }

  func backupBeforeUnsaved(for serial: String) -> BackupReference? {
    saves.backupBeforeUnsaved(for: serial)
  }

  func unsavedChangedLighting(for serial: String) -> Bool {
    saves.unsavedChangedLighting(for: serial)
  }

  func unfinishedRestore(for serial: String) -> RestoreRecord? {
    saves.unfinishedRestore(for: serial)
  }

  func recordRestore(_ restore: RestoreRecord?, for serial: String) throws(StoreError) {
    if isClosed.withLock({ $0 }) { throw .io("the demo rig was discarded") }
    try saves.recordRestore(restore, for: serial)
  }
}

/// What wakes `DemoRig.wait`: a change to what its condition read, or the
/// end of the wait.
@MainActor private final class WaitSignal {
  private var waiting: CheckedContinuation<Void, Never>?
  /// A wake arrived while nothing was suspended; the next `wait` returns at once.
  private var isWoken = false
  /// The timeout passed or the waiting task was cancelled.
  private(set) var hasGivenUp = false

  func wait() async {
    if isWoken {
      isWoken = false
      return
    }
    await withCheckedContinuation { waiting = $0 }
  }

  func wake() {
    guard let waiting else {
      isWoken = true
      return
    }
    self.waiting = nil
    waiting.resume()
  }

  func giveUp() {
    hasGivenUp = true
    wake()
  }
}

// MARK: - Reaching a scenario's state

extension DemoScenario.Expected.Restore {
  /// Whether `window` shows this question and nothing else: for a backup
  /// of another unit the alert that asks first, with no sheet; otherwise
  /// the review of the restore, with no alert.
  @MainActor func isAsked(in window: WindowState) -> Bool {
    let asked: RestoreConfirmation
    switch (window.sheet, window.alert) {
    case (nil, .crossUnit(let question)) where isCrossUnit: asked = question
    case (.review(_, .restore(let question)), nil) where !isCrossUnit: asked = question
    default: return false
    }
    return asked.backup.id == backup && asked.isCrossUnit == isCrossUnit
      && asked.discardsDraft == discardsDraft
  }
}

extension DemoScenario.Expected {
  /// Whether `root` is where the scenario expects it: the sheet, the alert
  /// and the popover equal the expected ones, `nil` being none showing,
  /// or, for a restore that is asked for, the question is the one described,
  /// and, when a state is expected, the device whose page shows has it.
  /// With no page showing that is the first device.
  @MainActor public func isReached(in root: AppRoot) -> Bool {
    let window = root.window
    guard window.popover == popover else { return false }
    if let restoring {
      guard restoring.isAsked(in: window) else { return false }
    } else {
      guard window.sheet == sheet, window.alert == alert else { return false }
    }
    guard let state else { return true }
    let shown = window.route.flatMap { root.model.device(serial: $0.serial) }
    return (shown ?? root.model.devices.first)?.state == state
  }
}
