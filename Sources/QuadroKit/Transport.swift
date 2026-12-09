import Foundation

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

/// One stay of a device on the bus, from when it was found until it went.
/// A device that is pulled and plugged in again is another attachment
/// under the same serial. Two values are equal only when one was made
/// from the other.
public struct AttachmentID: Hashable, Sendable {
  private let value = UUID()

  /// A new attachment, equal to no other.
  public init() {}
}

public struct AttachedDevice: Identifiable, Sendable {
  /// The serial number, as printed on the device.
  public var id: String
  public var transport: any QuadroTransport
  /// Which stay on the bus this is. A provider gives a device the same
  /// one in every list for as long as it stays, and another when it comes
  /// back; a provider that wraps another hands it on unchanged. Whoever
  /// follows the lists tells by it a device that stayed from one that
  /// went and came back between two lists.
  public var attachment: AttachmentID

  /// Without an `attachment` the device is a new one.
  public init(
    id: String, transport: any QuadroTransport, attachment: AttachmentID = AttachmentID()
  ) {
    self.id = id
    self.transport = transport
    self.attachment = attachment
  }
}

public protocol QuadroDeviceProvider: Sendable {
  /// The attached devices now, then again after every attach or detach.
  func attachedDevices() async -> AsyncStream<[AttachedDevice]>
}
