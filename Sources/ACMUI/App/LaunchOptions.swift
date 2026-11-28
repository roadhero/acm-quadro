import Foundation
import QuadroAppCore

/// What the command line asks for: the device source and the capture outputs.
public struct LaunchOptions: Equatable, Sendable {
  /// Where the devices come from.
  public enum Source: Equatable, Sendable {
    case demo
    case scenario(String)
    /// Real devices; with `readOnly`, behind transports that refuse every
    /// set and save.
    case hardware(readOnly: Bool)
  }

  public var source: Source
  public var snapshot: URL?
  public var axDump: URL?
  public var compareDirectory: URL?
  /// `--check-demo`: load the demo reports, run one write and one restore
  /// on the simulated device, exit 0 or 1, no window.
  public var checkDemo: Bool
  /// `--settle-ms` and `--retry-pause-ms`: only with real hardware.
  public var timing = WriteTimingOverrides()

  public init(
    source: Source = .demo, snapshot: URL? = nil, axDump: URL? = nil,
    compareDirectory: URL? = nil, checkDemo: Bool = false
  ) {
    self.source = source
    self.snapshot = snapshot
    self.axDump = axDump
    self.compareDirectory = compareDirectory
    self.checkDemo = checkDemo
  }

  private static let hardwareFlag = "--hardware"
  private static let readOnlyHardwareFlag = "--hardware-read-only"
  /// The pauses of a write, in milliseconds, for a session on real
  /// hardware that measures them.
  static let settleFlag = "--settle-ms"
  static let retryPauseFlag = "--retry-pause-ms"
  /// Lets the two go under `leastPause`.
  static let shortPausesFlag = "--allow-short-pauses"
  /// The least pause taken without `--allow-short-pauses`: a read 2 ms
  /// after a set was refused on a device, and a set straight after refused
  /// reads left it refusing everything.
  static let leastPause = 1000
  /// More than a write should ever wait: a typing slip, not a pause.
  private static let longestPause = 60_000

  /// Reads the arguments after the program's name.
  ///
  /// With no flags the source is the demo device. Real hardware is the
  /// source only when `--hardware` or `--hardware-read-only` is the one and
  /// only argument, so no combination that stages, captures or checks can
  /// reach a device; a line that holds either flag beside anything else,
  /// the other one included, is refused for that before anything else
  /// about it is looked at. The one exception is what a bench session
  /// sets: after `--hardware`, and only there, `--settle-ms N` and
  /// `--retry-pause-ms N`, each once, whole milliseconds of at least 1000
  /// unless `--allow-short-pauses` is given too. A read-only session
  /// writes nothing and takes none of them.
  ///
  /// A flag is given once. `-NS… value` and `-Apple… value` are settings for
  /// the system's defaults and are skipped with their value; any other word
  /// with one dash is a typo.
  public static func parse(_ arguments: [String]) throws(LaunchError) -> LaunchOptions {
    if arguments.contains(hardwareFlag) || arguments.contains(readOnlyHardwareFlag) {
      if arguments == [readOnlyHardwareFlag] {
        return LaunchOptions(source: .hardware(readOnly: true))
      }
      guard arguments.first == hardwareFlag else { throw .hardwareWithOtherFlags }
      var options = LaunchOptions(source: .hardware(readOnly: false))
      options.timing = try timing(Array(arguments.dropFirst()))
      return options
    }

    var options = LaunchOptions()
    var seen: Set<String> = []
    var rest = arguments[...]

    func value(of flag: String) throws(LaunchError) -> String {
      guard let value = rest.first, !value.isEmpty, !value.hasPrefix("--") else {
        throw .missingValue(flag)
      }
      rest.removeFirst()
      return value
    }

    while let flag = rest.popFirst() {
      if flag.hasPrefix("--") {
        guard seen.insert(flag).inserted else { throw .unknownFlag(flag) }
      }
      switch flag {
      case "--demo":
        // The default source; a scenario named beside it stays.
        break
      case "--demo-state":
        options.source = .scenario(try value(of: flag))
      case "--snapshot":
        options.snapshot = URL(fileURLWithPath: try value(of: flag), isDirectory: false)
      case "--ax-dump":
        options.axDump = URL(fileURLWithPath: try value(of: flag), isDirectory: false)
      case "--compare":
        options.compareDirectory = URL(fileURLWithPath: try value(of: flag), isDirectory: true)
      case "--check-demo":
        options.checkDemo = true
      default:
        guard systemDefaultPrefixes.contains(where: flag.hasPrefix) else {
          throw .unknownFlag(flag)
        }
        _ = try value(of: flag)
      }
    }

    let capturesAScenario =
      options.snapshot != nil || options.axDump != nil || options.compareDirectory != nil
    if options.checkDemo, capturesAScenario || options.source != .demo {
      // The check opens no window, so there is nothing to stage or capture.
      throw .unknownFlag("--check-demo")
    }
    if capturesAScenario, case .demo = options.source {
      throw .captureNeedsScenario
    }
    return options
  }

  /// The pauses given after a hardware flag. Anything else there, a flag
  /// given twice and a value that is no whole number of milliseconds make
  /// the line one that holds a hardware flag beside something else.
  private static func timing(_ rest: [String]) throws(LaunchError) -> WriteTimingOverrides {
    var pauses: [String: Int] = [:]
    var allowsShort = false
    var index = rest.startIndex
    while index < rest.endIndex {
      let flag = rest[index]
      index += 1
      switch flag {
      case shortPausesFlag where !allowsShort:
        allowsShort = true
      case settleFlag where pauses[flag] == nil, retryPauseFlag where pauses[flag] == nil:
        guard index < rest.endIndex, rest[index].utf8.allSatisfy({ (48...57).contains($0) }),
          let value = Int(rest[index]), value <= longestPause
        else { throw .hardwareWithOtherFlags }
        pauses[flag] = value
        index += 1
      default:
        throw .hardwareWithOtherFlags
      }
    }
    // The flag that lifts the floor is for a pause that needs it lifted.
    guard !allowsShort || !pauses.isEmpty else { throw .hardwareWithOtherFlags }
    for flag in [settleFlag, retryPauseFlag] {
      if let value = pauses[flag], value < leastPause, !allowsShort { throw .pauseTooShort(flag) }
    }
    return WriteTimingOverrides(
      settleTime: pauses[settleFlag].map { .milliseconds($0) },
      readRetryPause: pauses[retryPauseFlag].map { .milliseconds($0) })
  }

  /// The names AppKit and the system read from the command line themselves.
  private static let systemDefaultPrefixes = ["-NS", "-Apple"]
}
