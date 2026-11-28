import QuadroKit

/// The parts of the HID transport that need no device: what an `IOReturn`
/// means to the kit, and what counts as a usable reply.
enum HIDFraming {
  /// `IOReturn` values from `IOKit/IOReturn.h`. Swift does not import them:
  /// all but success are built with the `iokit_common_err` macro, which is
  /// `sys_iokit | sub_iokit_common | code` = `0xE0000000 | code`.
  private enum Code {
    static let success: Int32 = 0  // kIOReturnSuccess (KERN_SUCCESS)
    static let noDevice = Int32(bitPattern: 0xE000_02C0)  // kIOReturnNoDevice, iokit_common_err(0x2c0)
    static let notOpen = Int32(bitPattern: 0xE000_02CD)  // kIOReturnNotOpen, iokit_common_err(0x2cd)
    static let timeout = Int32(bitPattern: 0xE000_02D6)  // kIOReturnTimeout, iokit_common_err(0x2d6)
    static let offline = Int32(bitPattern: 0xE000_02D7)  // kIOReturnOffline, iokit_common_err(0x2d7)
    static let notAttached = Int32(bitPattern: 0xE000_02D9)  // kIOReturnNotAttached, iokit_common_err(0x2d9)
    // kUSBHostReturnPipeStalled, iokit_usbhost_err(0x0)
    // (IOKit/usb/IOUSBHostFamilyDefinitions.h).
    static let stalled = Int32(bitPattern: 0xE000_5000)
  }

  /// What `.rejected` carries for a request that came back stalled.
  static let stalledReason = "the request came back stalled (IOReturn 0xe0005000)"

  /// `nil` for `kIOReturnSuccess`. Codes that do not plainly say the device
  /// is gone stay `.rejected` with the raw value, among them the older
  /// stall code (`kIOUSBPipeStalled`, 0xe000404f), which has not been seen.
  ///
  /// Two codes were seen on the device, and neither means it is gone: its
  /// status reports kept arriving.
  /// - 0xe0005000: a request that came back stalled. Seen for a read about
  ///   2 ms after a set, and for every control request once a set had hung.
  ///   Whether the device or the host holds the endpoint so is not known.
  /// - 0xe00002d6: a transfer that did not finish in the time IOKit gives
  ///   it. Seen once, for a set that returned after 5.0 s.
  static func error(for code: Int32) -> TransportError? {
    switch code {
    case Code.success:
      nil
    // Which of these macOS returns for a pulled cable is not known.
    case Code.noDevice, Code.notAttached, Code.notOpen, Code.offline:
      .disconnected
    case Code.timeout:
      .timedOut
    case Code.stalled:
      .rejected(stalledReason)
    default:
      .rejected("IOReturn 0x\(hex(UInt32(bitPattern: code), digits: 8))")
    }
  }

  /// The first `returned` bytes of `buffer`, exactly as the device sent them:
  /// never padded, and not checked against the length the report should have.
  /// `returned` is the length `IOHIDDeviceGetReport` wrote back.
  static func checkedReply(_ buffer: [UInt8], returned: Int, id: UInt8) throws(TransportError)
    -> [UInt8]
  {
    guard returned > 0 else {
      throw .rejected("empty reply")
    }
    // Not a protocol check: it keeps a bad length from IOKit from trapping.
    guard returned <= buffer.count else {
      throw .rejected("reply length \(returned) exceeds the \(buffer.count)-byte buffer")
    }
    guard buffer[0] == id else {
      throw .rejected(
        "reply starts with 0x\(hex(buffer[0], digits: 2)), expected 0x\(hex(id, digits: 2))")
    }
    return Array(buffer[..<returned])
  }

  /// The size of the buffer IOKit copies input reports into: the declared
  /// maximum (`kIOHIDMaxInputReportSizeKey`), and never less than 1024.
  static func inputBufferSize(declaredMax: Int?) -> Int {
    max(declaredMax ?? 0, 1024)
  }

  private static func hex(_ value: some BinaryInteger, digits: Int) -> String {
    let text = String(value, radix: 16)
    return String(repeating: "0", count: max(0, digits - text.count)) + text
  }
}
