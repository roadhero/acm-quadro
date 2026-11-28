import Dispatch
import Foundation
import IOKit
import IOKit.hid
import QuadroKit

/// What the C callbacks and the cancel handler need of one device. Its
/// address is the callback context, kept alive by one extra retain from
/// registration until the cancel handler has run.
///
/// Every access happens on the transport's queue: inside the actor, in a
/// callback IOKit delivers there, or in the `queue.sync` of `init`.
private final class DeviceBox {
  weak var transport: IOKitQuadroTransport?
  /// `nil` once the cancel handler has run.
  private(set) var device: IOHIDDevice?
  /// Where IOKit copies each input report before calling back.
  let inputBuffer: UnsafeMutableBufferPointer<UInt8>
  var isOpen = false
  private var cancelRequested = false

  init(device: IOHIDDevice, inputBufferSize: Int) {
    self.device = device
    self.inputBuffer = .allocate(capacity: inputBufferSize)
    self.inputBuffer.initialize(repeating: 0)
  }

  /// Asks IOKit to stop calling back; the cancel handler follows on the queue.
  func cancel() {
    guard !cancelRequested, let device else { return }
    cancelRequested = true
    IOHIDDeviceCancel(device)
  }

  /// The cancel handler's work, and nobody else's: IOKit promises no callback
  /// after it, so the device and the buffer can go.
  func tearDown() {
    if let device, isOpen {
      // The result is not used: the device may already be unplugged.
      _ = IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }
    isOpen = false
    device = nil
    inputBuffer.deallocate()
  }
}

/// One open QUADRO on IOKit HID.
///
/// The actor runs on a private serial dispatch queue, and the same queue is
/// the device's HID queue. Input-report and removal callbacks therefore
/// arrive already isolated to the actor, and the synchronous IOKit transfers
/// block that queue only, never the cooperative pool.
public actor IOKitQuadroTransport: QuadroTransport {
  private typealias StatusContinuation = AsyncThrowingStream<[UInt8], any Error>.Continuation

  /// How long a new status subscriber waits for its first report. The device
  /// sends about one a second.
  private static let firstReportTimeout: DispatchTimeInterval = .seconds(5)

  private let queue: DispatchSerialQueue
  private let box: DeviceBox
  /// Set by `close()` and by removal. From then on nothing calls IOKit.
  private var closed = false
  /// What IOKit returned for the last get or set, mapped or not; `nil`
  /// before the first one. The bench tool records it with each exchange.
  public private(set) var lastIOReturn: Int32?
  private var subscribers: [UUID: StatusContinuation] = [:]
  /// The subscribers that have not been sent a report yet.
  private var awaitingFirstReport: Set<UUID> = []

  public nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  /// Creates its own `IOHIDDevice` for `service` and opens it without seizing
  /// it, so other processes can open the device too.
  ///
  /// It only hands on to the initialiser below, which is private, and
  /// that is on purpose. An actor that runs on its own queue and has an
  /// isolated deinit must not have an initialiser that does the
  /// initialising itself and can be seen from another module: a module
  /// that calls one stops its own optimised build with "circular
  /// reference", the compiler asking for the isolation of this deinit
  /// while it works on the caller. Private, because a build with testing
  /// enabled lets other modules see what is internal.
  public init(service: io_service_t) throws(TransportError) {
    try self.init(service: service, queue: DispatchSerialQueue(label: "QuadroIOKit.transport"))
  }

  /// `queue` becomes the actor's executor and the device's HID queue.
  private init(service: io_service_t, queue: DispatchSerialQueue) throws(TransportError) {
    guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
      throw .rejected("IOHIDDeviceCreate failed")
    }
    let declaredMax = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString)
    let box = DeviceBox(
      device: device,
      inputBufferSize: HIDFraming.inputBufferSize(
        declaredMax: (declaredMax as? NSNumber)?.intValue))
    self.queue = queue
    self.box = box

    // On the queue, so that no callback runs before the box knows the actor.
    let opened: IOReturn = queue.sync {
      box.transport = self
      let context = Unmanaged.passRetained(box).toOpaque()
      IOHIDDeviceRegisterInputReportCallback(
        device, box.inputBuffer.baseAddress!, box.inputBuffer.count, inputReportCallback, context)
      IOHIDDeviceRegisterRemovalCallback(device, removalCallback, context)
      IOHIDDeviceSetDispatchQueue(device, queue)
      IOHIDDeviceSetCancelHandler(device) {
        box.tearDown()
        Unmanaged<DeviceBox>.fromOpaque(context).release()
      }
      IOHIDDeviceActivate(device)

      // Expected to need no Input Monitoring grant for a vendor-page device;
      // kIOReturnNotPermitted here says otherwise.
      let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
      if result == kIOReturnSuccess {
        box.isOpen = true
      } else {
        box.cancel()
      }
      return result
    }
    if let error = HIDFraming.error(for: opened) {
      throw error
    }
  }

  isolated deinit {
    finishStreams()
    box.cancel()
  }

  // MARK: - QuadroTransport

  public func getFeatureReport(id: UInt8, length: Int) throws -> [UInt8] {
    let device = try openDevice()
    guard length > 0 else {
      throw TransportError.rejected("bad length")
    }
    var buffer = [UInt8](repeating: 0, count: length)
    var returned = CFIndex(length)
    // macOS passes a 961- or 1013-byte request whole. How long this call
    // blocks when the device does not answer is not known.
    let result = IOHIDDeviceGetReport(
      device, kIOHIDReportTypeFeature, CFIndex(id), &buffer, &returned)
    lastIOReturn = result
    if let error = HIDFraming.error(for: result) {
      throw error
    }
    // Expected, not documented: the reply starts with the report ID and
    // `returned` counts it. `checkedReply` throws if byte 0 differs.
    return try HIDFraming.checkedReply(buffer, returned: returned, id: id)
  }

  public func setFeatureReport(_ bytes: [UInt8]) throws {
    try setReport(kIOHIDReportTypeFeature, bytes)
  }

  public func setOutputReport(_ bytes: [UInt8]) throws {
    try setReport(kIOHIDReportTypeOutput, bytes)
  }

  public func statusReports() -> AsyncThrowingStream<[UInt8], any Error> {
    let (stream, continuation) = AsyncThrowingStream.makeStream(
      of: [UInt8].self, throwing: (any Error).self, bufferingPolicy: .bufferingNewest(1))
    guard !closed else {
      continuation.finish(throwing: TransportError.disconnected)
      return stream
    }
    let id = UUID()
    subscribers[id] = continuation
    awaitingFirstReport.insert(id)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeSubscriber(id) }
    }
    // On the actor's own queue, so the block is already isolated.
    queue.asyncAfter(deadline: .now() + Self.firstReportTimeout) { [weak self] in
      self?.assumeIsolated { $0.expireIfSilent(id) }
    }
    return stream
  }

  // MARK: - Device facts

  /// The HID report descriptor (`kIOHIDReportDescriptorKey`); empty when the
  /// device is closed or does not publish one.
  public func descriptor() -> [UInt8] {
    guard let device = try? openDevice() else { return [] }
    let data = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data
    return data.map { Array($0) } ?? []
  }

  /// The largest report of each type in bytes, as IOKit derives them from the
  /// descriptor; `nil` where the property is missing or the device is closed.
  public func declaredMaxima() -> (input: Int?, output: Int?, feature: Int?) {
    guard let device = try? openDevice() else { return (nil, nil, nil) }
    func size(_ key: String) -> Int? {
      (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
    }
    return (
      size(kIOHIDMaxInputReportSizeKey), size(kIOHIDMaxOutputReportSizeKey),
      size(kIOHIDMaxFeatureReportSizeKey)
    )
  }

  /// Ends every status stream with `.disconnected` and gives the device up.
  /// Afterwards every transfer throws `.disconnected`.
  public func close() {
    guard !closed else { return }
    closed = true
    finishStreams()
    box.cancel()
  }

  // MARK: - Callbacks

  /// From the input-report callback, with the bytes IOKit copied.
  fileprivate func received(_ report: [UInt8]) {
    // Expected, not documented: the buffer starts with the report ID.
    guard !closed, report.first == Report.status else { return }
    awaitingFirstReport.removeAll()
    for continuation in subscribers.values {
      continuation.yield(report)
    }
  }

  /// From the removal callback: the device was unplugged.
  fileprivate func removed() {
    close()
  }

  // MARK: - Transfers and streams

  private func openDevice() throws(TransportError) -> IOHIDDevice {
    guard !closed, let device = box.device else {
      throw .disconnected
    }
    return device
  }

  private func setReport(_ type: IOHIDReportType, _ bytes: [UInt8]) throws(TransportError) {
    let device = try openDevice()
    guard let id = bytes.first else {
      throw .rejected("empty report")
    }
    // The buffer goes whole, report ID at byte 0 and counted in the length
    // (IOHIDDevice.h). The 961- and 1013-byte feature reports pass whole.
    // Which IOReturn a cable pulled before or during this call gives is
    // not known.
    let result = IOHIDDeviceSetReport(device, type, CFIndex(id), bytes, bytes.count)
    lastIOReturn = result
    if let error = HIDFraming.error(for: result) {
      throw error
    }
  }

  private func finishStreams() {
    for continuation in subscribers.values {
      continuation.finish(throwing: TransportError.disconnected)
    }
    subscribers = [:]
    awaitingFirstReport = []
  }

  private func removeSubscriber(_ id: UUID) {
    subscribers[id] = nil
    awaitingFirstReport.remove(id)
  }

  /// Ends a stream that has had no report since it was made, so that
  /// `nextStatus()` cannot wait forever on a device that has gone quiet.
  private func expireIfSilent(_ id: UUID) {
    guard awaitingFirstReport.remove(id) != nil else { return }
    subscribers.removeValue(forKey: id)?.finish(throwing: TransportError.timedOut)
  }
}

// IOKit calls both on the transport's queue, which is the actor's executor,
// so `assumeIsolated` holds. The context is the retained `DeviceBox`.

private let inputReportCallback: IOHIDReportCallback = {
  context, result, _, _, _, report, reportLength in
  guard let context, result == kIOReturnSuccess else { return }
  let box = Unmanaged<DeviceBox>.fromOpaque(context).takeUnretainedValue()
  guard let transport = box.transport else { return }
  // Never past the buffer IOKit was given, whatever length it reports.
  let count = max(0, min(reportLength, box.inputBuffer.count))
  let bytes = Array(UnsafeBufferPointer(start: report, count: count))
  transport.assumeIsolated { $0.received(bytes) }
}

private let removalCallback: IOHIDCallback = { context, _, _ in
  guard let context else { return }
  let box = Unmanaged<DeviceBox>.fromOpaque(context).takeUnretainedValue()
  box.transport?.assumeIsolated { $0.removed() }
}
