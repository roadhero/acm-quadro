import Dispatch
import Foundation
import IOKit
import IOUSBHost
import QuadroKit

/// The QUADRO's vendor interface (interface 0), opened with
/// `IOUSBHostInterface` and no options: control requests on the default
/// endpoint, and the bulk pair 0x02 / 0x81 that carries the `0c` and `c8 64`
/// messages.
///
/// The actor runs on a private serial dispatch queue, and the same queue is
/// handed to the interface object. Every transfer is one of IOUSBHost's
/// synchronous calls, made inside the actor: transfers are serialised, they
/// block that queue only, and the interface and pipe objects never leave the
/// actor. If the first transfer on the device deadlocks with this
/// arrangement, give the interface a queue of its own.
public actor USBInterfaceChannel {
  /// As in `IOKitDeviceProvider`, where they are private.
  private enum Device {
    static let bulkOut = 0x02
    static let bulkIn = 0x81
  }

  /// For control and bulk OUT transfers: IOUSBHost's default of 5 s. How long
  /// the device takes at most is not known.
  private static let transferTimeout: TimeInterval = IOUSBHostDefaultControlCompletionTimeout

  /// A multiple of every full-speed bulk packet size, so that a reply longer
  /// than expected ends the read instead of overrunning it.
  private static let infoReadLength = 64

  private let queue: DispatchSerialQueue
  private let interface: IOUSBHostInterface
  private let outPipe: IOUSBHostPipe
  private let inPipe: IOUSBHostPipe
  /// Set by `close()`. From then on nothing calls IOUSBHost.
  private var closed = false
  /// The `IOReturn` of the last control transfer, 0 for one that went
  /// through; `nil` before the first. The bench tool records it with each
  /// exchange.
  public private(set) var lastIOReturn: Int32?

  public nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  /// Opens interface 0 of the QUADRO at `locationID`, which is
  /// `IOKitDeviceInfo.locationID` of the same device.
  ///
  /// The open succeeded unprivileged on the bench. A refusal throws
  /// `.rejected` with the `IOReturn`.
  ///
  /// It only hands on to the initialiser below, which is private, and
  /// that is on purpose. An actor that runs on its own queue and has an
  /// isolated deinit must not have an initialiser that does the
  /// initialising itself and can be seen from another module: a module
  /// that calls one stops its own optimised build with "circular
  /// reference", the compiler asking for the isolation of this deinit
  /// while it works on the caller. Private, because a build with testing
  /// enabled lets other modules see what is internal.
  public init(locationID: Int) throws(TransportError) {
    try self.init(locationID: locationID, queue: DispatchSerialQueue(label: "QuadroUSB.channel"))
  }

  /// `queue` becomes the actor's executor and the interface's queue.
  private init(locationID: Int, queue: DispatchSerialQueue) throws(TransportError) {
    let service = try Self.vendorInterfaceService(locationID: locationID)
    // The interface object keeps its own reference to the service.
    defer { IOObjectRelease(service) }

    let interface: IOUSBHostInterface
    do {
      interface = try IOUSBHostInterface(
        __ioService: service, options: [], queue: queue, interestHandler: nil)
    } catch {
      throw Self.transportError(error)
    }
    do {
      self.outPipe = try interface.copyPipe(withAddress: Device.bulkOut)
      self.inPipe = try interface.copyPipe(withAddress: Device.bulkIn)
    } catch {
      interface.destroy()
      throw Self.transportError(error)
    }
    self.queue = queue
    self.interface = interface
  }

  isolated deinit {
    interface.destroy()
  }

  // MARK: - Transfers

  /// One control transfer on the default endpoint. Returns the data the
  /// device sent for an IN request, cut to what arrived, and `[]` for an OUT
  /// request, whose `data` must be `wLength` bytes.
  ///
  /// Unknown: whether the interface's user client passes on a class request
  /// whose `wIndex` names interface 1, as every `USBRequests` report request
  /// does. The one time it was tried the endpoint refused everything, a
  /// standard GET_STATUS included, which says nothing about it.
  public func control(_ setup: ControlSetup, data: [UInt8]) throws(TransportError) -> [UInt8] {
    try checkOpen()
    let deviceToHost = setup.bmRequestType & 0x80 != 0
    let length = Int(setup.wLength)
    let buffer: NSMutableData?
    if deviceToHost {
      buffer = length > 0 ? NSMutableData(length: length) : nil
      guard length == 0 || buffer != nil else {
        throw .rejected("no memory for a \(length)-byte reply")
      }
    } else {
      guard data.count == length else {
        throw .rejected("\(data.count) bytes of data for wLength \(length)")
      }
      buffer = length > 0 ? NSMutableData(bytes: data, length: length) : nil
    }

    let request = IOUSBDeviceRequest(
      bmRequestType: setup.bmRequestType, bRequest: setup.bRequest, wValue: setup.wValue,
      wIndex: setup.wIndex, wLength: setup.wLength)
    var transferred = 0
    do {
      try interface.__send(
        request, data: buffer, bytesTransferred: &transferred,
        completionTimeout: Self.transferTimeout)
      lastIOReturn = 0
    } catch {
      lastIOReturn = Int32(truncatingIfNeeded: (error as NSError).code)
      throw Self.transportError(error)
    }

    guard deviceToHost else {
      guard transferred == length else {
        throw .rejected("device took \(transferred) of \(length) bytes")
      }
      return []
    }
    guard let buffer else { return [] }
    return Array((buffer as Data).prefix(max(0, min(transferred, length))))
  }

  /// Sends `bytes` whole on bulk OUT 0x02.
  public func bulkOut(_ bytes: [UInt8]) throws(TransportError) {
    try checkOpen()
    let buffer = NSMutableData(bytes: bytes, length: bytes.count)
    let transferred = try transfer(on: outPipe, buffer, timeout: Self.transferTimeout)
    guard transferred == bytes.count else {
      throw .rejected("device took \(transferred) of \(bytes.count) bytes")
    }
  }

  /// Reads once from bulk IN 0x81: up to `length` bytes, cut to what arrived.
  /// Throws `.timedOut` when nothing arrives within `timeout`.
  public func bulkIn(length: Int, timeout: Duration) throws(TransportError) -> [UInt8] {
    try checkOpen()
    // IOUSBHost reads a timeout of 0 as "wait forever", which would block
    // every other transfer on this channel.
    let seconds =
      TimeInterval(timeout.components.seconds)
      + TimeInterval(timeout.components.attoseconds) * 1e-18
    guard seconds > 0 else {
      throw .rejected("bad timeout")
    }
    guard length > 0, let buffer = NSMutableData(length: length) else {
      throw .rejected("bad length")
    }
    let transferred = try transfer(on: inPipe, buffer, timeout: seconds)
    return Array((buffer as Data).prefix(max(0, min(transferred, length))))
  }

  // MARK: - Vendor messages

  /// Sends the all-default controller-override message on bulk OUT.
  public func sendOverrideDefaults() throws(TransportError) {
    try bulkOut(USBRequests.overrideDefaults)
  }

  /// Sends `c8 64` and reads the 12-byte answer. A reply of another shape
  /// throws `.rejected` with its bytes.
  public func queryInfo(timeout: Duration) throws(TransportError) -> InfoReply {
    try bulkOut(USBRequests.infoQuery)
    let reply = try bulkIn(length: Self.infoReadLength, timeout: timeout)
    do {
      return try InfoReply(validating: reply)
    } catch {
      let bytes = reply.map { USBFraming.hex($0, digits: 2) }.joined(separator: " ")
      throw .rejected("info reply of \(reply.count) bytes: \(bytes)")
    }
  }

  /// Gives the interface up. Afterwards every transfer throws `.disconnected`.
  public func close() {
    guard !closed else { return }
    closed = true
    interface.destroy()
  }

  // MARK: - Private

  private func checkOpen() throws(TransportError) {
    guard !closed else {
      throw .disconnected
    }
  }

  /// One synchronous bulk transfer; returns the bytes transferred.
  private func transfer(on pipe: IOUSBHostPipe, _ buffer: NSMutableData, timeout: TimeInterval)
    throws(TransportError) -> Int
  {
    var transferred = 0
    do {
      try pipe.__sendIORequest(
        with: buffer, bytesTransferred: &transferred, completionTimeout: timeout)
    } catch {
      let failure = Self.transportError(error)
      if case .rejected = failure {
        // A bulk endpoint halts on any error but a timeout and takes no more
        // transfers until the halt is cleared (IOUSBHostPipe.h). The result
        // is not used: the first error is the one to report.
        try? pipe.clearStall()
      }
      throw failure
    }
    return transferred
  }

  /// IOUSBHost reports a failure as an `NSError` whose code is the `IOReturn`.
  private static func transportError(_ error: any Error) -> TransportError {
    USBFraming.error(for: Int32(truncatingIfNeeded: (error as NSError).code))
  }

  /// The `IOUSBHostInterface` service with `bInterfaceNumber` 0 of the
  /// QUADRO at `locationID`, retained for the caller.
  ///
  /// Every `IOUSBHostInterface` is looked at and its own properties are
  /// compared: the lookup that found the interface on the bench. The one
  /// tried before it there, a matching dictionary of `idVendor`, `idProduct`
  /// and `bInterfaceNumber` with a search of the parents for a property,
  /// found nothing; which half failed was not looked into. The interface
  /// entry carries `locationID` itself, equal on that unit to the HID
  /// device's `kIOHIDLocationIDKey`.
  private static func vendorInterfaceService(locationID: Int) throws(TransportError)
    -> io_service_t
  {
    // kIOUSBHostInterfaceClassName of IOKit/usb/IOUSBHostFamilyDefinitions.h.
    var iterator: io_iterator_t = 0
    let result = IOServiceGetMatchingServices(
      kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"), &iterator)
    guard result == KERN_SUCCESS else {
      throw USBFraming.error(for: result)
    }
    defer { IOObjectRelease(iterator) }

    // Both location properties are 32-bit; compared as such in case one
    // reads signed.
    let wanted = UInt32(truncatingIfNeeded: locationID)
    var found: io_service_t = 0
    while true {
      let service = IOIteratorNext(iterator)
      if service == 0 { break }
      func number(_ key: String) -> NSNumber? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
          .takeRetainedValue() as? NSNumber
      }
      let isWanted = USBFraming.isVendorInterface(
        vendorID: number("idVendor")?.intValue, productID: number("idProduct")?.intValue,
        interfaceNumber: number("bInterfaceNumber")?.intValue,
        locationID: number("locationID")?.uint32Value, at: wanted)
      if found == 0, isWanted {
        found = service
      } else {
        IOObjectRelease(service)
      }
    }
    guard found != 0 else {
      throw .rejected("no vendor interface at location 0x\(USBFraming.hex(wanted, digits: 8))")
    }
    return found
  }
}
