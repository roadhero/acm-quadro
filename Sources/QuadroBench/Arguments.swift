/// A command line that cannot be run as given.
public struct UsageError: Error, Equatable, Sendable {
  public static let exitCode: Int32 = 2

  public var message: String

  public init(_ message: String) {
    self.message = message
  }
}

/// How reports reach the device.
public enum TransportChoice: String, Equatable, Sendable {
  /// `IOHIDDevice`, through the system's HID driver.
  case hid
  /// Control transfers through the vendor interface, past the HID driver;
  /// status reports still come from the HID driver.
  case usb
}

/// The options every command takes.
public struct Options: Equatable, Sendable {
  public static let defaultOut = "re/evidence/bench"

  /// The device to use; `nil` means the only one attached.
  public var serial: String?
  /// Where run folders are made, relative to the current directory.
  public var out = Options.defaultOut
  /// Skips the question about the bench assumption.
  public var assumeYes = false
  /// The wait between a set and its save in a ladder step.
  public var saveDelay: Duration = .seconds(4)
  /// Off for the sequence without it: set, wait, save, read back.
  public var verifyBeforeSave = true
  /// Runs a ladder step although the step before it has not passed.
  public var force = false
  public var transport = TransportChoice.hid
  /// The least time between a set or save and the next set, save or read.
  public var minGap: Duration = PacedTransport.defaultGap
  /// Lets `minGap` go under `PacedTransport.defaultGap`.
  public var allowShortGap = false
  /// `raw`: sends although the device's config and names could not be read
  /// and kept first.
  public var withoutBackup = false

  public init() {}
}

/// What `raw` was asked to do, before any file is read.
public enum RawRequest: Equatable, Sendable {
  case getFeature(id: UInt8, length: Int)
  case setFeature(file: String, fixCRC: Bool, saveAfter: Duration?, sendInvalid: Bool = false)
  case setOutput(bytes: [UInt8])
  case save
}

/// One step of the first-write ladder.
public enum LadderStep: Equatable, Sendable {
  /// The chart speed `ladder chart` writes; the bench device held 2000.
  public static let chartSpeed = 2100
  /// The strip brightness `ladder strip` and `ladder strip-unsaved` set, of
  /// 255.
  public static let stripBrightness = 128

  case identical
  /// Pauses in milliseconds between a set and the read after it.
  case settle(pauses: [Int], rounds: Int)
  case chart(rpm: Int)
  case persist(expectedRPM: Int)
  case react
  /// `otherDevice` writes files that are not on record as the attached
  /// device's own.
  case restore(from: String, otherDevice: Bool = false)
  /// Writes the strip's brightness, 0 to 255, and saves it.
  case strip(brightness: Int)
  /// Sets the strip's brightness and sets the original back, with no save.
  case stripUnsaved(brightness: Int)

  public var name: String {
    switch self {
    case .identical: "ladder-identical"
    case .settle: "ladder-settle"
    case .chart: "ladder-chart"
    case .persist: "ladder-persist"
    case .react: "ladder-react"
    case .restore: "ladder-restore"
    case .strip: "ladder-strip"
    case .stripUnsaved: "ladder-strip-unsaved"
    }
  }
}

public enum Command: Equatable, Sendable {
  case descriptor
  case read(expectConfig: String?, expectNames: String?)
  case log(duration: Duration?, csv: String?)
  case raw(RawRequest)
  case ladder(LadderStep)

  /// The end of the run folder's name, and `command` in `result.json`.
  public var name: String {
    switch self {
    case .descriptor: "descriptor"
    case .read: "read"
    case .log: "log"
    case .raw(.getFeature): "raw-get-feature"
    case .raw(.setFeature): "raw-set-feature"
    case .raw(.setOutput): "raw-set-output"
    case .raw(.save): "raw-save"
    case .ladder(let step): step.name
    }
  }

  /// Whether the command sends a set or a save to the device.
  public var writes: Bool {
    switch self {
    case .descriptor, .read, .log, .raw(.getFeature): false
    case .raw(.setFeature), .raw(.setOutput), .raw(.save): true
    // Persist only reads; the operator cycles the power.
    case .ladder(.persist): false
    case .ladder(.identical), .ladder(.settle), .ladder(.chart), .ladder(.react),
      .ladder(.restore), .ladder(.strip), .ladder(.stripUnsaved):
      true
    }
  }
}

public enum Invocation: Equatable, Sendable {
  case help
  case run(Command, Options)
}

/// The command line of `quadro-bench`, parsed by hand.
public enum Arguments {
  public static let usage = """
    usage: quadro-bench [options] <command>

    Options:
      --serial S       the device to use; needed when several are attached
      --out DIR        where run folders are made (default \(Options.defaultOut))
      --transport hid|usb
                       hid (default) sends reports through the system's HID
                       driver. usb sends the same reports as control
                       transfers through the vendor interface, past that
                       driver; it has not yet carried a report on the device
      --yes            do not ask about the bench assumption before a write
      --save-delay SECONDS
                       ladder: wait between a set and its save (default 4)
      --no-verify-before-save
                       ladder: do not read back before the save. The
                       sequence is then set, wait, save, read back
      --min-gap SECONDS
                       the least time between a set or save, or any exchange
                       that failed, and the next set, save or read (default
                       1); the first exchange of a run waits it too
      --allow-short-gap
                       needed for a --min-gap under 1. For one timing
                       experiment only: four sets begun within 19 ms once
                       left the device refusing every request until a
                       power cycle. ladder settle keeps its rounds 1 s apart
                       even so
      --help           print this text

    Commands:
      descriptor
          Save the HID report descriptor and the declared report sizes.
      read [--expect-config FILE] [--expect-names FILE]
          Read config, names and three status reports, validate them and
          compare them with the files.
      log [--seconds N] [--csv FILE]
          Write status reports as CSV until the time is up or Ctrl-C.
          Inconclusive when no report arrived.
      raw get-feature ID LENGTH --raw
      raw set-feature FILE [--fix-crc] [--save-after SECONDS] [--send-invalid]
                      [--without-backup] --raw
      raw set-output HEX [--without-backup] --raw
      raw save [--without-backup] --raw
          Reports sent past the session and its rules. Config and names
          are read and saved before a set; when either read fails nothing
          is sent, unless --without-backup is given. set-feature takes a file that is a valid
          config (0x03, 961 bytes) or name table (0x08, 1013 bytes) by
          length, report ID, structure and checksum, after --fix-crc if
          given; anything else is refused and nothing is sent.
          --send-invalid sends such a file as it is: only for the one
          experiment that asks whether the device refuses a malformed set.
      ladder settle [--pauses MS,MS,...] [--rounds N]
          Measure how soon after a set the device answers a read. For each
          pause, longest first (default 1000,200,50 ms), N times (default
          3): set the config the device holds, unchanged; wait the pause;
          read once; wait the gap, at least 1 s; read again. Ends at the
          first read after a pause that is refused: a shorter pause is
          tried only when the longer one was answered in every round.
          Passes with the least such pause in log.txt and settle.csv;
          inconclusive when none was answered. Sends nothing when the
          first read of the device fails. Fails at a set that fails, at
          a read answered with other bytes than were set (the file is
          named), and at a read a gap later that is not answered with
          the same bytes. Nothing is saved. Needs no earlier step.
      ladder identical
          Write back the config and names the device holds.
      ladder chart [--rpm N]
          Set fan 1's chart speed (default \(LadderStep.chartSpeed)) and check that nothing else
          changed. When the device already holds that speed, the step
          passes again after an earlier pass and sends nothing; without
          one it is inconclusive: give another speed.
      ladder persist [--rpm N]
          Check that the chart speed survives a power cycle. A device
          that does not answer yet is read again, up to 5 times. When the
          power was cycled before the step was started, it passes without
          asking again: the device must hold the config the latest
          passing ladder chart stored, and its power-cycle counter must
          be one more than at the end of that run.
      ladder react
          Run fan 1 on a 50 % and a 100 % preset for 30 s each, compare power
          and speed, then put the device back. What the device held at the
          start is kept in the run folder's original/. Putting back is
          tried up to 3 times while the device cannot be read, and once
          when it is disconnected: connect it again and run ladder
          restore --from that original/.
      ladder restore --from DIR [--other-device]
          Write back config.bin and names.bin of DIR: a read's run folder,
          the original/ of a react run, or a folder of the backup store.
          Refused when DIR's result.json or info.json names another serial
          than the device attached, or DIR records none; --other-device
          writes the files all the same.
      ladder strip [--brightness N]
          Set the strip's brightness (0 to 255, default \(LadderStep.stripBrightness)), save it and
          check that nothing else changed. Inconclusive, with nothing
          sent, when the device already holds that brightness.
      ladder strip-unsaved [--brightness N]
          Find out whether the LEDs change before a save: set the strip's
          brightness, read it back, ask what the strip shows, then set
          back the config read at the start and read that back. No save
          is sent. What the device held at the start is kept in the run
          folder's original/ before the first set. When the set back
          fails, nothing more is sent: the device stored nothing new, and
          ladder restore --from that original/ writes it back.
      A ladder step runs only after the step before it passed for this
      device (read, identical, chart, persist, react), and strip and
      strip-unsaved only after identical passed. react does not run
      after a react that could not put the device back. identical,
      chart, react, strip and strip-unsaved do not run after a
      strip-unsaved that ended without setting back what the device
      held (NOT PUT BACK, PUT BACK FAILED). Both hold until a ladder
      restore has passed. --force overrides all three. react never runs
      while fan 1 is already on a power preset: restore the device
      first.

    Every get, set and output report is kept in the run folder with its
    bytes. A run folder that cannot be written (a full disk) stops any command
    at its first set, ladder restore included: free the space, or send the
    files with raw set-feature.

    Ctrl-C, SIGTERM and SIGHUP (a closed terminal window) end the command
    with a result on record; ladder react puts the device back first.
    ladder identical, chart and restore still pass, with exit status 0,
    when the signal comes after their write was read back: only the
    samples after it are missing.

    Exit status: 0 pass, 1 fail, 2 usage, 3 inconclusive.
    """

  private static let help: Set<String> = ["--help", "-h"]
  private static let valueFlags: Set<String> = [
    "--serial", "--out", "--transport", "--expect-config", "--expect-names", "--seconds", "--csv",
    "--save-after", "--save-delay", "--rpm", "--from", "--min-gap", "--pauses", "--rounds",
    "--brightness",
  ]
  private static let switchFlags: Set<String> = [
    "--yes", "--raw", "--fix-crc", "--no-verify-before-save", "--force", "--send-invalid", "--other-device", "--allow-short-gap", "--without-backup",
  ]
  private static let globalFlags: Set<String> = [
    "--serial", "--out", "--transport", "--yes", "--save-delay", "--no-verify-before-save",
    "--min-gap", "--allow-short-gap",
  ]

  /// The command line split into flags and the words between them.
  private struct Scan {
    var values: [String: String] = [:]
    var switches: Set<String> = []
    var positionals: [String] = []

    var flags: Set<String> { switches.union(values.keys) }
  }

  /// A command and the flags it takes besides the global ones.
  private struct Parsed {
    var command: Command
    /// As the person typed it, for messages.
    var label: String
    var flags: Set<String>
  }

  public static func parse(_ arguments: [String]) throws(UsageError) -> Invocation {
    if arguments.contains(where: help.contains) { return .help }

    let scan = try scan(arguments)
    guard let name = scan.positionals.first else {
      throw UsageError("no command given")
    }
    let rest = Array(scan.positionals.dropFirst())
    let parsed = try command(name, rest, scan)

    let allowed = globalFlags.union(parsed.flags)
    if let stray = scan.flags.subtracting(allowed).sorted().first {
      throw UsageError("\(stray) does not apply to \(parsed.label)")
    }
    return .run(parsed.command, try options(scan))
  }

  private static func scan(_ arguments: [String]) throws(UsageError) -> Scan {
    var scan = Scan()
    var index = 0
    while index < arguments.count {
      let token = arguments[index]
      index += 1
      if valueFlags.contains(token) {
        guard index < arguments.count else {
          throw UsageError("\(token) needs a value")
        }
        guard scan.values[token] == nil else {
          throw UsageError("\(token) given twice")
        }
        scan.values[token] = arguments[index]
        index += 1
      } else if switchFlags.contains(token) {
        scan.switches.insert(token)
      } else if token.hasPrefix("-") {
        throw UsageError("unknown option \(token)")
      } else {
        scan.positionals.append(token)
      }
    }
    return scan
  }

  private static func options(_ scan: Scan) throws(UsageError) -> Options {
    var options = Options()
    options.serial = scan.values["--serial"]
    options.out = scan.values["--out"] ?? Options.defaultOut
    options.assumeYes = scan.switches.contains("--yes")
    if let delay = scan.values["--save-delay"] {
      options.saveDelay = try seconds(delay, flag: "--save-delay")
    }
    options.verifyBeforeSave = !scan.switches.contains("--no-verify-before-save")
    options.allowShortGap = scan.switches.contains("--allow-short-gap")
    options.withoutBackup = scan.switches.contains("--without-backup")
    if let gap = scan.values["--min-gap"] {
      options.minGap = try seconds(gap, flag: "--min-gap")
      guard options.minGap >= PacedTransport.defaultGap || options.allowShortGap else {
        throw UsageError(
          "--min-gap \(gap) is under 1 s. Four sets begun within 19 ms have left the "
            + "device refusing every control request until a power cycle. If the experiment "
            + "needs it, repeat the command with --allow-short-gap")
      }
    }
    options.force = scan.switches.contains("--force")
    if let name = scan.values["--transport"] {
      guard let transport = TransportChoice(rawValue: name) else {
        throw UsageError("--transport takes hid or usb")
      }
      options.transport = transport
    }
    return options
  }

  private static func command(
    _ name: String, _ rest: [String], _ scan: Scan
  ) throws(UsageError) -> Parsed {
    switch name {
    case "descriptor":
      try expectNoArguments(name, rest)
      return Parsed(command: .descriptor, label: name, flags: [])
    case "read":
      try expectNoArguments(name, rest)
      return Parsed(
        command: .read(
          expectConfig: scan.values["--expect-config"], expectNames: scan.values["--expect-names"]),
        label: name, flags: ["--expect-config", "--expect-names"])
    case "log":
      try expectNoArguments(name, rest)
      return Parsed(
        command: .log(
          duration: try scan.values["--seconds"].map { text throws(UsageError) in
            try seconds(text, flag: "--seconds")
          },
          csv: scan.values["--csv"]),
        label: name, flags: ["--seconds", "--csv"])
    case "raw":
      return try raw(rest, scan)
    case "ladder":
      return try ladder(rest, scan)
    default:
      throw UsageError("unknown command \(name)")
    }
  }

  private static func raw(_ rest: [String], _ scan: Scan) throws(UsageError) -> Parsed {
    guard scan.switches.contains("--raw") else {
      throw UsageError(
        "raw sends reports no rule has checked: repeat the command with the literal flag --raw")
    }
    guard let operation = rest.first else {
      throw UsageError("raw needs an operation")
    }
    let arguments = Array(rest.dropFirst())
    let label = "raw \(operation)"

    switch operation {
    case "get-feature":
      guard arguments.count == 2 else {
        throw UsageError("get-feature takes ID LENGTH")
      }
      return Parsed(
        command: .raw(
          .getFeature(id: try reportID(arguments[0]), length: try reportLength(arguments[1]))),
        label: label, flags: ["--raw"])
    case "set-feature":
      guard arguments.count == 1 else {
        throw UsageError("set-feature takes FILE")
      }
      return Parsed(
        command: .raw(
          .setFeature(
            file: arguments[0], fixCRC: scan.switches.contains("--fix-crc"),
            saveAfter: try scan.values["--save-after"].map { text throws(UsageError) in
              try seconds(text, flag: "--save-after")
            },
            sendInvalid: scan.switches.contains("--send-invalid"))),
        label: label,
        flags: ["--raw", "--fix-crc", "--save-after", "--send-invalid", "--without-backup"])
    case "set-output":
      guard arguments.count == 1 else {
        throw UsageError("set-output takes HEX")
      }
      return Parsed(
        command: .raw(.setOutput(bytes: try hexBytes(arguments[0]))), label: label,
        flags: ["--raw", "--without-backup"])
    case "save":
      try expectNoArguments(label, arguments)
      return Parsed(command: .raw(.save), label: label, flags: ["--raw", "--without-backup"])
    default:
      throw UsageError("unknown raw operation \(operation)")
    }
  }

  private static func ladder(_ rest: [String], _ scan: Scan) throws(UsageError) -> Parsed {
    guard let name = rest.first else {
      throw UsageError("ladder needs a step")
    }
    let label = "ladder \(name)"
    let step: LadderStep
    var flags: Set<String> = ["--force"]

    switch name {
    case "identical":
      step = .identical
    case "settle":
      step = .settle(pauses: try settlePauses(scan), rounds: try settleRounds(scan))
      flags.formUnion(["--pauses", "--rounds"])
    case "chart":
      step = .chart(rpm: try chartSpeed(scan))
      flags.insert("--rpm")
    case "persist":
      step = .persist(expectedRPM: try chartSpeed(scan))
      flags.insert("--rpm")
    case "react":
      step = .react
    case "restore":
      guard let folder = scan.values["--from"] else {
        throw UsageError("ladder restore needs --from DIR")
      }
      step = .restore(from: folder, otherDevice: scan.switches.contains("--other-device"))
      flags.formUnion(["--from", "--other-device"])
    case "strip":
      step = .strip(brightness: try stripBrightness(scan))
      flags.insert("--brightness")
    case "strip-unsaved":
      step = .stripUnsaved(brightness: try stripBrightness(scan))
      flags.insert("--brightness")
    default:
      throw UsageError("unknown ladder step \(name)")
    }
    try expectNoArguments(label, Array(rest.dropFirst()))
    return Parsed(command: .ladder(step), label: label, flags: flags)
  }

  private static func expectNoArguments(_ label: String, _ rest: [String]) throws(UsageError) {
    guard rest.isEmpty else {
      throw UsageError("\(label) takes no arguments")
    }
  }

  // MARK: - Values

  /// Seconds with an optional fraction, to the millisecond.
  private static func seconds(_ text: String, flag: String) throws(UsageError) -> Duration {
    guard let value = Double(text), value.isFinite, (0...86_400).contains(value) else {
      throw UsageError("\(flag) is not a number of seconds: \(text)")
    }
    return .milliseconds(Int64((value * 1000).rounded()))
  }

  /// `--pauses`, whole milliseconds separated by commas, or the default
  /// list, longest first. At most a minute each, and at most 16 of them.
  private static func settlePauses(_ scan: Scan) throws(UsageError) -> [Int] {
    guard let text = scan.values["--pauses"] else {
      return Ladder.settlePauses.map { Int(Bench.milliseconds($0)) }
    }
    let parts = text.split(separator: ",", omittingEmptySubsequences: false)
    let pauses = parts.compactMap { Int($0) }.filter { (0...60_000).contains($0) }
    guard pauses.count == parts.count, (1...16).contains(pauses.count) else {
      throw UsageError(
        "--pauses takes 1 to 16 whole milliseconds from 0 to 60000, separated by commas: \(text)")
    }
    // The order they are tried in: a shorter pause only after a longer one.
    return pauses.sorted(by: >)
  }

  /// `--rounds`, or the default. Each round is one more set.
  private static func settleRounds(_ scan: Scan) throws(UsageError) -> Int {
    guard let text = scan.values["--rounds"] else { return Ladder.settleRounds }
    guard let rounds = Int(text), (1...20).contains(rounds) else {
      throw UsageError("--rounds takes a number from 1 to 20: \(text)")
    }
    return rounds
  }

  /// `--rpm`, or the speed the ladder writes. The field is 16 bits wide.
  private static func chartSpeed(_ scan: Scan) throws(UsageError) -> Int {
    guard let text = scan.values["--rpm"] else { return LadderStep.chartSpeed }
    guard let speed = UInt16(text) else {
      throw UsageError("--rpm is not a speed: \(text)")
    }
    return Int(speed)
  }

  /// `--brightness`, or the brightness the strip steps set. The field is
  /// one byte.
  private static func stripBrightness(_ scan: Scan) throws(UsageError) -> Int {
    guard let text = scan.values["--brightness"] else { return LadderStep.stripBrightness }
    guard let brightness = UInt8(text) else {
      throw UsageError("--brightness is not 0 to 255: \(text)")
    }
    return Int(brightness)
  }

  /// Decimal, or hex with a `0x` prefix.
  private static func reportID(_ text: String) throws(UsageError) -> UInt8 {
    let id = text.hasPrefix("0x") ? UInt8(text.dropFirst(2), radix: 16) : UInt8(text)
    guard let id else {
      throw UsageError("not a report ID: \(text)")
    }
    return id
  }

  private static func reportLength(_ text: String) throws(UsageError) -> Int {
    // wLength of a control transfer is 16 bits.
    guard let length = Int(text), (1...65_535).contains(length) else {
      throw UsageError("not a report length: \(text)")
    }
    return length
  }

  private static func hexBytes(_ text: String) throws(UsageError) -> [UInt8] {
    let digits = Array(text)
    guard !digits.isEmpty, digits.count.isMultiple(of: 2) else {
      throw UsageError("not whole hex bytes: \(text)")
    }
    var bytes: [UInt8] = []
    for start in stride(from: 0, to: digits.count, by: 2) {
      guard let high = digits[start].hexDigitValue, let low = digits[start + 1].hexDigitValue
      else {
        throw UsageError("not whole hex bytes: \(text)")
      }
      bytes.append(UInt8(high << 4 | low))
    }
    return bytes
  }
}
