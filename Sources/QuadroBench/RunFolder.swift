import Foundation

/// How a bench command ended.
public enum Verdict: Equatable, Sendable, CustomStringConvertible {
  case pass
  case fail(String)
  /// The run proved nothing either way: repeat it.
  case inconclusive(String)

  public var exitCode: Int32 {
    switch self {
    case .pass: 0
    case .fail: 1
    case .inconclusive: 3
    }
  }

  /// The word stored in `result.json`.
  public var name: String {
    switch self {
    case .pass: "pass"
    case .fail: "fail"
    case .inconclusive: "inconclusive"
    }
  }

  public var reason: String? {
    switch self {
    case .pass: nil
    case .fail(let reason), .inconclusive(let reason): reason
    }
  }

  public var description: String {
    reason.map { "\(name): \($0)" } ?? name
  }
}

/// The content of a run folder's `result.json`.
public struct RunResult: Codable, Equatable, Sendable {
  public var command: String
  public var serial: String
  public var verdict: String
  public var reason: String?

  public init(command: String, serial: String, verdict: String, reason: String?) {
    self.command = command
    self.serial = serial
    self.verdict = verdict
    self.reason = reason
  }
}

/// The folder one bench command writes its evidence to:
/// `<root>/<yyyyMMdd'T'HHmmss'Z'>-<command>/`.
public struct RunFolder: Sendable {
  public static let resultFile = "result.json"
  public static let logFile = "log.txt"

  public let url: URL
  public let command: String
  public let serial: String
  /// The clock of the run: log lines and CSV rows take their time from it.
  public let now: @Sendable () -> Date
  private let echo: @Sendable (String) -> Void

  private static let stampStyle = Date.ISO8601FormatStyle(
    dateSeparator: .omitted,
    dateTimeSeparator: .standard,
    timeSeparator: .omitted,
    timeZoneSeparator: .omitted,
    includingFractionalSeconds: false,
    timeZone: .gmt
  )
  internal static let timeStyle = Date.ISO8601FormatStyle(
    includingFractionalSeconds: true, timeZone: .gmt)

  /// Creates the folder, named from `now()`. A second run of the same
  /// command in the same second gets `-2` appended, and so on, which keeps
  /// the names in the order the runs were made.
  public init(
    root: URL, command: String, serial: String, now: @escaping @Sendable () -> Date,
    echo: @escaping @Sendable (String) -> Void = { print($0) }
  ) throws {
    let name = "\(now().formatted(Self.stampStyle))-\(command)"
    var url = root.appendingPathComponent(name, isDirectory: true)
    var attempt = 2
    while FileManager.default.fileExists(atPath: url.path) {
      url = root.appendingPathComponent("\(name)-\(attempt)", isDirectory: true)
      attempt += 1
    }
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

    self.url = url
    self.command = command
    self.serial = serial
    self.now = now
    self.echo = echo
  }

  /// The folder the run folders of one bench day share.
  public var root: URL { url.deletingLastPathComponent() }

  public func write(_ name: String, _ bytes: [UInt8]) throws {
    try Data(bytes).write(to: url.appendingPathComponent(name))
  }

  public func append(_ name: String, _ bytes: [UInt8]) throws {
    try Self.append(to: url.appendingPathComponent(name), bytes)
  }

  /// Adds `bytes` to the end of the file, creating it if needed. Opened for
  /// appending, so two tasks writing lines to one file cannot overwrite
  /// each other.
  internal static func append(to file: URL, _ bytes: [UInt8]) throws {
    let descriptor = open(file.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
    guard descriptor >= 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    try handle.write(contentsOf: Data(bytes))
    try handle.close()
  }

  /// Prints `line` with a UTC time in front and adds it to `log.txt`.
  public func log(_ line: String) {
    let stamped = "\(now().formatted(Self.timeStyle)) \(line)"
    echo(stamped)
    do {
      try append(Self.logFile, Array("\(stamped)\n".utf8))
    } catch {
      // The line is on standard output; the run goes on without the file.
      FileHandle.standardError.write(Data("quadro-bench: cannot write log.txt: \(error)\n".utf8))
    }
  }

  public func finish(_ verdict: Verdict) throws {
    let result = RunResult(
      command: command, serial: serial, verdict: verdict.name, reason: verdict.reason)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(result).write(
      to: url.appendingPathComponent(Self.resultFile), options: .atomic)
  }

  /// Runs a command's work and records how it ended. An error the work did
  /// not turn into a verdict itself is the reason the run failed. A result
  /// that cannot be written is added to the verdict and never replaces it:
  /// what the work found, a device left on a test preset above all, is what
  /// the operator must see.
  public func conclude(_ work: () async throws -> Verdict) async -> Verdict {
    let verdict: Verdict
    do {
      verdict = try await work()
    } catch is CancellationError {
      verdict = .inconclusive("interrupted")
    } catch {
      // The boundary of a command: whatever stopped it goes on record.
      verdict = .fail("\(error)")
    }
    log("verdict: \(verdict)")
    do {
      try finish(verdict)
      return verdict
    } catch {
      let problem = "the run folder could not be written: \(error.localizedDescription)"
      let unrecorded: Verdict =
        switch verdict {
        // Without a result on record the run cannot count as passed.
        case .pass: .fail("the run passed, but \(problem)")
        case .fail(let reason): .fail("\(reason); \(problem)")
        case .inconclusive(let reason): .inconclusive("\(reason); \(problem)")
        }
      // `log` still reaches standard output.
      log("verdict: \(unrecorded)")
      return unrecorded
    }
  }
}
