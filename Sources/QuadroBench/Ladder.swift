import Foundation
import QuadroKit

/// What a chart step that passed left on record: the config it stored, the
/// power-cycle counter in its last status report, taken after the save was
/// verified, and the name of its run folder.
public struct ChartRecord: Equatable, Sendable {
  public var config: [UInt8]
  public var powerCycles: Int
  public var folder: String

  public init(config: [UInt8], powerCycles: Int, folder: String) {
    self.config = config
    self.powerCycles = powerCycles
    self.folder = folder
  }
}

/// The first writes to a device, one cautious step at a time. Every write
/// goes through the session; the steps add the checks and the evidence.
///
/// The session must reach the device through the same `RecordingTransport`,
/// so that its sets and saves show up as markers in the step's status CSV.
public struct Ladder: Sendable {
  /// Offsets in report 0x03, written out here to check the codec against
  /// them instead of against itself.
  private enum ConfigOffset {
    static let fan1ChartSpeed = 0x19
    static let stripBrightness = 0x18A
    static let checksum = 959
  }

  /// The subfolder of a react run that holds the state to go back to, as
  /// the `config.bin` and `names.bin` that `restore(from:)` reads.
  public static let originalFolder = "original"

  /// How the reason of a react starts when it could not put the device
  /// back; the gate of the next react looks for it.
  public static let restoreFailedMarker = "RESTORE FAILED"

  /// The config a step left stored, in its run folder.
  public static let configAfterFile = "config-after.bin"

  private static let fan = 0
  /// The device reports once a second.
  private static let samplePeriod: Duration = .seconds(1)
  /// Samples around a write whose effect is not judged.
  private static let fewSamples = 3
  private static let samplesBeforeReaction = 5
  /// Thirty seconds at each point of the reaction test.
  private static let samplesPerPoint = 30
  /// A device back from a power cycle may not answer at once.
  private static let readRetries = 5
  private static let retryPause: Duration = .seconds(1)
  /// How often react's restore is tried while it cannot read the device.
  private static let restoreAttempts = 3

  private let session: QuadroSession
  private let transport: RecordingTransport
  /// What the session writes through: the transport that keeps sets apart.
  private let device: any QuadroTransport
  private let run: RunFolder
  private let sleep: @Sendable (Duration) async throws -> Void
  private let awaitPowerCycle: @Sendable () async throws -> any QuadroTransport

  /// `sleep` paces the status sampling. `awaitPowerCycle` returns once the
  /// device has gone and come back, with the transport of the device that
  /// came back. `device` is the transport the session was built on, when
  /// that is not `transport` itself: the one that keeps sets apart.
  public init(
    session: QuadroSession, transport: RecordingTransport, device: (any QuadroTransport)? = nil,
    run: RunFolder,
    sleep: @escaping @Sendable (Duration) async throws -> Void,
    awaitPowerCycle: @escaping @Sendable () async throws -> any QuadroTransport
  ) {
    self.session = session
    self.transport = transport
    self.device = device ?? transport
    self.run = run
    self.sleep = sleep
    self.awaitPowerCycle = awaitPowerCycle
  }

  // MARK: - ladder identical

  /// Writes back the config and names the device holds. `write` would send
  /// nothing for an unchanged config, so this is a restore of a backup made
  /// from the read.
  public func identical() async throws -> Verdict {
    let before: DeviceSnapshot
    do {
      before = try await session.read()
    } catch {
      return Self.verdict(for: error)
    }
    try await note(before)

    do {
      _ = try await recording { () async throws(SessionError) in
        try await session.restore(backup(of: before))
      }
    } catch {
      return Self.verdict(for: error)
    }
    await transport.mark("verified")
    await sampleAfterVerifiedWrite()

    // The session compared both read-backs; what is left to check is that
    // config and names were each saved.
    let saves = await transport.events.filter { $0.name == "save" }.count
    guard saves == 2 else {
      return .fail("expected two saves, the transport saw \(saves)")
    }
    return .pass
  }

  // MARK: - How soon after a set a read is answered

  /// The pauses `settle` tries when none are given. Nothing under 50 ms:
  /// a shorter pause is for a run that asks for it by name.
  public static let settlePauses: [Duration] = [
    .milliseconds(1000), .milliseconds(200), .milliseconds(50),
  ]
  public static let settleRounds = 3
  /// One row per round: the pause, the round, and how the read ended.
  public static let settleFile = "settle.csv"

  /// Measures how soon after a set the device answers a read.
  ///
  /// A read about 2 ms after a set was refused on the device, not every
  /// time. The pauses are tried longest first. For each, `rounds` times: the
  /// config the device holds is set again unchanged, the pause is waited,
  /// and the config is read once. That one read is the only exchange of the
  /// tool that is not held back after a set: it is the measurement. Then the
  /// gap is waited and the config is read again, through the paced transport
  /// like the set of the next round.
  ///
  /// The step ends at the first measuring read that is refused, once the
  /// read a gap later has shown the device still answers: a shorter pause
  /// is tried only when the longer one was answered in every round. It
  /// passes with the least such pause in the log, and is inconclusive when
  /// not even the longest was answered.
  ///
  /// A measuring read that is answered with other bytes than were set ends
  /// the step as a failure, after the same read a gap later: a refusal is
  /// what the step measures, a wrong answer is a fault. The failure names
  /// the file that holds the answer and the least pause answered before it.
  ///
  /// Nothing is sent when the device cannot be read at the start. A set
  /// that fails, and a read a gap later that is refused or has other bytes,
  /// end the step as a failure. No save is sent: the bytes are the device's
  /// own. `gap` is never taken as less than `PacedTransport.defaultGap`,
  /// whatever the run's own gap: the rounds of this step are sets in a row.
  public func settle(
    pauses: [Duration] = Ladder.settlePauses, rounds: Int = Ladder.settleRounds, gap: Duration
  ) async throws -> Verdict {
    let gap = max(gap, PacedTransport.defaultGap)
    let pauses = pauses.sorted(by: >)
    let before: DeviceSnapshot
    do {
      before = try await session.read()
    } catch {
      return Self.verdict(for: error)
    }
    try await note(before)
    let config = before.config.bytes
    try run.append(Self.settleFile, Array("pause_ms,round,read,detail\n".utf8))
    run.log(
      "settle: at most \(pauses.count * max(1, rounds)) identical sets of the config, none "
        + "saved; \(Bench.milliseconds(gap)) ms after each round's read before the next")

    // Per pause: the reads that were answered, of the reads that were made.
    var tally: [(pause: Duration, answered: Int, made: Int)] = []
    var sets = 0
    var unanswered: (pause: Duration, word: String)?
    rounds: for pause in pauses {
      let milliseconds = Bench.milliseconds(pause)
      tally.append((pause, 0, 0))
      for round in 1...max(1, rounds) {
        let name = "pause \(milliseconds) ms, round \(round)"
        do {
          try await device.setFeatureReport(config)
        } catch let error as TransportError {
          return .fail(
            "\(name): the set failed: \(error); stopped, nothing more was sent. "
              + Self.settleSummary(tally))
        }
        sets += 1
        try await sleep(pause)

        // Straight to the recorder, past the pacing: the read whose timing
        // is the question.
        let outcome: (word: String, detail: String)
        var otherBytes: String?
        do {
          let reply = try await transport.getFeatureReport(id: Report.config, length: config.count)
          if reply == config {
            outcome = ("answered", "")
          } else {
            outcome = ("different", "the reply is not the bytes that were set")
            otherBytes = await transport.lastReplyFile ?? "not kept"
          }
        } catch let error as TransportError {
          outcome = ("refused", "\(error)")
        }
        tally[tally.count - 1].made += 1
        if outcome.word == "answered" { tally[tally.count - 1].answered += 1 }
        run.log("\(name): read \(outcome.word)\(outcome.detail.isEmpty ? "" : ": \(outcome.detail)")")
        try run.append(
          Self.settleFile,
          Array("\(milliseconds),\(round),\(outcome.word),\(Self.csvField(outcome.detail))\n".utf8))

        try await sleep(gap)
        let stopped = "stopped, nothing more was sent. "
        do {
          let later = try await device.getFeatureReport(id: Report.config, length: config.count)
          guard later == config else {
            return .fail(
              "\(name): \(Bench.milliseconds(gap)) ms after the read the device answers with "
                + "other bytes than were set; \(stopped)" + Self.settleSummary(tally))
          }
        } catch let error as TransportError {
          return .fail(
            "\(name): the device does not answer a read \(Bench.milliseconds(gap)) ms after "
              + "the one before: \(error); \(stopped)" + Self.settleSummary(tally))
        }
        if let otherBytes {
          let least = Self.leastAnswered(tally, rounds: rounds).map {
            "Least pause answered in every round before it: \(Bench.milliseconds($0)) ms. "
          }
          return .fail(
            "\(name): the read answered with other bytes than were set (\(otherBytes)); "
              + stopped + (least ?? "No pause was answered in every round before it. ")
              + Self.settleSummary(tally))
        }
        if outcome.word != "answered" {
          unanswered = (pause, "was refused")
          break rounds
        }
      }
    }

    if unanswered != nil {
      run.log(
        "stopped at the first read that was not answered: no shorter pause was tried. "
          + Self.settleSummary(tally))
    } else {
      run.log(Self.settleSummary(tally))
    }
    run.log("no save was sent: the device stores what it stored before")
    guard let least = Self.leastAnswered(tally, rounds: rounds) else {
      let first = unanswered.map {
        "the read \(Bench.milliseconds($0.pause)) ms after a set \($0.word)"
      }
      return .inconclusive(
        "no pause was answered in every round: \(first ?? "no read was made"). "
          + "\(sets == 1 ? "One set was" : "\(sets) sets were") sent and nothing more; "
          + "nothing was saved. Try longer pauses with --pauses")
    }
    run.log("least pause answered in every round: \(Bench.milliseconds(least)) ms")
    return .pass
  }

  /// The least pause whose reads were all made and all answered. The
  /// pauses run from long to short, so it is the last such one.
  private static func leastAnswered(
    _ tally: [(pause: Duration, answered: Int, made: Int)], rounds: Int
  ) -> Duration? {
    tally.last { $0.made == max(1, rounds) && $0.answered == $0.made }?.pause
  }

  /// `Reads answered after a set, by pause: 1000 ms: 3 of 3; 200 ms: 1 of 2`
  /// for the reads made so far.
  private static func settleSummary(
    _ tally: [(pause: Duration, answered: Int, made: Int)]
  ) -> String {
    let parts = tally.filter { $0.made > 0 }.map {
      "\(Bench.milliseconds($0.pause)) ms: \($0.answered) of \($0.made)"
    }
    guard !parts.isEmpty else { return "No read was made" }
    return "Reads answered after a set, by pause: " + parts.joined(separator: "; ")
  }

  /// A field of a CSV row: commas and quotes would split it.
  private static func csvField(_ text: String) -> String {
    text.replacingOccurrences(of: ",", with: ";").replacingOccurrences(of: "\"", with: "'")
  }

  // MARK: - ladder chart

  /// Changes fan 1's chart speed, a value that moves nothing on the bench,
  /// and checks that the stored config differs in that field only.
  ///
  /// `storedByPassingChart` is the config the latest earlier chart of this
  /// device left stored, when that chart passed. A device that holds
  /// exactly that config, with `rpm` in it, passes again, so that running
  /// the step twice does not hold back the next one. A device that came by
  /// `rpm` in any other way, a restore for one, has shown nothing about a
  /// chart write.
  public func chart(
    rpm: Int = LadderStep.chartSpeed, storedByPassingChart: [UInt8]? = nil
  ) async throws -> Verdict {
    let before: DeviceSnapshot
    do {
      before = try await session.read()
    } catch {
      return Self.verdict(for: error)
    }
    try await note(before)

    var config = before.config.decode()
    guard config.fans[Self.fan].setup.chartMaxRPM != rpm else {
      guard storedByPassingChart == before.config.bytes else {
        // Running the step again would find the same; only another value
        // makes it write.
        return .inconclusive(
          "fan 1's chart speed is already \(rpm); nothing was sent. "
            + "Run `ladder chart --rpm <another value>`, then `ladder persist` with that --rpm")
      }
      run.log(
        "fan 1's chart speed is already \(rpm) and the device holds the config the latest "
          + "ladder chart before this one stored when it passed; nothing was sent")
      // What the next run of the step compares with.
      try run.write(Self.configAfterFile, before.config.bytes)
      return .pass
    }
    config.fans[Self.fan].setup.chartMaxRPM = rpm

    // The session reads the device again before it writes. The step writes
    // the settings it read first with one of them changed, so a device that
    // holds anything else by then is not written: every setting that
    // changed in between would go back to what it was.
    let after: DeviceSnapshot
    do {
      after = try await recording { () async throws(SessionError) in
        try await session.write(
          config, expecting: ReviewedState(config: before.config, names: before.names))
      }
    } catch {
      if case .deviceChanged(let now) = error {
        let held = now.config.decode().fans[Self.fan].setup.chartMaxRPM == rpm
        return Self.changedBetweenReads(
          from: before, to: now,
          own: [ConfigOffset.fan1ChartSpeed, ConfigOffset.fan1ChartSpeed + 1],
          target: held ? "chart speed \(rpm)" : nil)
      }
      return Self.verdict(for: error)
    }
    await transport.mark("verified")
    do {
      try run.write(Self.configAfterFile, after.config.bytes)
    } catch {
      // Without the file a later run of the step cannot pass on this value
      // unwritten; what this run did to the device stands.
      run.log(
        "\(Self.verifiedWrite); \(Self.configAfterFile) could not be written: "
          + error.localizedDescription)
    }
    await sampleAfterVerifiedWrite()

    let stored = Array(after.config.bytes[ConfigOffset.fan1ChartSpeed...].prefix(2))
    guard stored == [UInt8(truncatingIfNeeded: rpm >> 8), UInt8(truncatingIfNeeded: rpm)] else {
      return .fail(
        "bytes 0x19 and 0x1a are \(Bench.hex(stored[0])) \(Bench.hex(stored[1])), not \(rpm)")
    }
    if let offsets = Self.strayBytes(
      from: before.config, to: after.config,
      own: [ConfigOffset.fan1ChartSpeed, ConfigOffset.fan1ChartSpeed + 1])
    {
      return .fail("bytes other than the chart speed and the checksum changed: \(offsets)")
    }
    return .pass
  }

  // MARK: - ladder strip

  /// The config a strip-unsaved step set and did not save, in its run
  /// folder.
  public static let configUnsavedFile = "config-unsaved.bin"

  /// How the reason of a strip-unsaved step starts when it could not set
  /// back what the device held.
  public static let putBackFailedMarker = "PUT BACK FAILED"

  /// How the reason of a strip-unsaved step starts when it stopped at its
  /// first set, or at the read after it, and so never set back what the
  /// device held: the device may hold the set, not saved.
  public static let notPutBackMarker = "NOT PUT BACK"

  /// Changes the strip's brightness, one byte, saves it, and checks that
  /// the stored config differs in that byte only. Whether the strip then
  /// looks brighter or dimmer is for the person at it to note.
  public func strip(brightness: Int = LadderStep.stripBrightness) async throws -> Verdict {
    let before: DeviceSnapshot
    do {
      before = try await session.read()
    } catch {
      return Self.verdict(for: error)
    }
    try await note(before)

    var config = before.config.decode()
    var lighting = before.config.decodeLighting()
    let held = lighting.strip.brightness
    guard held != brightness else {
      return .inconclusive(Self.brightnessAlreadyStored(brightness))
    }
    lighting.strip.brightness = brightness
    config.lighting = lighting

    // As in `chart`: a device that holds anything else by the time of the
    // write than this step read is not written.
    let after: DeviceSnapshot
    do {
      after = try await recording { () async throws(SessionError) in
        try await session.write(
          config, expecting: ReviewedState(config: before.config, names: before.names))
      }
    } catch {
      if case .deviceChanged(let now) = error {
        let held = now.config.decodeLighting().strip.brightness == brightness
        return Self.changedBetweenReads(
          from: before, to: now, own: [ConfigOffset.stripBrightness],
          target: held ? "brightness \(brightness)" : nil)
      }
      return Self.verdict(for: error)
    }
    await transport.mark("verified")
    do {
      try run.write(Self.configAfterFile, after.config.bytes)
    } catch {
      // What this run did to the device stands.
      run.log(
        "\(Self.verifiedWrite); \(Self.configAfterFile) could not be written: "
          + error.localizedDescription)
    }
    await sampleAfterVerifiedWrite()

    let stored = after.config.bytes[ConfigOffset.stripBrightness]
    guard Int(stored) == brightness else {
      return .fail("byte 0x18a is \(Bench.hex(stored)), not \(brightness)")
    }
    if let offsets = Self.strayBytes(
      from: before.config, to: after.config, own: [ConfigOffset.stripBrightness])
    {
      return .fail("bytes other than the strip's brightness and the checksum changed: \(offsets)")
    }
    run.log(
      "the strip's brightness is stored as \(brightness); it was \(held). "
        + "LOOK AT THE STRIP and note what it shows")
    return .pass
  }

  /// Why a step that changes one setting sent nothing to a device that was
  /// `before` at the step's read and is `now` at the write's own. `own` are
  /// the bytes of the step's setting, and `target` names the step's value
  /// when `now` holds it. A device that differs in that alone has the value
  /// already, and the step has shown nothing about a write; any other
  /// difference is another hand's, which the step would have written back
  /// to what it first read.
  private static func changedBetweenReads(
    from before: DeviceSnapshot, to now: DeviceSnapshot, own: Set<Int>, target: String?
  ) -> Verdict {
    let offsets = now.config.bytes.indices.filter {
      $0 < ConfigOffset.checksum && now.config.bytes[$0] != before.config.bytes[$0]
    }
    if let target, now.names == before.names, offsets.allSatisfy(own.contains) {
      return .inconclusive(
        "nothing was sent: the device held \(target) by the time of the write, "
          + "though not when this step first read it. Run the step again")
    }
    var places: [String] = []
    if !offsets.isEmpty {
      places.append("at " + offsets.map { Bench.hex($0) }.joined(separator: " "))
    }
    if now.names != before.names { places.append("in its names") }
    return .inconclusive(
      "nothing was sent: the device changed between this step's two reads, "
        + places.joined(separator: " and ") + ". "
        + "The step writes what it first read and would have put those back as they were. "
        + "Find what else writes to this device, then run the step again")
  }

  /// The offsets, as the tool prints them, at which `after` differs from
  /// `before` outside the step's `own` bytes and the checksum; `nil` when
  /// there are none. A step that changes one setting has to leave every
  /// other byte: the session reads back what it sent, so this is a second
  /// look at what was sent, by the bytes and not by the fields.
  static func strayBytes(from before: ConfigBlob, to after: ConfigBlob, own: Set<Int>) -> String? {
    let stray = after.bytes.indices.filter {
      after.bytes[$0] != before.bytes[$0] && !own.contains($0) && $0 < ConfigOffset.checksum
    }
    return stray.isEmpty ? nil : stray.map { Bench.hex($0) }.joined(separator: " ")
  }

  private static func brightnessAlreadyStored(_ brightness: Int) -> String {
    "the strip's brightness is already \(brightness); nothing was sent. "
      + "Give another value with --brightness"
  }

  /// How a strip-unsaved step went between its set and the set back.
  private enum Unsaved {
    /// The device held the set and the operator said whether the strip
    /// changed.
    case answered
    case interrupted
    /// The question was put and no answer came, or one came only after the
    /// step was interrupted.
    case unanswered(interrupted: Bool)
    /// The read after the set was not the bytes that were set.
    case notTaken(String)
  }

  /// Finds out whether the LEDs change at a set or only at the save: sets
  /// the config with another strip brightness, reads it back, has `ask` put
  /// the question to the person at the strip, then sets back the config
  /// read at the start and reads that back. No save is sent, so the device
  /// stores throughout what it stored before.
  ///
  /// The two sets go past the session, which always saves; they go through
  /// the transport that keeps sets apart. What the device held is kept in
  /// the run folder's `original` before the first set. A set that fails,
  /// or a read after a set that fails, ends the step with nothing more
  /// sent. Whatever else happens after the first set, an interruption
  /// too, the config read at the start is set back.
  ///
  /// `ask` returns `nil` when no answer came. No answer, and an answer that
  /// arrives after the step's task was cancelled, are not taken as "did not
  /// change": the step is then inconclusive and nothing is put on record
  /// about the strip.
  public func stripUnsaved(
    brightness: Int = LadderStep.stripBrightness, ask: (String) -> Bool?
  ) async throws -> Verdict {
    let before: DeviceSnapshot
    do {
      before = try await session.read()
    } catch {
      return Self.verdict(for: error)
    }
    try await note(before)

    var lighting = before.config.decodeLighting()
    let held = lighting.strip.brightness
    guard held != brightness else {
      return .inconclusive(Self.brightnessAlreadyStored(brightness))
    }
    lighting.strip.brightness = brightness
    var changed = before.config
    var config = changed.decode()
    config.lighting = lighting
    do {
      try changed.apply(config)
    } catch {
      return .fail("the config does not fit its fields: \(error); nothing was sent")
    }
    let original = before.config.bytes
    let kept = try keepOriginal(before)
    try run.write(Self.configUnsavedFile, changed.bytes)
    run.log(
      "strip-unsaved: one set of the config with the strip's brightness at \(brightness) "
        + "(the device holds \(held)), then one set of the config read at the start; no save")

    let name = "brightness \(brightness)"
    let nothingSaved =
      "nothing was saved, so the device should come back with what it stored after a power "
      + "cycle. The config read at the start is in \(kept.path): "
      + "quadro-bench ladder restore --from \(Bench.shellQuoted(kept.path)) "
      + "writes it back and saves it"
    do {
      try await device.setFeatureReport(changed.bytes)
    } catch {
      // A set that threw may have reached the device all the same.
      return .fail(
        "\(Self.notPutBackMarker): the set of \(name) failed: \(error); stopped, "
          + "nothing more was sent. "
          + "The device may hold \(name), not saved; \(nothingSaved)")
    }

    var outcome = Unsaved.interrupted
    do {
      let reply = try await device.getFeatureReport(id: Report.config, length: original.count)
      if reply == changed.bytes {
        await transport.mark("read-back")
        if try await sampleUnsaved() {
          let changedOnStrip = ask(
            "The config with strip \(name) is set and not saved; the device stored \(held). "
              + "Did the strip change? Type y if it did, anything else if it did not:")
          if Task.isCancelled {
            outcome = .unanswered(interrupted: true)
          } else if let changedOnStrip {
            run.log(
              "the operator says the strip "
                + (changedOnStrip ? "changed" : "did not change")
                + " while the set was not saved")
            outcome = .answered
          } else {
            outcome = .unanswered(interrupted: false)
          }
        }
      } else if reply == original {
        outcome = .notTaken(
          "the device ignored the set of \(name): the read after it equals the state before")
      } else {
        outcome = .notTaken(
          "the read after the set of \(name) is not what was sent, "
            + (Self.difference(changed.bytes, reply, ("sent", "read back")) ?? "in no byte"))
      }
    } catch is CancellationError {
      // The set back below runs all the same.
    } catch {
      return .fail(
        "\(Self.notPutBackMarker): the read after the set of \(name) failed: \(error); "
          + "stopped, nothing more was sent. "
          + "The device may hold \(name), not saved; \(nothingSaved)")
    }

    // Its own task, so that a Ctrl-C that stopped the step does not also
    // stop the set back.
    let failure = await Task { await setBack(original, after: name) }.value
    if let failure {
      return .fail("\(Self.putBackFailedMarker): \(failure); \(nothingSaved)")
    }
    let putBack = "the config read at the start was set back and read back; nothing was saved"
    switch outcome {
    case .answered:
      run.log("no save was sent: the device stores what it stored before")
      return .pass
    case .interrupted:
      return .inconclusive("interrupted before the operator was asked; \(putBack)")
    case .unanswered(let interrupted):
      return .inconclusive(
        (interrupted
          ? "interrupted before the question about the strip was answered"
          : "the question about the strip was not answered") + "; \(putBack)")
    case .notTaken(let finding):
      return .fail("\(finding); \(putBack)")
    }
  }

  /// The few samples a strip-unsaved step takes while the device holds the
  /// set. Sampling that stops is a note in the log; only an interruption
  /// ends the wait for the operator, and then the answer is `false`.
  private func sampleUnsaved() async throws -> Bool {
    do {
      _ = try await sample(Self.fewSamples, event: "unsaved")
    } catch is CancellationError {
      return false
    } catch {
      run.log("sampling while the set was not saved stopped: \(error)")
    }
    return true
  }

  /// Sets `original` and reads it back, with no save. Returns what went
  /// wrong and what the device then holds, or `nil`.
  private func setBack(_ original: [UInt8], after name: String) async -> String? {
    let what = "the set of the config read at the start"
    do {
      try await device.setFeatureReport(original)
    } catch {
      return "\(what) failed: \(error); stopped, nothing more was sent. "
        + "The device holds \(name), not saved"
    }
    do {
      let reply = try await device.getFeatureReport(id: Report.config, length: original.count)
      if let difference = Self.difference(original, reply, ("sent", "read back")) {
        return "the read after \(what) is not what was sent, \(difference). "
          + "What the device holds is not known"
      }
    } catch {
      return "the read after \(what) failed: \(error). What the device holds is not known"
    }
    await transport.mark("put-back")
    return nil
  }

  // MARK: - ladder persist

  /// Checks that the chart speed `ladder chart` wrote is still there after
  /// the operator has removed power and USB, and that the device counted
  /// the cycle.
  ///
  /// `chart` is what the latest chart step of this device left on record,
  /// when it passed. If the device holds exactly the config that step
  /// stored and its power-cycle counter is one more than at the end of that
  /// step, the power cycle has already happened and the step passes without
  /// asking for another: the counter is the device's own word for it. Any
  /// other counter, or any other config, and the step asks for a cycle of
  /// its own.
  public func persist(
    expectedRPM: Int = LadderStep.chartSpeed, afterChart chart: ChartRecord? = nil
  ) async throws -> Verdict {
    let before: DeviceSnapshot
    do {
      before = try await session.read()
    } catch {
      return Self.verdict(for: error)
    }
    try await note(before)

    let stored = before.config.decode().fans[Self.fan].setup.chartMaxRPM
    guard stored == expectedRPM else {
      return .fail("fan 1's chart speed is \(stored), not \(expectedRPM): run ladder chart first")
    }

    if let chart, before.config.bytes == chart.config {
      let counter = before.status.powerCycles
      if counter == chart.powerCycles + 1 {
        run.log(
          "the power cycle has already happened: the counter reads \(counter), "
            + "\(chart.folder) ended at \(chart.powerCycles), "
            + "and the device holds the config that run stored")
        try run.write(Self.configAfterFile, before.config.bytes)
        return .pass
      }
      if counter > chart.powerCycles + 1 {
        run.log(
          "the power-cycle counter reads \(counter) and \(chart.folder) ended at "
            + "\(chart.powerCycles): more than one power cycle since, so this step asks for "
            + "one of its own")
      }
    }

    run.log("REMOVE POWER AND USB from the QUADRO for 10 s, then reconnect both.")
    await transport.mark("power-cycle")
    let fresh: any QuadroTransport
    do {
      fresh = try await awaitPowerCycle()
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      return .inconclusive("no power cycle seen: \(error)")
    }

    // The session's transport belongs to the device that went away.
    let config: [UInt8]
    let statusBytes: [UInt8]
    do {
      (config, statusBytes) = try await readAfterPowerCycle(fresh)
    } catch let error as TransportError {
      return .fail("the device could not be read after the power cycle: \(error)")
    }
    try run.write(Self.configAfterFile, config)
    guard let status = await transport.record(statusBytes, event: "after") else {
      return .fail("the status report after the power cycle is not valid")
    }
    for line in Bench.summary(status) { run.log(line) }

    if let difference = Self.difference(before.config.bytes, config, ("before", "after")) {
      return .fail(
        "the config changed across the power cycle \(difference): the save did not persist")
    }
    let counted = before.status.powerCycles
    switch status.powerCycles - counted {
    case 1:
      return .pass
    case 0:
      return .inconclusive(
        "the power-cycle counter is still \(counted): the device did not lose power")
    default:
      return .inconclusive(
        "the power-cycle counter went from \(counted) to \(status.powerCycles), "
          + "expected \(counted + 1)")
    }
  }

  /// The config and a status report of the device that came back, read
  /// through the same recorded and paced transport as everything before the
  /// power cycle. A read the transport refuses is tried again, since a
  /// device that has only just enumerated is no evidence about what it
  /// stored; what the device answers is taken as it is.
  private func readAfterPowerCycle(
    _ fresh: any QuadroTransport
  ) async throws -> (config: [UInt8], status: [UInt8]) {
    await transport.replaceDevice(with: fresh)
    var retry = 0
    while true {
      do {
        let config = try await device.getFeatureReport(
          id: Report.config, length: ConfigBlob.size)
        return (config, try await device.nextStatus())
      } catch let error as TransportError where retry < Self.readRetries {
        retry += 1
        run.log(
          "the device could not be read after the power cycle: \(error); "
            + "retry \(retry) of \(Self.readRetries) in \(Self.retryPause)")
        try await sleep(Self.retryPause)
      }
    }
  }

  // MARK: - ladder react

  /// What one point of the reaction test showed.
  private struct Point {
    var label: String
    var target: ReactionTarget
    var outcome: Reaction.Outcome
    var last: StatusReport?
    /// Whether the recorder saw the set of the point's preset.
    var sent = true

    var reacted: Bool { sent && outcome == .reacted }

    var description: String {
      guard sent else {
        return "\(label): no set 0x03 was sent, so the point measured nothing"
      }
      let power = last.map { String($0.fans[Ladder.fan].power) } ?? "?"
      let rpm = last.map { String($0.fans[Ladder.fan].rpm) } ?? "?"
      let output = last.map { String($0.controllers[Ladder.fan].output) } ?? "?"
      return switch outcome {
      case .reacted:
        "\(label): reacted (fan power \(power), \(rpm) rpm)"
      case .powerOnly:
        "\(label): power only (fan power \(power), \(rpm) rpm outside \(target.rpm))"
      case .controllerOnly:
        "\(label): controller only (controller output \(output), fan power \(power))"
      case .noReaction:
        "\(label): no reaction (controller output \(output), fan power \(power), "
          + "wanted \(target.power))"
      }
    }
  }

  /// Runs fan 1 on a 50 % preset and then on a 100 % preset, thirty seconds
  /// each, and compares the reported power and speed with what the bench
  /// fan does at those powers. Whatever happens after the first read, the
  /// device is put back to what that read found.
  public func react() async throws -> Verdict {
    let before: DeviceSnapshot
    do {
      before = try await session.read()
    } catch {
      return Self.verdict(for: error)
    }
    // A preset is what this test leaves behind when it could not restore:
    // taken as the state to return to, it would be measured, "restored" and
    // passed.
    let controller = before.config.decode().fans[Self.fan].controller
    guard controller.mode != .powerPreset else {
      return .inconclusive(
        "fan 1 is already on a power preset (\(controller.presetPower)), which is not a state "
          + "to measure from or go back to: restore the original state first with "
          + "quadro-bench ladder restore --from DIR, where DIR is the \(Self.originalFolder)/ "
          + "of the react run that left the preset, or the folder of a passing read; "
          + "nothing was sent")
    }
    let kept = try keepOriginal(before)
    for line in Bench.summary(before.status) { run.log(line) }
    let original = backup(of: before)

    var points: [Point] = []
    var started: [StartedPoint] = []
    var stopped: (any Error)?
    do {
      _ = try await sample(Self.samplesBeforeReaction, event: "before")
      // The stored preset of the bench device was 100 %, so the mode and
      // the power change in one write.
      for (label, target) in [("half", Reaction.half), ("full", Reaction.full)] {
        started.append(StartedPoint(target: target, firstEvent: await transport.events.count))
        points.append(try await measure(label, target, onto: before.config))
      }
    } catch {
      // Whatever stopped the test, the fan must not stay on the preset:
      // the reason is kept and the restore below runs.
      stopped = error
    }
    // Asked before the restore, whose sets and saves come after.
    let sent = await written(started)
    let failure = stopped.map { Self.describe(stopping: $0, sent: sent) }

    // Its own task, so that a Ctrl-C that stopped the test does not also
    // stop the restore.
    let restoreFailure = await Task { await putBack(original, keptIn: kept) }.value

    if let restoreFailure {
      let earlier = failure.map { " The test had stopped earlier: \($0)." } ?? ""
      return .fail(
        "\(Self.restoreFailedMarker): \(restoreFailure).\(earlier) "
          + "Fan 1 may still run on the test preset. "
          + "The state read at the start is in \(kept.path): "
          + "run quadro-bench ladder restore --from \(Bench.shellQuoted(kept.path))")
    }
    if let failure {
      return .fail("\(failure); the device was restored")
    }
    guard points.allSatisfy(\.reacted) else {
      return .fail(points.map(\.description).joined(separator: "; "))
    }
    return .pass
  }

  /// A point of the reaction test and where its events begin in the
  /// recorder's list.
  private struct StartedPoint {
    var target: ReactionTarget
    var firstEvent: Int
  }

  /// Why the reaction test stopped, always with `sent`, which is what had
  /// reached the device by then: an error that sent nothing says so of its
  /// own write only, and an earlier point may have been written.
  private static func describe(stopping error: any Error, sent: String) -> String {
    switch error {
    case is CancellationError, SessionError.writeFailed(is CancellationError, _, _),
      SessionError.readBackFailed(is CancellationError, _, _, _):
      // A Ctrl-C in the wait before a save comes back as a failed write,
      // and one in the settle before a read-back as a failed read-back.
      "interrupted; \(sent)"
    case let error as SessionError:
      // The backup of a failed preset write is not the state to go back to.
      switch error {
      case .writeFailed, .readBackFailed, .verifyFailed:
        "\(describe(error, namingBackup: false)); \(sent)"
      default:
        describe(error, namingBackup: false, sent: sent)
      }
    default:
      "\(error); \(sent)"
    }
  }

  /// What the reaction test had written when it stopped, going by the sets
  /// and saves the device answered. A set that was begun and not answered
  /// may have reached it: then this does not say that nothing was sent. To be asked before the restore,
  /// whose sets and saves come after.
  private func written(_ started: [StartedPoint]) async -> String {
    let events = await transport.events
    var presets: [String] = []
    var unconfirmed: [String] = []
    for (index, point) in started.enumerated() {
      let end = index + 1 < started.count ? started[index + 1].firstEvent : events.count
      let own = events[point.firstEvent..<end]
      let preset = "the \(point.target.power / 100) % preset"
      if own.contains(where: { $0.name == "set" }) {
        let saved = own.contains { $0.name == "save" }
        presets.append("\(preset) was written " + (saved ? "and saved" : "but not saved"))
      } else if own.contains(where: { $0.name == RecordingTransport.unansweredSet }) {
        // Begun and not answered: it may have reached the device.
        unconfirmed.append("the set of \(preset) was not confirmed")
      }
    }
    if presets.isEmpty {
      return unconfirmed.isEmpty ? "nothing was sent" : "no set was confirmed"
    }
    return (presets + unconfirmed).joined(separator: ", ")
  }

  /// Writes the preset of `target` for fan 1 and samples the point.
  private func measure(
    _ label: String, _ target: ReactionTarget, onto config: ConfigBlob
  ) async throws -> Point {
    var wanted = config.decode()
    wanted.fans[Self.fan].controller.mode = .powerPreset
    wanted.fans[Self.fan].controller.presetPower = target.power

    let earlier = await transport.events.count
    _ = try await recording { () async throws(SessionError) in
      try await session.write(wanted)
    }
    // A write that changes nothing is not sent, and thirty seconds of a
    // preset the device already held say nothing about the write path.
    let sent = await transport.events.dropFirst(earlier).contains { $0.name == "set" }
    guard sent else {
      let point = Point(
        label: label, target: target, outcome: .noReaction, last: nil, sent: false)
      run.log(point.description)
      return point
    }
    await transport.mark("verified")
    let samples = try await sample(Self.samplesPerPoint, event: label)

    let point = Point(
      label: label, target: target,
      outcome: Reaction.evaluate(samples, fan: Self.fan, target: target), last: samples.last)
    run.log(point.description)
    await logDelays(target, eventsFrom: earlier)
    return point
  }

  /// How long after the set, and after the save, the fan first reported
  /// the new power: whether a set takes effect before it is saved.
  private func logDelays(_ target: ReactionTarget, eventsFrom earlier: Int) async {
    let events = await transport.events.dropFirst(earlier)
    guard let set = events.first(where: { $0.name == "set" }) else {
      run.log("delay: the recorder did not see the set")
      return
    }
    let samples = await transport.samples
    guard
      let first = Reaction.firstSample(
        atPower: target.power, fan: Self.fan, in: samples, from: set.at)
    else {
      run.log("delay: no status sample at fan power \(target.power) after the set")
      return
    }
    func seconds(_ interval: TimeInterval) -> String { String(format: "%.3f", interval) }
    var line =
      "delay: first status sample at fan power \(target.power) came "
      + "\(seconds(first.timeIntervalSince(set.at))) s after the set"
    if let save = events.first(where: { $0.name == "save" }) {
      let afterSave = first.timeIntervalSince(save.at)
      line +=
        afterSave < 0
        ? ", \(seconds(-afterSave)) s before the save"
        : ", \(seconds(afterSave)) s after the save"
    }
    run.log(line)
  }

  /// Saves what `react` found on the device where `restore(from:)` reads
  /// it, and returns that folder.
  private func keepOriginal(_ before: DeviceSnapshot) throws -> URL {
    let folder = run.url.appendingPathComponent(Self.originalFolder, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try run.write("\(Self.originalFolder)/config.bin", before.config.bytes)
    try run.write("\(Self.originalFolder)/names.bin", before.names.bytes)
    return folder
  }

  /// Restores `original`, which is also on disk in `folder`, and checks the
  /// device holds it. Returns what went wrong, or `nil`.
  private func putBack(_ original: Backup, keptIn folder: URL) async -> String? {
    run.log("restoring the config and names read at the start")
    if let failure = await restoreRetrying(original, keptIn: folder) {
      return failure
    }
    await transport.mark("restored")
    do {
      let after = try await session.read()
      guard after.config == original.config, after.names == original.names else {
        return "the device does not hold the restored config and names"
      }
    } catch {
      return Self.unconfirmed(error, files: folder)
    }

    do {
      // The curve the bench device held gives about 47 % at 32.7 °C.
      let settled = try await sample(Self.samplesPerPoint, event: "settled")
      if let last = settled.last {
        run.log(
          "settled at fan power \(last.fans[Self.fan].power), \(last.fans[Self.fan].rpm) rpm")
      }
    } catch {
      // The device is restored; only where the fan settles is not on record.
      run.log("sampling after the restore stopped: \(error)")
    }
    return nil
  }

  /// The restore of `putBack`. One that could not read the device has sent
  /// nothing and is tried again after a pause, `restoreAttempts` times in
  /// all: a single bad read must not leave the fan on the preset. A device
  /// that is disconnected is not tried again: its transport does not come
  /// back, and the restore has to be started anew once it is connected.
  /// Any other failure is final. Returns what went wrong, or `nil`.
  private func restoreRetrying(_ original: Backup, keptIn folder: URL) async -> String? {
    var attempt = 1
    while true {
      let failed: SessionError
      do {
        _ = try await recording { () async throws(SessionError) in
          try await session.restore(original)
        }
        return nil
      } catch {
        failed = error
      }

      let cause: String
      let failure: String
      switch failed {
      case .readFailed(TransportError.disconnected):
        // Every further attempt meets the same transport, which is of a
        // device that has gone.
        return "the device is disconnected and was not put back. Trying again does not help "
          + "after an unplug: connect it and run "
          + "quadro-bench ladder restore --from \(Bench.shellQuoted(folder.path))"
      case .readFailed(let error):
        cause = "\(error)"
        failure = Self.notWritten(error, files: folder)
      case .unreadable(let error):
        cause = Bench.describe(error)
        failure = Self.describe(failed, namingBackup: false, sent: "the restore sent nothing")
      default:
        // The backup the session took holds the test preset.
        return Self.describe(failed, namingBackup: false, sent: "the restore sent nothing")
      }
      guard attempt < Self.restoreAttempts else { return failure }
      run.log(
        "restore attempt \(attempt) of \(Self.restoreAttempts) could not read the device and "
          + "sent nothing (\(cause)); trying again in \(Self.retryPause)")
      do {
        try await sleep(Self.retryPause)
      } catch {
        run.log("the pause before the next restore attempt stopped: \(error)")
        return failure
      }
      attempt += 1
    }
  }

  // MARK: - End

  /// The serial a folder of restore files records, and the file that says
  /// so: a run folder's `result.json`, a backup-store folder's `info.json`,
  /// or for the `original` folder of a react run the `result.json` beside
  /// it. `nil` when the folder records none.
  internal static func recordedSerial(of folder: URL) -> (serial: String, file: String)? {
    struct Record: Decodable {
      var serial: String
    }
    let candidates = [
      folder.appendingPathComponent(RunFolder.resultFile),
      folder.appendingPathComponent("info.json"),
      folder.deletingLastPathComponent().appendingPathComponent(RunFolder.resultFile),
    ]
    for file in candidates {
      // A file that is absent or says nothing of a serial is passed over.
      if let data = try? Data(contentsOf: file),
        let record = try? JSONDecoder().decode(Record.self, from: data)
      {
        return (record.serial, file.path)
      }
    }
    return nil
  }

  /// Writes back `config.bin` and `names.bin` of `backupFolder`: the run
  /// folder of a `read`, the `original` folder of a react run, or a
  /// folder of the backup store.
  ///
  /// The files must be on record as read from the device attached. Files
  /// of another QUADRO, and files whose folder records no serial, are
  /// written only with `allowingOtherDevice`.
  public func restore(
    from backupFolder: URL, allowingOtherDevice: Bool = false
  ) async throws -> Verdict {
    let config: [UInt8]
    let names: [UInt8]
    do {
      config = [UInt8](try Data(contentsOf: backupFolder.appendingPathComponent("config.bin")))
      names = [UInt8](try Data(contentsOf: backupFolder.appendingPathComponent("names.bin")))
    } catch {
      // Both files are needed; which one is missing is in the error.
      return .fail(
        "cannot read config.bin and names.bin in \(backupFolder.path): "
          + error.localizedDescription)
    }

    let current: DeviceSnapshot
    do {
      current = try await session.read()
    } catch {
      return Self.restoreVerdict(for: error, files: backupFolder)
    }
    try await note(current)

    let attached = current.status.serial
    let recorded = Self.recordedSerial(of: backupFolder)
    if recorded?.serial != attached {
      let finding =
        recorded.map { "the files in \(backupFolder.path) are of QUADRO \($0.serial) (\($0.file))" }
        ?? "\(backupFolder.path) does not record which QUADRO its files are of "
        + "(no result.json or info.json with a serial)"
      guard allowingOtherDevice else {
        return .fail(
          "refused: \(finding), and the device attached is \(attached); nothing was sent. "
            + "--other-device writes them all the same")
      }
      run.log("\(finding); writing them to \(attached) as --other-device asks")
    }

    let wanted: Backup
    do {
      wanted = try BackupImport.raw(
        config: config, names: names, serial: current.status.serial,
        firmware: current.status.firmware, date: run.now())
    } catch let error as ReportError {
      return .fail("the files in \(backupFolder.path) are not valid: \(Bench.describe(error))")
    }

    do {
      _ = try await recording { () async throws(SessionError) in
        try await session.restore(wanted)
      }
    } catch {
      return Self.restoreVerdict(for: error, files: backupFolder)
    }
    await transport.mark("verified")
    let after: DeviceSnapshot
    do {
      after = try await session.read()
    } catch {
      let reason = Self.unconfirmed(error, files: backupFolder)
      if case .cancelled = error {
        return .inconclusive(reason)
      }
      return .fail(reason)
    }
    await sampleAfterVerifiedWrite()

    guard after.config.bytes == config, after.names.bytes == names else {
      return .fail("the device does not hold the files' config and names after the restore")
    }
    return .pass
  }

  // MARK: - Shared

  /// Saves what the step found on the device and logs the readings.
  private func note(_ before: DeviceSnapshot) async throws {
    try run.write("config-before.bin", before.config.bytes)
    try run.write("names-before.bin", before.names.bytes)
    for line in Bench.summary(before.status) { run.log(line) }
    await transport.record(before.status.bytes, event: "before")
  }

  private func backup(of snapshot: DeviceSnapshot) -> Backup {
    Backup(
      serial: snapshot.status.serial, date: run.now(), firmware: snapshot.status.firmware,
      config: snapshot.config, names: snapshot.names)
  }

  private func sample(_ count: Int, event: String) async throws -> [StatusReport] {
    try await transport.sample(count: count, every: Self.samplePeriod, event: event, sleep: sleep)
  }

  /// How a note starts about something that went wrong once the session
  /// had set, saved and read back a write.
  private static let verifiedWrite = "the device was written and the write was verified"

  /// The few samples a step takes after a write the session has verified.
  /// By then the device is changed and the step's verdict rests on what was
  /// read back, so sampling that stops, for an interruption too, is a note
  /// in the log and never the verdict.
  private func sampleAfterVerifiedWrite() async {
    do {
      _ = try await sample(Self.fewSamples, event: "after")
    } catch is CancellationError {
      run.log("\(Self.verifiedWrite); sampling after it was interrupted")
    } catch {
      run.log("\(Self.verifiedWrite); sampling after it stopped: \(error)")
    }
  }

  /// Runs a write with every status report of its duration recorded.
  private func recording<T: Sendable>(
    _ write: () async throws(SessionError) -> T
  ) async throws(SessionError) -> T {
    let follower = Task { await transport.follow() }
    let result: Result<T, SessionError>
    do {
      result = .success(try await write())
    } catch {
      keepReadBack(of: error)
      result = .failure(error)
    }
    follower.cancel()
    await follower.value
    return try result.get()
  }

  /// What was sent and what the device answered instead, for a read-back
  /// that differed.
  public static let expectedFile = "expected.bin"
  public static let actualFile = "actual.bin"

  /// Keeps both sides of a failed verification: the device's answer cannot
  /// be had again without another write.
  private func keepReadBack(of error: SessionError) {
    guard case .verifyFailed(let expected, let actual, let stage, _) = error else { return }
    do {
      try run.write(Self.expectedFile, expected)
      try run.write(Self.actualFile, actual)
      run.log(
        "the \(stage) read-back differed: what was sent is \(Self.expectedFile), "
          + "what the device answered is \(Self.actualFile)")
    } catch {
      run.log("the \(stage) read-back differed and cannot be kept: \(error.localizedDescription)")
    }
  }

  private static func verdict(for error: SessionError) -> Verdict {
    if case .cancelled = error {
      return .inconclusive(describe(error))
    }
    return .fail(describe(error))
  }

  /// The verdict for an error that stopped a restore of the files in
  /// `folder` before it sent anything.
  private static func restoreVerdict(for error: SessionError, files folder: URL) -> Verdict {
    if case .readFailed(let cause) = error {
      return .fail(notWritten(cause, files: folder))
    }
    return verdict(for: error)
  }

  /// A restore reads the device first, status report included, and sends
  /// nothing when that fails. What is left then is `raw`, which needs no
  /// status report.
  private static func notWritten(_ cause: any Error, files folder: URL) -> String {
    func command(_ file: String) -> String {
      "quadro-bench raw set-feature \(Bench.shellQuoted(folder.appendingPathComponent(file).path)) "
        + "--save-after 4 --raw"
    }
    return "the device could not be read (\(cause)) and was not written: a restore sends "
      + "nothing without a status report. The manual route left is "
      + "\(command("config.bin")) and then, if the names changed, \(command("names.bin"))"
  }

  /// What to say when a read failed after a restore of the files in
  /// `folder` went through: by then the session had set, saved and read
  /// back both reports, and what failed is the step's own read of the
  /// device. The command named is the one whose pass the gate of react
  /// waits for; a read that passes does not open it.
  private static func unconfirmed(_ error: SessionError, files folder: URL) -> String {
    describe(
      error,
      sent: "the restore was set, saved and read back, but the read of the device after it "
        + "failed, so the restore is not confirmed: "
        + "quadro-bench ladder restore --from \(Bench.shellQuoted(folder.path)) confirms it")
  }

  /// `namingBackup` is off where the session's backup is not the state to
  /// go back to. `sent` is what had reached the device when a call failed
  /// that sent nothing itself.
  internal static func describe(
    _ error: SessionError, namingBackup: Bool = true, sent: String = "nothing was sent"
  ) -> String {
    switch error {
    case .busy:
      return "another call on the session is still running; \(sent)"
    case .cancelled:
      return "interrupted; \(sent)"
    case .readFailed(let cause):
      return "the device could not be read: \(cause); \(sent)"
    case .deviceChanged:
      return "the device holds other settings than the caller expected; \(sent)"
    case .unreadable(let cause):
      return "the device's reports are not valid: \(Bench.describe(cause)); \(sent)"
    case .blocked(let findings):
      let codes = findings.map { "\($0.code)" }.joined(separator: ", ")
      return "the rules block this config: \(codes); \(sent)"
    case .doesNotFit(let cause):
      return "the config does not fit its fields: \(cause); \(sent)"
    case .backupFailed(let cause):
      return "the backup could not be stored: \(cause); \(sent)"
    case .notRecorded(let cause, let stage, _):
      return "the \(stage) write could not be put on record as unsaved: \(cause); \(sent)"
    case .writeFailed(is CancellationError, let stage, let backup):
      // A Ctrl-C in the wait between the set and its save.
      let stopped = "interrupted; the \(stage) was set but not saved"
      return namingBackup ? "\(stopped); the state before is backup \(backup.id)" : stopped
    case .readBackFailed(is CancellationError, let stage, let afterSave, let backup):
      // A Ctrl-C in the settle before a read-back.
      let stopped =
        "interrupted; the \(stage) was set "
        + (afterSave ? "and saved, but not read back" : "but not saved")
      return namingBackup ? "\(stopped); the state before is backup \(backup.id)" : stopped
    case .writeFailed(let cause, let stage, let backup):
      let failed = "the \(stage) write failed: \(cause)"
      return namingBackup ? "\(failed); the state before is backup \(backup.id)" : failed
    case .readBackFailed(let cause, let stage, let afterSave, let backup):
      let failed =
        "the \(stage) set was sent\(afterSave ? " and the save too" : ""), and the read-back "
        + "\(afterSave ? "after" : "before") the save failed: \(cause)"
      return namingBackup ? "\(failed); the state before is backup \(backup.id)" : failed
    case .verifyFailed(let expected, let actual, let stage, let backup):
      let held = stage == .config ? backup.config.bytes : backup.names.bytes
      // The backup is the state before the call. Reading it back after a
      // set of other bytes means the set changed nothing.
      let finding =
        actual == held && expected != held
        ? "the device ignored the \(stage) set: the read-back equals the state before"
        : "the \(stage) read-back is not what was sent, "
          + (difference(expected, actual, ("sent", "read back")) ?? "though the bytes are equal")
      return namingBackup ? "\(finding); the state before is backup \(backup.id)" : finding
    }
  }

  /// Where two reports part, as `at offset 0x19 (0x08 before, 0x07 after)`
  /// with `names` after the values; `nil` when they are equal.
  private static func difference(
    _ first: [UInt8], _ second: [UInt8], _ names: (String, String)
  ) -> String? {
    guard first.count == second.count else {
      return "in length (\(first.count) bytes \(names.0), \(second.count) \(names.1))"
    }
    guard let offset = first.indices.first(where: { first[$0] != second[$0] }) else {
      return nil
    }
    return "at offset \(Bench.hex(offset)) "
      + "(\(Bench.hex(first[offset])) \(names.0), \(Bench.hex(second[offset])) \(names.1))"
  }
}
