import QuadroKit

/// The parts of the USB route that need no device: what an `IOReturn` from
/// IOUSBHost means to the kit, and what counts as a usable GET_REPORT reply.
///
/// Both repeat `HIDFraming` in QuadroIOKit, which is internal to that module.
enum USBFraming {
  /// `IOReturn` values from `IOKit/IOReturn.h` and `IOKit/usb/USB.h`. Swift
  /// does not import them: they are built with the `iokit_common_err` and
  /// `iokit_usb_err` macros, `0xE0000000 | code` and `0xE0004000 | code`.
  private enum Code {
    static let noDevice = Int32(bitPattern: 0xE000_02C0)  // kIOReturnNoDevice
    static let notOpen = Int32(bitPattern: 0xE000_02CD)  // kIOReturnNotOpen
    static let timeout = Int32(bitPattern: 0xE000_02D6)  // kIOReturnTimeout
    static let offline = Int32(bitPattern: 0xE000_02D7)  // kIOReturnOffline
    static let notAttached = Int32(bitPattern: 0xE000_02D9)  // kIOReturnNotAttached
    /// kIOUSBTransactionTimeout, iokit_usb_err(0x51). USB.h defines it as
    /// this value or as kIOReturnTimeout, depending on the build.
    static let transactionTimeout = Int32(bitPattern: 0xE000_4051)
    /// kUSBHostReturnPipeStalled, iokit_usbhost_err(0x0)
    /// (IOKit/usb/IOUSBHostFamilyDefinitions.h).
    static let stalled = Int32(bitPattern: 0xE000_5000)
  }

  /// What `.rejected` carries for a request that came back stalled; the same
  /// words as `HIDFraming.stalledReason`.
  static let stalledReason = "the request came back stalled (IOReturn 0xe0005000)"

  /// The error for a failed transfer. The device-gone and timeout codes map
  /// as in `HIDFraming.error(for:)`; anything else stays `.rejected` with the
  /// raw value, among them the older stall code (`kIOUSBPipeStalled`,
  /// 0xe000404f) and a refused open (`kIOReturnExclusiveAccess`, 0xe00002c5).
  ///
  /// 0xe0005000 is what this route returned for every request, a standard
  /// GET_STATUS among them, once the device's endpoint had stopped taking
  /// requests. It does not mean the device is gone.
  static func error(for code: Int32) -> TransportError {
    switch code {
    // Which of these macOS returns for a pulled cable is not known.
    case Code.noDevice, Code.notAttached, Code.notOpen, Code.offline:
      .disconnected
    case Code.timeout, Code.transactionTimeout:
      .timedOut
    case Code.stalled:
      .rejected(stalledReason)
    default:
      .rejected("IOReturn 0x\(hex(UInt32(bitPattern: code), digits: 8))")
    }
  }

  /// The data stage of a GET_REPORT as the device sent it: never padded, and
  /// not checked against the length the report should have. A numbered
  /// report starts with its ID on the wire (HID 1.11, 7.2.1).
  static func checkedReply(_ reply: [UInt8], id: UInt8) throws(TransportError) -> [UInt8] {
    guard let first = reply.first else {
      throw .rejected("empty reply")
    }
    guard first == id else {
      throw .rejected(
        "reply starts with 0x\(hex(first, digits: 2)), expected 0x\(hex(id, digits: 2))")
    }
    return reply
  }

  /// Whether a registry entry with these properties is the vendor interface
  /// (interface 0) of the QUADRO at `location`. A property that is missing
  /// never matches.
  static func isVendorInterface(
    vendorID: Int?, productID: Int?, interfaceNumber: Int?, locationID: UInt32?,
    at location: UInt32
  ) -> Bool {
    vendorID == 0x0C70 && productID == 0xF00D && interfaceNumber == 0 && locationID == location
  }

  static func hex(_ value: some BinaryInteger, digits: Int) -> String {
    let text = String(value, radix: 16)
    return String(repeating: "0", count: max(0, digits - text.count)) + text
  }
}
