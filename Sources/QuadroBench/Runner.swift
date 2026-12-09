import Foundation
import QuadroIOKit
import QuadroKit

/// What a command runs against. `main` fills it from IOKit, the terminal
/// and the system clock; a test fills it from the simulator.
public struct BenchContext: Sendable {
  /// As printed on the device; recorded in every `result.json`.
  public var serial: String
  public var transport: any QuadroTransport
  /// What IOKit knows about the device, which only `descriptor` needs.
  public var device: IOKitDeviceInfo?
  /// Where run folders are made.
  public var root: URL
  /// Where a ladder step's session keeps the state it is about to replace.
  public var backups: any BackupStore
  public var now: @Sendable () -> Date
  public var sleep: @Sendable (Duration) async throws -> Void
  /// Asks the operator a question that was printed and takes a yes or a no:
  /// whether the bench assumption holds, and what a step has to be told
  /// about the bench.
  public var confirm: @Sendable () -> Bool
  /// The operator's answer to a question a step has put about the bench:
  /// yes, no, or `nil` when no answer came, as when standard input is
  /// closed. Through `confirm` unless another is set.
  public var answer: @Sendable () -> Bool?
  /// Standard output.
  public var echo: @Sendable (String) -> Void
  /// Returns once the operator has cycled the device's power, with the
  /// transport of the device that came back.
  public var awaitPowerCycle: @Sendable () async throws -> any QuadroTransport
  /// The `IOReturn` of the last transfer `transport` made, for the record
  /// of each exchange; `nil` for a transport that keeps none.
  public var lastIOReturn: (@Sendable () async -> Int32?)?

  public init(
    serial: String, transport: any QuadroTransport, device: IOKitDeviceInfo?, root: URL,
    backups: any BackupStore,
    now: @escaping @Sendable () -> Date,
    sleep: @escaping @Sendable (Duration) async throws -> Void,
    confirm: @escaping @Sendable () -> Bool,
    echo: @escaping @Sendable (String) -> Void,
    awaitPowerCycle: @escaping @Sendable () async throws -> any QuadroTransport,
    lastIOReturn: (@Sendable () async -> Int32?)? = nil
  ) {
    self.serial = serial
    self.transport = transport
    self.device = device
    self.root = root
    self.backups = backups
    self.now = now
    self.sleep = sleep
    self.confirm = confirm
    self.answer = { confirm() }
    self.echo = echo
    self.awaitPowerCycle = awaitPowerCycle
    self.lastIOReturn = lastIOReturn
  }
}

extension Bench {
  /// What must be true of the bench before anything is written to the
  /// device: the operator's description of it, rechecked before every
  /// write.
  public static let benchAssumption =
    "Bench assumption: one fan on channel 1, channels 2 to 4 empty, "
    + "a temperature sensor on input 1."

  /// The signals that cancel the running command instead of killing the
  /// process: Ctrl-C, `kill`, and the terminal window being closed. A react
  /// that is cancelled still puts the device back; one that is killed leaves
  /// the fan on the stored test preset.
  public static let cancellingSignals: [Int32] = [SIGINT, SIGTERM, SIGHUP]

  /// Prints the bench assumption and returns whether the write may go
  /// ahead: always with `assumeYes`, otherwise when `confirm` says so.
  public static func confirmBenchAssumption(
    assumeYes: Bool, echo: (String) -> Void, confirm: () -> Bool
  ) -> Bool {
    echo(benchAssumption)
    if assumeYes { return true }
    echo("Is that how the bench is set up now? Type y to go on:")
    return confirm()
  }

  /// The name the tool holds the device lock under.
  public static let program = "quadro-bench"

  /// Runs `open`, which finds a device and runs `command` on it, while
  /// holding the device lock in `directory`: alone for a command that
  /// writes, together with other readers for every other command, since
  /// each of them opens a device. Another program that holds the lock the
  /// other way, or a lock file that cannot be used, is the verdict, and
  /// `open` is not called: nothing was looked for and nothing opened.
  public static func underDeviceLock(
    for command: Command, in directory: URL, now: Date, timeZone: TimeZone,
    _ open: @Sendable () async -> Verdict
  ) async -> Verdict {
    let lock: DeviceLock
    do {
      lock = try DeviceLock.take(
        command.writes ? .exclusive : .shared, in: directory, program: program, now: now)
    } catch {
      return .inconclusive(error.sentence(for: program, in: directory, timeZone: timeZone))
    }
    let verdict = await open()
    // Held until the command has ended.
    withExtendedLifetime(lock) {}
    return verdict
  }

  /// Runs one command from the confirmation to `result.json`. Never throws:
  /// whatever goes wrong is the verdict.
  public static func execute(
    _ command: Command, options: Options, context: BenchContext
  ) async -> Verdict {
    var overridden: String?
    if case .ladder(let step) = command,
      let refusal = refusal(for: step, root: context.root, serial: context.serial)
    {
      guard options.force else {
        context.echo(refusal)
        return .inconclusive(refusal)
      }
      overridden = refusal
    }
    if command.writes {
      let confirmed = confirmBenchAssumption(
        assumeYes: options.assumeYes, echo: context.echo, confirm: context.confirm)
      guard confirmed else {
        return .inconclusive("the bench assumption was not confirmed; nothing was sent")
      }
    }
    if case .descriptor = command, context.device == nil {
      return .inconclusive("descriptor needs a device found through IOKit")
    }
    // The parser refuses this too; here for every other way to a run.
    guard options.minGap >= PacedTransport.defaultGap || options.allowShortGap else {
      return .inconclusive(
        "a gap of \(milliseconds(options.minGap)) ms is under "
          + "\(milliseconds(PacedTransport.defaultGap)) ms and --allow-short-gap was not given; "
          + "nothing was sent")
    }

    let run: RunFolder
    do {
      run = try RunFolder(
        root: context.root, command: command.name, serial: context.serial, now: context.now,
        echo: context.echo)
    } catch {
      // Nothing has run yet.
      return .fail("the run folder could not be made: \(error)")
    }
    if let overridden {
      run.log("gate overridden with --force; it said: \(overridden)")
    }
    run.log(
      "least gap after a set or save, and before the first exchange: "
        + "\(milliseconds(options.minGap)) ms"
        + (options.minGap < PacedTransport.defaultGap
          ? " (lowered with --min-gap and --allow-short-gap)" : ""))
    return await run.conclude {
      try await perform(command, options: options, context: context, run: run)
    }
  }

  private static func perform(
    _ command: Command, options: Options, context: BenchContext, run: RunFolder
  ) async throws -> Verdict {
    // Nothing below reaches the device except through `device`: the one
    // place a command's sets are kept apart, on top of the one place every
    // exchange is recorded. The recorder is the inner of the two, so the
    // times it notes are those of the transfers themselves.
    let recorder = RecordingTransport(
      context.transport, run: run, lastIOReturn: context.lastIOReturn)
    let device = PacedTransport(
      recorder, gap: options.minGap, now: context.now, sleep: context.sleep)
    switch command {
    case .descriptor:
      guard let device = context.device else {
        return .inconclusive("descriptor needs a device found through IOKit")
      }
      return try await descriptor(device, run: run)

    case .read(let expectConfig, let expectNames):
      // Read before the device is asked anything: a mistyped path should
      // not cost a round of traffic.
      let config = try expectConfig.map(contents)
      let names = try expectNames.map(contents)
      return try await read(device, run: run, expectConfig: config, expectNames: names)

    case .log(let duration, let csv):
      return try await log(
        device, run: run, duration: duration,
        csv: csv.map { URL(fileURLWithPath: $0) }, sleep: context.sleep)

    case .raw(let request):
      let operation: RawOp =
        switch request {
        case .getFeature(let id, let length):
          .getFeature(id: id, length: length)
        case .setFeature(let file, let fixCRC, let saveAfter, let sendInvalid):
          .setFeature(
            bytes: try contents(file), fixCRC: fixCRC, saveAfter: saveAfter,
            sendInvalid: sendInvalid)
        case .setOutput(let bytes):
          .setOutput(bytes: bytes)
        case .save:
          .setOutput(bytes: Report.save)
        }
      return try await raw(
        device, run: run, operation, withoutBackup: options.withoutBackup, sleep: context.sleep)

    case .ladder(let step):
      // The session writes through the recorder, so its sets and saves are
      // marked in the step's status CSV.
      // The session's own pauses before a read-back are the run's gap, so
      // that --min-gap lowers them with the transport's and the log's value
      // is the one in force.
      let session = QuadroSession(
        transport: device, backups: context.backups, saveDelay: options.saveDelay,
        settleTime: options.minGap, readRetryPause: options.minGap,
        verifyBeforeSave: options.verifyBeforeSave, sleep: context.sleep, now: context.now)
      let ladder = Ladder(
        session: session, transport: recorder, device: device, run: run, sleep: context.sleep,
        awaitPowerCycle: context.awaitPowerCycle)
      switch step {
      case .identical: return try await ladder.identical()
      case .settle(let pauses, let rounds):
        return try await ladder.settle(
          pauses: pauses.map { .milliseconds($0) }, rounds: rounds, gap: options.minGap)
      case .chart(let rpm):
        return try await ladder.chart(
          rpm: rpm,
          storedByPassingChart: configStoredByLatestChart(
            named: step.name, under: context.root, serial: context.serial))
      case .persist(let expectedRPM):
        return try await ladder.persist(
          expectedRPM: expectedRPM,
          afterChart: latestChartRecord(under: context.root, serial: context.serial))
      case .react: return try await ladder.react()
      case .restore(let folder, let otherDevice):
        return try await ladder.restore(
          from: URL(fileURLWithPath: folder, isDirectory: true),
          allowingOtherDevice: otherDevice)
      case .strip(let brightness): return try await ladder.strip(brightness: brightness)
      case .stripUnsaved(let brightness):
        return try await ladder.stripUnsaved(brightness: brightness) { question in
          context.echo(question)
          return context.answer()
        }
      }
    }
  }

  // MARK: - The order of the ladder

  /// The command whose latest result must be a pass before `step` may run.
  /// A restore is never held back.
  private static func prerequisite(of step: LadderStep) -> String? {
    switch step {
    case .identical: Command.read(expectConfig: nil, expectNames: nil).name
    case .chart, .strip, .stripUnsaved: LadderStep.identical.name
    case .persist: LadderStep.chart(rpm: LadderStep.chartSpeed).name
    case .react: LadderStep.persist(expectedRPM: LadderStep.chartSpeed).name
    // Settle reads the device itself before it sends anything.
    case .restore, .settle: nil
    }
  }

  /// Why `step` may not run yet for the device `serial`, going by the run
  /// folders under `root`; `nil` when it may.
  internal static func refusal(for step: LadderStep, root: URL, serial: String) -> String? {
    let newestFirst = finishedRuns(under: root, serial: serial)

    let unrestored = unrestoredReactions(in: newestFirst)
    if case .react = step, let first = unrestored.first {
      // Later ones started from what the first left behind: its `original`
      // folder is the state to go back to.
      let original = root.appendingPathComponent(first.folder)
        .appendingPathComponent(Ladder.originalFolder)
      let restore = "quadro-bench ladder restore --from \(shellQuoted(original.path)) first"
      let since = "did not restore the device and no ladder restore has passed since"
      guard unrestored.count > 1 else {
        return "refused: \(first.result.command) for \(serial) (\(first.folder)) \(since); "
          + "run \(restore), or pass --force"
      }
      let folders = unrestored.map(\.folder).joined(separator: ", ")
      return "refused: \(unrestored.count) runs of \(first.result.command) for \(serial) "
        + "(\(folders)) \(since); run \(restore), which goes back to before the first of them "
        + "and undoes what was changed on the device between them, or pass --force"
    }

    if savesWhatTheDeviceHolds(step), let failed = unsetBack(in: newestFirst).last {
      let original = root.appendingPathComponent(failed.folder)
        .appendingPathComponent(Ladder.originalFolder)
      let attempted = failed.result.reason?.hasPrefix(Ladder.putBackFailedMarker) == true
      return "refused: \(failed.result.command) for \(serial) (\(failed.folder)) "
        + (attempted ? "could not set back" : "ended without setting back")
        + " what the device held, and no ladder restore has passed since: the device may "
        + "hold a config that is not saved, which this step would store. Run "
        + "quadro-bench ladder restore --from \(shellQuoted(original.path)) first, "
        + "or pass --force"
    }

    guard let previous = prerequisite(of: step) else { return nil }
    let latest = newestFirst.first { $0.result.command == previous }
    guard let latest else {
      return "refused: no result of \(previous) for \(serial) under \(root.path); "
        + "run that step first or pass --force"
    }
    guard latest.result.verdict == Verdict.pass.name else {
      return "refused: the latest \(previous) for \(serial) ended \(latest.result.verdict) "
        + "(\(latest.folder)); run that step again or pass --force"
    }
    return nil
  }

  private typealias FinishedRun = (folder: String, result: RunResult)

  /// The finished runs of the device `serial` under `root`, newest first.
  private static func finishedRuns(under root: URL, serial: String) -> [FinishedRun] {
    // Folder names start with the time of the run, so the last one in
    // order that holds a result of a step is its latest.
    let folders = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    return folders.sorted().reversed()
      .compactMap { folder -> FinishedRun? in
        let file = root.appendingPathComponent(folder).appendingPathComponent(RunFolder.resultFile)
        // Anything that is not a finished run is passed over: the backup
        // store, a run that was killed, a stray file.
        guard let data = try? Data(contentsOf: file),
          let result = try? JSONDecoder().decode(RunResult.self, from: data)
        else { return nil }
        return (folder, result)
      }
      .filter { $0.result.serial == serial }
  }

  /// The config the latest finished chart of the device `serial` left
  /// stored; `nil` when there is none, when it did not pass, or when its
  /// run folder does not hold the config.
  private static func configStoredByLatestChart(
    named chart: String, under root: URL, serial: String
  ) -> [UInt8]? {
    // The run in progress has no result yet, so this is an earlier one.
    let latest = finishedRuns(under: root, serial: serial).first { $0.result.command == chart }
    guard let latest, latest.result.verdict == Verdict.pass.name else { return nil }
    let file = root.appendingPathComponent(latest.folder)
      .appendingPathComponent(Ladder.configAfterFile)
    // A file that cannot be read is no evidence of what was stored.
    return (try? Data(contentsOf: file)).map { [UInt8]($0) }
  }

  /// What the latest finished chart of the device `serial` left on record;
  /// `nil` when there is none, when it did not pass, or when its run folder
  /// lacks the config or a status row with the power-cycle counter.
  internal static func latestChartRecord(under root: URL, serial: String) -> ChartRecord? {
    let chart = LadderStep.chart(rpm: LadderStep.chartSpeed).name
    let latest = finishedRuns(under: root, serial: serial).first { $0.result.command == chart }
    guard let latest, latest.result.verdict == Verdict.pass.name else { return nil }
    let folder = root.appendingPathComponent(latest.folder)
    // Files that cannot be read are no evidence of what the run left.
    guard
      let config = try? Data(contentsOf: folder.appendingPathComponent(Ladder.configAfterFile)),
      let csv = try? String(
        contentsOf: folder.appendingPathComponent(RecordingTransport.csvFile), encoding: .utf8),
      let powerCycles = StatusCSV.lastPowerCycles(in: csv)
    else { return nil }
    return ChartRecord(config: [UInt8](config), powerCycles: powerCycles, folder: latest.folder)
  }

  /// A react that could not put the device back, with no restore passed
  /// since: the fan may still be on the test preset. Only a passing restore
  /// clears it. A later react does not, however it ended: forced past the
  /// gate it may have sent nothing at all.
  ///
  /// All of them, oldest first: the later ones started from what the
  /// first left behind, so its `original` folder is the state to go back
  /// to.
  private static func unrestoredReactions(in newestFirst: [FinishedRun]) -> [FinishedRun] {
    let react = LadderStep.react.name
    let restore = LadderStep.restore(from: "").name
    var unrestored: [FinishedRun] = []
    for run in newestFirst.reversed() {
      let passed = run.result.verdict == Verdict.pass.name
      if run.result.command == restore, passed {
        unrestored = []
      } else if run.result.command == react, !passed,
        run.result.reason?.hasPrefix(Ladder.restoreFailedMarker) == true
      {
        unrestored.append(run)
      }
    }
    return unrestored
  }

  /// Whether `step` sends a save, or takes what the device holds as the
  /// state to go back to: either would make a config that was set and not
  /// saved the stored one.
  private static func savesWhatTheDeviceHolds(_ step: LadderStep) -> Bool {
    switch step {
    case .identical, .chart, .react, .strip, .stripUnsaved: true
    // Persist only reads, settle saves nothing, and a restore is the way back.
    case .persist, .settle, .restore: false
    }
  }

  /// The strip-unsaved runs that did not set back what the device held,
  /// because the set back failed or because the step stopped before it,
  /// with no restore passed since, oldest first.
  private static func unsetBack(in newestFirst: [FinishedRun]) -> [FinishedRun] {
    let unsaved = LadderStep.stripUnsaved(brightness: LadderStep.stripBrightness).name
    let restore = LadderStep.restore(from: "").name
    var failed: [FinishedRun] = []
    for run in newestFirst.reversed() {
      let passed = run.result.verdict == Verdict.pass.name
      if run.result.command == restore, passed {
        failed = []
      } else if run.result.command == unsaved, !passed,
        let reason = run.result.reason,
        reason.hasPrefix(Ladder.putBackFailedMarker) || reason.hasPrefix(Ladder.notPutBackMarker)
      {
        failed.append(run)
      }
    }
    return failed
  }

  // MARK: - Power cycle

  /// Waits until the device `serial` has left `provider`'s list and is back
  /// on it, and returns the transport it came back with. Throws
  /// `TransportError.timedOut` when that takes longer than `timeout`.
  public static func awaitReattach(
    provider: any QuadroDeviceProvider, serial: String, timeout: Duration,
    sleep: @escaping @Sendable (Duration) async throws -> Void
  ) async throws -> any QuadroTransport {
    let lists = await provider.attachedDevices()
    // `nil` is the timer, or a list that ended because the task was cancelled.
    return try await withThrowingTaskGroup(of: (any QuadroTransport)?.self) { group in
      group.addTask {
        var wasGone = false
        for await devices in lists {
          guard let device = devices.first(where: { $0.id == serial }) else {
            wasGone = true
            continue
          }
          if wasGone { return device.transport }
        }
        return nil
      }
      group.addTask {
        try await sleep(timeout)
        return nil
      }
      defer { group.cancelAll() }
      guard let transport = try await group.next() ?? nil else {
        try Task.checkCancellation()
        throw TransportError.timedOut
      }
      return transport
    }
  }

  /// Whole milliseconds, for log lines.
  internal static func milliseconds(_ duration: Duration) -> Int64 {
    duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000
  }

  private static func contents(_ path: String) throws -> [UInt8] {
    [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
  }
}
