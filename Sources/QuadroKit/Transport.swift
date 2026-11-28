/// Report IDs and fixed reports of the QUADRO HID interface.
public enum Report {
  /// The output report that makes the device store its live config and names.
  public static let save: [UInt8] = [0x02, 0, 0, 0, 0x02, 0, 0, 0, 0, 0x34, 0xC6]
  public static let config: UInt8 = 0x03
  public static let names: UInt8 = 0x08
  public static let status: UInt8 = 0x01
}

public enum TransportError: Error, Equatable {
  case disconnected
  case timedOut
  /// The device refused the report; the string is a short reason for logs.
  case rejected(String)
}

/// The HID traffic the kit needs from one device. Reports are whole byte
/// arrays with the report ID at byte 0.
public protocol QuadroTransport: Sendable {
  /// A device may answer with fewer bytes than `length`.
  func getFeatureReport(id: UInt8, length: Int) async throws -> [UInt8]
  func setFeatureReport(_ bytes: [UInt8]) async throws
  func setOutputReport(_ bytes: [UInt8]) async throws
  /// The status reports (0x01) from now on. Each call returns its own stream,
  /// which keeps only the newest unread report and finishes by throwing
  /// `TransportError.disconnected` when the device goes away.
  func statusReports() async -> AsyncThrowingStream<[UInt8], any Error>
}

extension QuadroTransport {
  /// The first report of a fresh status stream. Throws `CancellationError`
  /// when the waiting task is cancelled.
  public func nextStatus() async throws -> [UInt8] {
    for try await status in await statusReports() {
      return status
    }
    // A cancelled task ends the stream without an error.
    try Task.checkCancellation()
    throw TransportError.disconnected
  }
}

public struct AttachedDevice: Identifiable, Sendable {
  /// The serial number, as printed on the device.
  public var id: String
  public var transport: any QuadroTransport

  public init(id: String, transport: any QuadroTransport) {
    self.id = id
    self.transport = transport
  }
}

public protocol QuadroDeviceProvider: Sendable {
  /// The attached devices now, then again after every attach or detach.
  func attachedDevices() async -> AsyncStream<[AttachedDevice]>
}
