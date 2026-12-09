import QuadroAppCore

/// What a launch does, decided from the arguments alone. The composition
/// root carries it out and decides nothing itself.
public enum LaunchPlan: Equatable, Sendable {
  /// The line is not accepted: print `message` and exit with `exitCode`.
  case refuse(message: String, exitCode: Int32)
  /// Load the demo device and exit, without a window.
  case checkDemo
  case demo(directories: AppDirectories)
  /// A staged frame, by its id, and what to write of it.
  case scenario(String, DemoOutputs)
  /// Print the scenarios and exit, without a window.
  case listScenarios
  /// Real devices. With `readOnly` they are read and sent nothing;
  /// otherwise with the pauses of a write the line gave, if any.
  case hardware(directories: AppDirectories, readOnly: Bool, timing: WriteTimingOverrides)

  /// Whether the launch photographs, dumps or compares a staged frame.
  /// Such a window is drawn as the design has it.
  public var isCapture: Bool {
    guard case .scenario(_, let outputs) = self else { return false }
    return outputs.snapshot != nil || outputs.axDump != nil || outputs.references != nil
  }

  /// Whether the window of this launch says that its devices are
  /// simulated: the demo device, and a scenario opened for a person to
  /// use. Not hardware, not a capture of a frame, and not a launch without
  /// a window. Decided by the kind of launch, never by what the provider
  /// happens to be. A scenario can ask for it besides (`DemoScenario.marksDemo`).
  public var marksDemo: Bool {
    switch self {
    case .demo: true
    case .scenario: !isCapture
    case .hardware, .refuse, .checkDemo, .listScenarios: false
    }
  }

  /// `EX_USAGE`: the command line was used wrongly.
  public static let usageExitCode: Int32 = 64

  /// The plan for the arguments after the program's name. A line the parser
  /// refuses is refused here, whatever it holds; nothing else is consulted.
  public static func make(arguments: [String]) -> LaunchPlan {
    // Alone on the line, like the flag for hardware; with anything else it
    // is a flag the parser does not know.
    if arguments == [listFlag] { return .listScenarios }
    let options: LaunchOptions
    do {
      options = try LaunchOptions.parse(arguments)
    } catch {
      return .refuse(message: message(for: error), exitCode: usageExitCode)
    }
    if options.checkDemo { return .checkDemo }
    switch options.source {
    case .demo: return .demo(directories: .demo)
    case .scenario(let id):
      return .scenario(
        id,
        DemoOutputs(
          snapshot: options.snapshot, axDump: options.axDump,
          references: options.compareDirectory))
    case .hardware(let readOnly):
      return .hardware(directories: .standard, readOnly: readOnly, timing: options.timing)
    }
  }

  /// Lists what `--demo-state` takes, for a script that runs them all.
  public static let listFlag = "--list-scenarios"

  /// One sentence on why a line was refused.
  public static func message(for error: LaunchError) -> String {
    switch error {
    case .unknownFlag(let flag) where knownFlags.contains(flag):
      "ACM: “\(flag)” is given twice or cannot be used here."
    case .unknownFlag(let flag): "ACM: “\(flag)” is not an option."
    case .missingValue(let flag): "ACM: “\(flag)” needs a value."
    case .unknownScenario(let id): "ACM: there is no scenario “\(id)”."
    case .captureNeedsScenario:
      "ACM: “--snapshot”, “--ax-dump” and “--compare” need “--demo-state”."
    case .hardwareWithOtherFlags:
      "ACM: “--hardware” and “--hardware-read-only” must each be the only argument, but for"
        + " “--settle-ms N” and “--retry-pause-ms N” after “--hardware”."
    case .pauseTooShort(let flag):
      "ACM: “\(flag)” is under \(LaunchOptions.leastPause)\u{00A0}ms; that needs"
        + " “\(LaunchOptions.shortPausesFlag)” as well."
    }
  }

  /// The parser reports a flag it knows as unknown when it is repeated or
  /// out of place.
  private static let knownFlags: Set<String> = [
    "--demo", "--demo-state", "--snapshot", "--ax-dump", "--compare", "--check-demo",
    listFlag, LaunchOptions.settleFlag, LaunchOptions.retryPauseFlag,
    LaunchOptions.shortPausesFlag,
  ]
}
