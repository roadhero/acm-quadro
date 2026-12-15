import QuadroKit

/// The eight setup bytes of a control transfer, in host byte order.
public struct ControlSetup: Equatable, Sendable {
  public var bmRequestType: UInt8
  public var bRequest: UInt8
  public var wValue: UInt16
  public var wIndex: UInt16
  public var wLength: UInt16

  public init(
    bmRequestType: UInt8, bRequest: UInt8, wValue: UInt16, wIndex: UInt16, wLength: UInt16
  ) {
    self.bmRequestType = bmRequestType
    self.bRequest = bRequest
    self.wValue = wValue
    self.wIndex = wIndex
    self.wLength = wLength
  }
}

/// The requests and messages the QUADRO takes below the HID layer: HID class
/// requests on the control endpoint, addressed to interface 1, and the two
/// messages the vendor interface takes on its bulk OUT endpoint.
public enum USBRequests {
  /// HID report types as they go into the high byte of `wValue`.
  public static let outputReport: UInt8 = 2
  public static let featureReport: UInt8 = 3

  /// HID GET_REPORT: class request, interface recipient, device to host.
  /// A `length` outside 0...65535 is clamped.
  public static func getReport(type: UInt8, id: UInt8, length: Int, interface: UInt16 = 1)
    -> ControlSetup
  {
    ControlSetup(
      bmRequestType: 0xA1, bRequest: 0x01, wValue: UInt16(type) << 8 | UInt16(id),
      wIndex: interface, wLength: UInt16(clamping: length))
  }

  /// HID SET_REPORT: class request, interface recipient, host to device.
  /// A `length` outside 0...65535 is clamped.
  public static func setReport(type: UInt8, id: UInt8, length: Int, interface: UInt16 = 1)
    -> ControlSetup
  {
    ControlSetup(
      bmRequestType: 0x21, bRequest: 0x09, wValue: UInt16(type) << 8 | UInt16(id),
      wIndex: interface, wLength: UInt16(clamping: length))
  }

  /// The controller-override message with every value at its default: no
  /// offsets, scale 1.000.
  public static let overrideDefaults: [UInt8] = [0x0C] + bigEndian(overrideDefaultValues)

  /// The device-info query; the answer is an `InfoReply` on bulk IN.
  public static let infoQuery: [UInt8] = [0xC8, 0x64]

  /// The 33-byte controller-override message: `0c`, the 15 values as BE16,
  /// then CRC-16/USB over bytes [1, 31) as BE16.
  ///
  /// Values 0–4 are input offsets (×0.01 °C), 5–9 output offsets (×0.01 %),
  /// 10–14 scale factors (×0.001). Slot 0 of each group is fan 1; the fifth
  /// slot is unknown. `nil` unless there are 15 values.
  public static func override(_ values: [UInt16]) -> [UInt8]? {
    guard values.count == overrideDefaultValues.count else { return nil }
    return [0x0C] + bigEndian(values)
  }

  private static let overrideDefaultValues =
    [UInt16](repeating: 0, count: 10) + [UInt16](repeating: 1000, count: 5)

  /// The values as BE16, followed by their CRC-16/USB as BE16.
  private static func bigEndian(_ values: [UInt16]) -> [UInt8] {
    let payload = values.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    let crc = CRC16USB.checksum(payload)
    return payload + [UInt8(crc >> 8), UInt8(crc & 0xFF)]
  }
}

/// The 12-byte answer to `USBRequests.infoQuery`: `64`, the serial as two
/// BE16, BE16 0x03ED, the firmware as BE16, the active profile, `00 00`.
public struct InfoReply: Equatable, Sendable {
  public static let size = 12
  /// The first byte of the reply; it repeats the second byte of the query.
  public static let tag: UInt8 = 0x64

  /// Both halves zero-padded to five digits, as printed on the device and as
  /// `StatusReport.serial` gives it: `01234-56789`.
  public var serial: String
  /// Bytes 5–6. What they mean is not known.
  public var unknownWord: UInt16
  public var firmware: Int
  /// The profile active when the device was asked.
  public var activeProfile: Int

  /// Checks the length and the first byte only. The last two bytes are not
  /// read.
  public init(validating bytes: [UInt8]) throws(ReportError) {
    guard bytes.count == Self.size else {
      throw .wrongLength(expected: Self.size, actual: bytes.count)
    }
    guard bytes[0] == Self.tag else {
      throw .wrongReportID(expected: Self.tag, actual: bytes[0])
    }
    func be16(_ offset: Int) -> UInt16 {
      UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }
    self.serial = [be16(1), be16(3)].map { half in
      let digits = String(half)
      return String(repeating: "0", count: 5 - digits.count) + digits
    }.joined(separator: "-")
    self.unknownWord = be16(5)
    self.firmware = Int(be16(7))
    self.activeProfile = Int(bytes[9])
  }
}
