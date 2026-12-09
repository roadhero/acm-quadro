import Foundation
import QuadroKit

/// Stands between a command and the device: passes every call through,
/// keeps each exchange in the run folder, and keeps the status CSV with a
/// marker row for each set and save that reached the device.
///
/// An exchange is a get, a set or an output report. Each gets a number, a
/// line in `log.txt` (what was asked, the length, how it ended, how long it
/// took) and a file with its bytes: `0007-get-03.bin` holds what the device
/// answered, `0008-set-03.bin` and `0009-out-02.bin` what it was sent. A
/// read that failed has no bytes to keep, so it has its number and its log
/// line and no file; a set that failed keeps the bytes it tried to send.
public actor RecordingTransport: QuadroTransport {
  public static let csvFile = "status.csv"
  /// The event of a set of the config that was begun and threw: it was
  /// not answered, and may have reached the device all the same.
  public static let unansweredSet = "set-unanswered"

  /// The file of exchange `number`: `kind` is `get`, `set` or `out`.
  public static func exchangeFile(_ number: Int, _ kind: String, id: UInt8) -> String {
    func padded(_ text: String, to count: Int) -> String {
      String(repeating: "0", count: max(0, count - text.count)) + text
    }
    return "\(padded(String(number), to: 4))-\(kind)-\(padded(String(id, radix: 16), to: 2)).bin"
  }

  /// Something the bench did, with the time it was done.
  public struct Event: Equatable, Sendable {
    public var name: String
    public var at: Date
  }

  private var base: any QuadroTransport
  private let run: RunFolder
  private let start: Date
  /// The `IOReturn` of the transfer the device's transport made last, where
  /// the transport keeps one.
  private let lastIOReturn: (@Sendable () async -> Int32?)?
  private var wroteHeader = false
  private var exchanges = 0
  /// The file of the last read that was answered; `nil` before the first.
  public private(set) var lastReplyFile: String?
  /// Whether a set or an output report has been handed to the device.
  private var hasSent = false

  /// Every valid status report recorded, oldest first.
  public private(set) var samples: [StatusSample] = []
  /// The markers written, oldest first.
  public private(set) var events: [Event] = []

  public init(
    _ base: any QuadroTransport, run: RunFolder,
    lastIOReturn: (@Sendable () async -> Int32?)? = nil
  ) {
    self.base = base
    self.run = run
    self.start = run.now()
    self.lastIOReturn = lastIOReturn
  }

  /// Goes on with `device` in place of the one given at the start: the
  /// device that came back from a power cycle. Numbers, files and markers
  /// carry on.
  public func replaceDevice(with device: any QuadroTransport) {
    base = device
    run.log("from here on the exchanges are with the device that came back")
  }

  // MARK: - QuadroTransport

  public func getFeatureReport(id: UInt8, length: Int) async throws -> [UInt8] {
    exchanges += 1
    let file = Self.exchangeFile(exchanges, "get", id: id)
    let asked = "exchange \(exchanges): GET feature \(Bench.hex(id)), asked for \(length) bytes"
    let began = run.now()
    let reply: [UInt8]
    do {
      reply = try await base.getFeatureReport(id: id, length: length)
    } catch {
      await logEnd(asked, began: began, error: error)
      throw error
    }
    await logEnd("\(asked), returned \(reply.count) (\(file))", began: began, error: nil)
    lastReplyFile = file
    do {
      try run.write(file, reply)
    } catch {
      // The read happened and its caller has the bytes.
      run.log("cannot write \(file): \(error.localizedDescription)")
    }
    return reply
  }

  public func setFeatureReport(_ bytes: [UInt8]) async throws {
    let isNames = bytes.first == Report.names
    try await send(
      bytes, kind: "set", name: "SET feature",
      unanswered: isNames ? "set-names-unanswered" : Self.unansweredSet
    ) {
      try await self.base.setFeatureReport(bytes)
    }
    mark(isNames ? "set-names" : "set")
  }

  public func setOutputReport(_ bytes: [UInt8]) async throws {
    try await send(bytes, kind: "out", name: "SET output") {
      try await self.base.setOutputReport(bytes)
    }
    mark(bytes == Report.save ? "save" : "output")
  }

  public func statusReports() async -> AsyncThrowingStream<[UInt8], any Error> {
    await base.statusReports()
  }

  // MARK: - Exchanges

  /// Keeps `bytes` in the run folder, then sends them.
  ///
  /// The first set of a run is not sent when its bytes cannot be kept: a
  /// run that leaves no record does not start writing. Later ones go ahead
  /// with a line in the log, the save after a set and the restore that puts
  /// a device back among them: stopping those would leave the device worse
  /// off than a missing file does.
  private func send(
    _ bytes: [UInt8], kind: String, name: String, unanswered: String? = nil,
    _ transfer: () async throws -> Void
  ) async throws {
    exchanges += 1
    let id = bytes.first ?? 0
    let file = Self.exchangeFile(exchanges, kind, id: id)
    let what = "exchange \(exchanges): \(name) \(Bench.hex(id)), \(bytes.count) bytes (\(file))"
    do {
      try run.write(file, bytes)
    } catch {
      guard hasSent else {
        run.log("\(what): not sent, the run folder cannot be written: \(error.localizedDescription)")
        throw TransportError.rejected(
          "the run folder cannot be written (\(error.localizedDescription)); nothing was sent")
      }
      run.log("cannot write \(file): \(error.localizedDescription)")
    }
    hasSent = true
    let began = run.now()
    do {
      try await transfer()
    } catch {
      await logEnd(what, began: began, error: error)
      // Begun and not answered: the device may have taken it all the same.
      if let unanswered { mark(unanswered) }
      throw error
    }
    await logEnd(what, began: began, error: nil)
  }

  /// One line per exchange: when it began, how it ended and how long it took.
  private func logEnd(_ what: String, began: Date, error: (any Error)?) async {
    let took = String(format: "%.2f", run.now().timeIntervalSince(began) * 1000)
    let outcome = error.map { "failed: \($0)" } ?? "ok"
    var code = ""
    if let value = await lastIOReturn?() {
      code = ", IOReturn 0x" + String(format: "%08x", UInt32(bitPattern: value))
    }
    run.log(
      "\(what): \(outcome)\(code); began \(began.formatted(RunFolder.timeStyle)), took \(took) ms")
  }

  // MARK: - Recording

  /// Adds a row that holds only the time and `event`, which must not
  /// contain a comma.
  public func mark(_ event: String) {
    let time = run.now()
    events.append(Event(name: event, at: time))
    appendRow(StatusCSV.marker(at: time, since: start, event: event))
    run.log("marker: \(event)")
  }

  /// Adds a status report as a row. One that is not valid is logged and
  /// left out.
  @discardableResult
  public func record(_ bytes: [UInt8], event: String = "") -> StatusReport? {
    let status: StatusReport
    do {
      status = try StatusReport(validating: bytes)
    } catch {
      run.log("dropped a status report: \(Bench.describe(error))")
      return nil
    }
    let time = run.now()
    samples.append(StatusSample(at: time, status: status))
    appendRow(StatusCSV.row(status, at: time, since: start, event: event))
    return status
  }

  /// Takes `count` status reports, one per `period`, and records them; the
  /// first row carries `event`.
  ///
  /// Each sample is the first report of a new stream. A device that reports
  /// once a period paces the loop by itself; what is left of the period is
  /// slept, so a source that answers at once is still sampled once a period.
  public func sample(
    count: Int, every period: Duration, event: String,
    sleep: @Sendable (Duration) async throws -> Void
  ) async throws -> [StatusReport] {
    var taken: [StatusReport] = []
    for index in 0..<count {
      let began = run.now()
      let bytes = try await base.nextStatus()
      if let status = record(bytes, event: index == 0 ? event : "") {
        taken.append(status)
      }
      let left = period - .seconds(run.now().timeIntervalSince(began))
      if index < count - 1, left > .zero {
        try await sleep(left)
      }
    }
    return taken
  }

  /// Records every status report of one stream until the task is cancelled
  /// or the stream ends.
  public func follow() async {
    do {
      for try await bytes in await base.statusReports() {
        record(bytes)
      }
    } catch {
      // The end of the background recording; the step itself goes on and
      // meets the same device.
      run.log("status stream ended: \(error)")
    }
  }

  private func appendRow(_ row: String) {
    let header = wroteHeader ? "" : "\(StatusCSV.header)\n"
    do {
      try run.append(Self.csvFile, Array("\(header)\(row)\n".utf8))
      wroteHeader = true
    } catch {
      // A full disk must not turn a device write into a failed one.
      run.log("cannot write \(Self.csvFile): \(error)")
    }
  }
}
