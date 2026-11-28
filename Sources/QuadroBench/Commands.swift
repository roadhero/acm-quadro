import Foundation
import QuadroIOKit
import QuadroKit

/// One report for `raw`: sent as given, past the session and its rules.
public enum RawOp: Equatable, Sendable {
  case getFeature(id: UInt8, length: Int)
  /// `fixCRC` recomputes the checksum in the last two bytes; `saveAfter`
  /// sends the save that long after the set.
  /// Bytes that are not a valid config or name table are sent only with
  /// `sendInvalid`.
  case setFeature(bytes: [UInt8], fixCRC: Bool, saveAfter: Duration?, sendInvalid: Bool = false)
  case setOutput(bytes: [UInt8])
}

/// The bench commands. Each works on any transport, so all but `descriptor`
/// run on `SimulatedQuadro` too.
public enum Bench {
  // MARK: - descriptor

  /// The four reports the protocol uses, with their lengths.
  private static let expectedReports: [(kind: DeclaredReport.Kind, id: UInt8, byteLength: Int)] = [
    (.input, Report.status, StatusReport.size),
    (.output, Report.save[0], Report.save.count),
    (.feature, Report.config, ConfigBlob.size),
    (.feature, Report.names, NameTable.size),
  ]

  /// Saves the HID report descriptor and what it declares.
  public static func descriptor(_ device: IOKitDeviceInfo, run: RunFolder) async throws -> Verdict {
    let descriptor = await device.transport.descriptor()
    let maxima = await device.transport.declaredMaxima()
    return try record(
      descriptor: descriptor, serial: device.serial, locationID: device.locationID,
      maxima: maxima, run: run)
  }

  internal static func record(
    descriptor: [UInt8], serial: String, locationID: Int,
    maxima: (input: Int?, output: Int?, feature: Int?), run: RunFolder
  ) throws -> Verdict {
    let reports = HIDDescriptor.reports(descriptor)
    func size(_ value: Int?) -> String { value.map(String.init) ?? "missing" }
    var properties = [
      "serial: \(serial)",
      "location: 0x\(String(locationID, radix: 16))",
      "max input report: \(size(maxima.input))",
      "max output report: \(size(maxima.output))",
      "max feature report: \(size(maxima.feature))",
      "descriptor: \(descriptor.count) bytes",
      "declared reports:",
    ]
    properties += reports.map { "  \(label($0.kind, $0.id)): \($0.byteLength) bytes" }

    try run.write("descriptor.bin", descriptor)
    try run.write("properties.txt", Array((properties.joined(separator: "\n") + "\n").utf8))
    for line in properties { run.log(line) }
    return verdict(forDeclared: reports)
  }

  /// Fails on a report the descriptor does not declare; is inconclusive
  /// when one is declared with another length than the protocol uses.
  internal static func verdict(forDeclared reports: [DeclaredReport]) -> Verdict {
    var differing: [String] = []
    for expected in expectedReports {
      let name = label(expected.kind, expected.id)
      guard
        let declared = reports.first(where: { $0.kind == expected.kind && $0.id == expected.id })
      else {
        return .fail("\(name) is not declared")
      }
      if declared.byteLength != expected.byteLength {
        differing.append(
          "\(name) is declared as \(declared.byteLength) bytes, expected \(expected.byteLength)")
      }
    }
    return differing.isEmpty ? .pass : .inconclusive(differing.joined(separator: "; "))
  }

  private static func label(_ kind: DeclaredReport.Kind, _ id: UInt8) -> String {
    let name =
      switch kind {
      case .input: "input"
      case .output: "output"
      case .feature: "feature"
      }
    return "\(name) \(hex(id))"
  }

  // MARK: - read

  /// Reads config, names and three status reports, saves them as returned
  /// and validates them. `expectConfig` and `expectNames` are the bytes the
  /// device should hold.
  public static func read(
    _ transport: any QuadroTransport, run: RunFolder, expectConfig: [UInt8]?,
    expectNames: [UInt8]?
  ) async throws -> Verdict {
    let config: [UInt8]
    let names: [UInt8]
    var statuses: [[UInt8]] = []
    var request = ""
    do {
      request = "GET 0x03 asking for \(ConfigBlob.size) bytes"
      config = try await transport.getFeatureReport(id: Report.config, length: ConfigBlob.size)
      try run.write("config.bin", config)
      run.log("\(request) returned \(config.count)")

      // 1013 bytes are asked for of both reports: whether macOS passes that
      // through for the shorter one is what this shows.
      request = "GET 0x03 asking for \(NameTable.size) bytes"
      let oversized = try await transport.getFeatureReport(
        id: Report.config, length: NameTable.size)
      run.log("\(request) returned \(oversized.count)")

      request = "GET 0x08 asking for \(NameTable.size) bytes"
      names = try await transport.getFeatureReport(id: Report.names, length: NameTable.size)
      try run.write("names.bin", names)
      run.log("\(request) returned \(names.count)")

      for index in 0..<3 {
        request = "status report \(index)"
        let status = try await transport.nextStatus()
        try run.write("status-\(index).bin", status)
        statuses.append(status)
      }
    } catch let error as TransportError {
      return .fail("\(request) failed: \(error)")
    }

    do {
      _ = try ConfigBlob(validating: config)
    } catch {
      return .fail("config: \(describe(error))")
    }
    do {
      _ = try NameTable(validating: names)
    } catch {
      return .fail("names: \(describe(error))")
    }
    var latest: StatusReport?
    for (index, bytes) in statuses.enumerated() {
      do {
        latest = try StatusReport(validating: bytes)
      } catch {
        return .fail("status report \(index): \(describe(error))")
      }
    }
    if let latest {
      for line in summary(latest) { run.log(line) }
    }

    if let expectConfig, let difference = firstDifference("config", config, expectConfig) {
      return .fail(difference)
    }
    if let expectNames, let difference = firstDifference("names", names, expectNames) {
      return .fail(difference)
    }
    return .pass
  }

  /// What a person checks first on a status report. Raw device integers.
  internal static func summary(_ status: StatusReport) -> [String] {
    let temperatures = status.temperatures
      .map { $0.map(String.init) ?? "-" }
      .joined(separator: " ")
    let fan = status.fans[0]
    return [
      "firmware \(status.firmware), serial \(status.serial), "
        + "power cycles \(status.powerCycles)",
      "temperatures (x0.01 C): \(temperatures)",
      "fan 1: power \(fan.power) (x0.01 %), \(fan.rpm) rpm, voltage \(fan.voltage), "
        + "current \(fan.current), controller output \(status.controllers[0].output)",
    ]
  }

  internal static func describe(_ error: ReportError) -> String {
    switch error {
    case .wrongLength(let expected, let actual):
      "wrong length: expected \(expected) bytes, got \(actual)"
    case .wrongReportID(let expected, let actual):
      "starts with \(hex(actual)), expected \(hex(expected))"
    case .badChecksum(let stored, let computed):
      "bad checksum: stored 0x\(String(stored, radix: 16)), "
        + "computed 0x\(String(computed, radix: 16))"
    case .unknownStructure(let structure):
      "unknown structure 0x\(String(structure, radix: 16))"
    }
  }

  /// Where `device` and `file` part, or `nil` when they are equal.
  internal static func firstDifference(
    _ what: String, _ device: [UInt8], _ file: [UInt8]
  ) -> String? {
    guard device.count == file.count else {
      return "\(what) is \(device.count) bytes, the expected file is \(file.count)"
    }
    guard let offset = device.indices.first(where: { device[$0] != file[$0] }) else {
      return nil
    }
    return "\(what) differs from the expected file at offset \(hex(offset)): "
      + "device \(hex(device[offset])), file \(hex(file[offset]))"
  }

  internal static func hex(_ value: some BinaryInteger) -> String {
    let digits = String(value, radix: 16)
    return "0x" + (digits.count < 2 ? "0" + digits : digits)
  }

  /// `path` as one word of a command to paste into a shell: in single
  /// quotes, where nothing is special but the quote itself.
  internal static func shellQuoted(_ path: String) -> String {
    "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
  }

  // MARK: - log

  /// Writes every status report as a CSV row and appends its bytes to
  /// `status.raw`, until `duration` has passed or the task is cancelled.
  /// The rows go to `csv`, or to `status.csv` in the run folder. A run that
  /// logged no report is inconclusive.
  public static func log(
    _ transport: any QuadroTransport, run: RunFolder, duration: Duration?, csv: URL? = nil,
    sleep: @escaping @Sendable (Duration) async throws -> Void
  ) async throws -> Verdict {
    let rows = csv ?? run.url.appendingPathComponent("status.csv")
    try RunFolder.append(to: rows, Array("\(StatusCSV.header)\n".utf8))
    let stream = await transport.statusReports()
    let start = run.now()

    // `nil` is the timer: the time is up.
    return await withTaskGroup(of: Followed?.self) { group in
      group.addTask { await follow(stream, run: run, rows: rows, start: start) }
      if let duration {
        group.addTask {
          // Throws only when cancelled, and then the command is over anyway.
          try? await sleep(duration)
          return nil
        }
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      // After the timer, the cancelled logging ends and says what it logged.
      let followed: Followed? =
        if let first { first } else { await group.next() ?? nil }
      let verdict = first?.verdict ?? .pass
      if verdict == .pass, (followed?.count ?? 0) == 0 {
        // A silent device, or a duration shorter than the first report.
        return .inconclusive("no status reports received")
      }
      return verdict
    }
  }

  /// How the logging ended and how many reports it logged.
  private typealias Followed = (verdict: Verdict, count: Int)

  /// Passes when the stream ends without an error, which is what a
  /// cancelled task sees.
  private static func follow(
    _ stream: AsyncThrowingStream<[UInt8], any Error>, run: RunFolder, rows: URL, start: Date
  ) async -> Followed {
    var count = 0
    defer { run.log("\(count) status reports logged") }
    do {
      for try await bytes in stream {
        let status: StatusReport
        do {
          status = try StatusReport(validating: bytes)
        } catch {
          run.log("dropped a status report: \(describe(error))")
          continue
        }
        let row = StatusCSV.row(status, at: run.now(), since: start, event: "")
        try RunFolder.append(to: rows, Array("\(row)\n".utf8))
        try run.append("status.raw", bytes)
        count += 1
      }
      return (.pass, count)
    } catch TransportError.disconnected {
      return (.fail("disconnected"), count)
    } catch {
      // The end of the logging task: a stream error or a file that could
      // not be written.
      return (.fail("\(error)"), count)
    }
  }

  // MARK: - raw

  /// Sends one report as given. Passes when the transport did not throw;
  /// what the device made of it is for the caller to judge.
  public static func raw(
    _ transport: any QuadroTransport, run: RunFolder, _ operation: RawOp,
    withoutBackup: Bool = false,
    sleep: @Sendable (Duration) async throws -> Void
  ) async throws -> Verdict {
    var request = ""
    do {
      switch operation {
      case .getFeature(let id, let length):
        request = "GET feature \(hex(id))"
        let reply = try await transport.getFeatureReport(id: id, length: length)
        try run.write("reply.bin", reply)
        run.log("\(request) asking for \(length) bytes returned \(reply.count)")

      case .setFeature(var bytes, let fixCRC, let saveAfter, let sendInvalid):
        guard !bytes.isEmpty else { return .fail("nothing to send") }
        if fixCRC {
          guard bytes.count >= 3 else {
            return .fail("a report of \(bytes.count) bytes has no room for a checksum")
          }
          // CRC-16/USB over everything between the report ID and the checksum.
          let checksum = CRC16USB.checksum(bytes[1..<bytes.count - 2])
          bytes[bytes.count - 2] = UInt8(checksum >> 8)
          bytes[bytes.count - 1] = UInt8(checksum & 0xFF)
        }
        if let problem = invalidity(ofFeatureReport: bytes) {
          guard sendInvalid else {
            return .fail(
              "refused: the file is \(problem); nothing was sent. "
                + "--send-invalid sends it as it is")
          }
          run.log("sending a file that is \(problem), as --send-invalid asks")
        }
        if let unread = try await saveCurrentState(transport, run: run, optional: withoutBackup) {
          return .fail(unread)
        }
        try run.write("sent.bin", bytes)

        request = "SET feature \(hex(bytes[0]))"
        try await transport.setFeatureReport(bytes)
        run.log("\(request) sent, \(bytes.count) bytes")
        if let saveAfter {
          try await sleep(saveAfter)
          request = "save"
          try await transport.setOutputReport(Report.save)
          run.log("save sent after \(saveAfter)")
        }

      case .setOutput(let bytes):
        guard !bytes.isEmpty else { return .fail("nothing to send") }
        if let unread = try await saveCurrentState(transport, run: run, optional: withoutBackup) {
          return .fail(unread)
        }
        try run.write("sent.bin", bytes)

        request = "SET output \(hex(bytes[0]))"
        try await transport.setOutputReport(bytes)
        run.log("\(request) sent, \(bytes.count) bytes")
      }
    } catch let error as TransportError {
      return .fail("\(request) failed: \(error)")
    }
    return .pass
  }

  /// Why `bytes` are not a report the device is known to take as a feature
  /// report, as the end of "the file is ..."; `nil` for a valid config
  /// (0x03) or name table (0x08). The report is the one byte 0 names.
  internal static func invalidity(ofFeatureReport bytes: [UInt8]) -> String? {
    guard let id = bytes.first else { return "empty" }
    do {
      switch id {
      case Report.config:
        _ = try ConfigBlob(validating: bytes)
      case Report.names:
        _ = try NameTable(validating: bytes)
      default:
        return "no feature report this tool knows: it starts with \(hex(id)), "
          + "and only 0x03 (config) and 0x08 (names) were ever written"
      }
    } catch {
      let report = id == Report.config ? "config (0x03)" : "name table (0x08)"
      return "not a valid \(report): \(describe(error))"
    }
    return nil
  }

  /// Saves config and names as the device returns them, unvalidated: `raw`
  /// exists for devices in a state the validators refuse.
  ///
  /// Returns why nothing may be sent when a read fails: a device that does
  /// not answer a read is not sent a set, and what it held would be lost
  /// with it. With `optional` a failed read is logged and the set goes
  /// ahead, for a device whose reads are the thing that is broken.
  private static func saveCurrentState(
    _ transport: any QuadroTransport, run: RunFolder, optional: Bool
  ) async throws -> String? {
    let reports: [(id: UInt8, length: Int, file: String)] = [
      (Report.config, ConfigBlob.size, "config.bin"),
      (Report.names, NameTable.size, "names.bin"),
    ]
    for report in reports {
      do {
        let bytes = try await transport.getFeatureReport(id: report.id, length: report.length)
        try run.write(report.file, bytes)
        run.log("backup of \(hex(report.id)) saved, \(bytes.count) bytes")
      } catch let error as TransportError {
        guard optional else {
          return "the device could not be read before the set (backup of \(hex(report.id)): "
            + "\(error)); nothing was sent. --without-backup sends all the same"
        }
        run.log("backup of \(hex(report.id)) failed: \(error); continuing, as --without-backup asks")
      }
    }
    return nil
  }
}
