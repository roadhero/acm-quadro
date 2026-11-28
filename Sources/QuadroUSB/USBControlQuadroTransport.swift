import QuadroKit

/// What carries one control transfer on the device's default endpoint:
/// `USBInterfaceChannel` on the bench, a fake in a test.
public protocol ControlChannel: Sendable {
  /// Returns the data the device sent for an IN request, cut to what
  /// arrived, and `[]` for an OUT request, whose `data` must be `wLength`
  /// bytes.
  func control(_ setup: ControlSetup, data: [UInt8]) async throws -> [UInt8]
}

extension USBInterfaceChannel: ControlChannel {}

/// A QUADRO whose feature and output reports travel as HID class requests on
/// the control endpoint, sent through the vendor interface's channel instead
/// of the HID driver, with the same setup packets.
///
/// Built as the fallback for a macOS HID layer that would not pass the 961-
/// and 1013-byte reports whole. The bench showed that it does pass them, so
/// this route is not needed for that. It stays as the second way to the
/// same endpoint: to tell what the HID driver does from what the device
/// does. Not yet seen to carry a report: the one time it was tried, the
/// endpoint was already refusing everything.
///
/// Status reports still come from the HID transport, which keeps the kernel
/// HID driver and its interrupt pipe. Pair the two by
/// `IOKitDeviceInfo.locationID`.
public struct USBControlQuadroTransport: QuadroTransport {
  private let channel: any ControlChannel
  private let status: any QuadroTransport

  /// `status` is asked for status reports only.
  public init(channel: any ControlChannel, status: any QuadroTransport) {
    self.channel = channel
    self.status = status
  }

  public func getFeatureReport(id: UInt8, length: Int) async throws -> [UInt8] {
    guard (1...Int(UInt16.max)).contains(length) else {
      throw TransportError.rejected("bad length")
    }
    let setup = USBRequests.getReport(type: USBRequests.featureReport, id: id, length: length)
    let reply = try await channel.control(setup, data: [])
    return try USBFraming.checkedReply(reply, id: id)
  }

  public func setFeatureReport(_ bytes: [UInt8]) async throws {
    try await setReport(USBRequests.featureReport, bytes)
  }

  public func setOutputReport(_ bytes: [UInt8]) async throws {
    try await setReport(USBRequests.outputReport, bytes)
  }

  public func statusReports() async -> AsyncThrowingStream<[UInt8], any Error> {
    await status.statusReports()
  }

  /// The report goes whole as the data stage, report ID at byte 0, as a
  /// HID SET_REPORT carries it (`wValue 0x0303`, `wLength 961`).
  private func setReport(_ type: UInt8, _ bytes: [UInt8]) async throws {
    guard let id = bytes.first else {
      throw TransportError.rejected("empty report")
    }
    // wLength is 16 bits; a clamped one would send a setup packet that
    // promises less than the data stage holds.
    guard bytes.count <= Int(UInt16.max) else {
      throw TransportError.rejected("a report of \(bytes.count) bytes does not fit wLength")
    }
    let setup = USBRequests.setReport(type: type, id: id, length: bytes.count)
    _ = try await channel.control(setup, data: bytes)
  }
}
