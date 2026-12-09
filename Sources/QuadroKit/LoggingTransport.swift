import Foundation

/// The record of what one device was sent and what it answered: a folder
/// with a numbered file of bytes for each exchange and one line for each in
/// `log.txt`. Nothing is created until the first exchange.
///
/// `0007-get-03.bin` holds what the device answered to a read of report
/// 0x03, `0008-set-03.bin` and `0009-out-02.bin` what it was sent, and
/// `0010-status-01.bin` the first status report of a subscription. A read
/// that failed has its number and its line and no file.
public actor ExchangeLog {
  public static let logFile = "log.txt"

  /// The file of exchange `number`: `kind` is `get`, `set`, `out` or `status`.
  public static func exchangeFile(_ number: Int, _ kind: String, id: UInt8) -> String {
    func padded(_ text: String, to count: Int) -> String {
      String(repeating: "0", count: max(0, count - text.count)) + text
    }
    return "\(padded(String(number), to: 4))-\(kind)-\(padded(String(id, radix: 16), to: 2)).bin"
  }

  public nonisolated let directory: URL
  private let now: @Sendable () -> Date
  private var exchanges = 0

  public init(directory: URL, now: @escaping @Sendable () -> Date = Date.init) {
    self.directory = directory
    self.now = now
  }

  /// The number of the next exchange.
  func next() -> Int {
    exchanges += 1
    return exchanges
  }

  func time() -> Date { now() }

  /// Keeps `bytes` as `file`.
  func write(_ file: String, _ bytes: [UInt8]) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(bytes).write(to: directory.appendingPathComponent(file, isDirectory: false))
  }

  /// Appends one line, with the time it was written.
  func line(_ text: String) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent(Self.logFile, isDirectory: false)
    let stamp = ISO8601DateFormatter.string(
      from: now(), timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
    let data = Data("\(stamp) \(text)\n".utf8)
    guard FileManager.default.fileExists(atPath: file.path) else {
      return try data.write(to: file)
    }
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: data)
  }

  /// How an exchange that began at `began` ended.
  func outcome(_ error: (any Error)?, since began: Date) -> String {
    let took = String(format: "%.2f", now().timeIntervalSince(began) * 1000)
    return (error.map { "failed: \($0)" } ?? "ok") + " in \(took) ms"
  }
}

/// Why a set was not sent: its bytes could not be kept in the record of
/// exchanges first. Nothing reached the device, which a session takes into
/// account: the report is not counted as unsaved.
public struct ExchangeNotLogged: Error, Equatable, Sendable {
  public init() {}
}

/// Stands between the app and a device: passes every call through and keeps
/// each exchange in an `ExchangeLog`.
///
/// A record that cannot be written does not stop a read. It stops a set of
/// a feature report before anything is sent: a write that leaves no record
/// does not start. A save is sent all the same, since the set before it is
/// already out and a device left without its save is worse off than a
/// record with a gap.
public struct LoggingTransport: QuadroTransport {
  /// What a set throws when its bytes could not be kept first.
  public static let notLogged = ExchangeNotLogged()

  private let transport: any QuadroTransport
  private let log: ExchangeLog

  public init(_ transport: any QuadroTransport, log: ExchangeLog) {
    self.transport = transport
    self.log = log
  }

  public func getFeatureReport(id: UInt8, length: Int) async throws -> [UInt8] {
    let number = await log.next()
    let file = ExchangeLog.exchangeFile(number, "get", id: id)
    let asked = "exchange \(number): GET feature \(Self.hex(id)), asked for \(length) bytes"
    let began = await log.time()
    let reply: [UInt8]
    do {
      reply = try await transport.getFeatureReport(id: id, length: length)
    } catch {
      try? await log.line("\(asked) -> \(await log.outcome(error, since: began))")
      throw error
    }
    // The read happened and its caller gets the bytes, kept or not.
    try? await log.write(file, reply)
    try? await log.line(
      "\(asked), returned \(reply.count) (\(file)) -> \(await log.outcome(nil, since: began))")
    return reply
  }

  public func setFeatureReport(_ bytes: [UInt8]) async throws {
    try await send(bytes, kind: "set", name: "SET feature", mustBeKept: true) {
      try await transport.setFeatureReport(bytes)
    }
  }

  public func setOutputReport(_ bytes: [UInt8]) async throws {
    try await send(bytes, kind: "out", name: "SET output", mustBeKept: false) {
      try await transport.setOutputReport(bytes)
    }
  }

  public func statusReports() async -> AsyncThrowingStream<[UInt8], any Error> {
    let number = await log.next()
    try? await log.line("exchange \(number): status reports subscribed")
    let reports = await transport.statusReports()
    let (stream, continuation) = AsyncThrowingStream.makeStream(
      of: [UInt8].self, throwing: (any Error).self, bufferingPolicy: .bufferingNewest(1))
    let forwarding = Task { [log] in
      var isFirst = true
      do {
        for try await report in reports {
          if isFirst {
            // One report of each subscription: they come every second.
            isFirst = false
            let file = ExchangeLog.exchangeFile(number, "status", id: report.first ?? 0)
            try? await log.write(file, report)
          }
          continuation.yield(report)
        }
        continuation.finish()
      } catch {
        continuation.finish(throwing: error)
      }
    }
    continuation.onTermination = { _ in forwarding.cancel() }
    return stream
  }

  /// Keeps `bytes`, then sends them.
  private func send(
    _ bytes: [UInt8], kind: String, name: String, mustBeKept: Bool,
    _ transfer: () async throws -> Void
  ) async throws {
    let number = await log.next()
    let id = bytes.first ?? 0
    let file = ExchangeLog.exchangeFile(number, kind, id: id)
    let what = "exchange \(number): \(name) \(Self.hex(id)), \(bytes.count) bytes (\(file))"
    do {
      try await log.write(file, bytes)
      try await log.line("\(what) -> sending")
    } catch {
      if mustBeKept { throw Self.notLogged }
    }
    let began = await log.time()
    do {
      try await transfer()
    } catch {
      try? await log.line("\(what) -> \(await log.outcome(error, since: began))")
      throw error
    }
    try? await log.line("\(what) -> \(await log.outcome(nil, since: began))")
  }

  private static func hex(_ value: UInt8) -> String {
    "0x" + String(repeating: "0", count: value < 16 ? 1 : 0) + String(value, radix: 16)
  }
}

/// The devices of another provider, each behind a `LoggingTransport` that
/// writes to `<directory>/<serial>/`. A device that comes back goes on in
/// the folder, and with the numbers, it had.
public actor LoggingDeviceProvider: QuadroDeviceProvider {
  private let provider: any QuadroDeviceProvider
  private let directory: URL
  private let now: @Sendable () -> Date
  private var logs: [String: ExchangeLog] = [:]

  public init(
    _ provider: any QuadroDeviceProvider, directory: URL,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.provider = provider
    self.directory = directory
    self.now = now
  }

  public func attachedDevices() async -> AsyncStream<[AttachedDevice]> {
    let lists = await provider.attachedDevices()
    let (stream, continuation) = AsyncStream.makeStream(
      of: [AttachedDevice].self, bufferingPolicy: .bufferingNewest(1))
    let forwarding = Task {
      for await devices in lists {
        continuation.yield(devices.map(logged))
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in forwarding.cancel() }
    return stream
  }

  private func logged(_ device: AttachedDevice) -> AttachedDevice {
    // The serial becomes a folder name, and the system can list any string.
    let isPlain = !device.id.isEmpty && device.id.utf8.allSatisfy { byte in
      byte == UInt8(ascii: "-") || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }
    let folder = isPlain ? device.id : "unnamed"
    let log =
      logs[folder]
      ?? ExchangeLog(
        directory: directory.appendingPathComponent(folder, isDirectory: true), now: now)
    logs[folder] = log
    return AttachedDevice(
      id: device.id, transport: LoggingTransport(device.transport, log: log),
      attachment: device.attachment)
  }
}
