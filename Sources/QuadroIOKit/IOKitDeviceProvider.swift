import Dispatch
import Foundation
import IOKit
import IOKit.hid
import QuadroKit

/// An attached QUADRO with what IOKit knows about it.
public struct IOKitDeviceInfo: Sendable {
  /// As printed on the device: `09090-10101`.
  public var serial: String
  /// `kIOHIDLocationIDKey`: the USB port, stable across replugs; 0 if missing.
  public var locationID: Int
  public var transport: IOKitQuadroTransport
}

/// Which of the attached devices a caller means.
enum DeviceSelection {
  /// The index into `serials` of the device to use, or `nil` when it is not
  /// attached yet. Without `wanted` the only device is meant, and several
  /// are an error.
  static func index(serials: [String], wanted: String?) throws(TransportError) -> Int? {
    if let wanted {
      return serials.firstIndex(of: wanted)
    }
    guard serials.count <= 1 else {
      throw .rejected("\(serials.count) devices attached, pass --serial")
    }
    return serials.isEmpty ? nil : 0
  }
}

/// What the manager's C callbacks and cancel handler need. Its address is
/// the callback context, kept alive by one extra retain from registration
/// until the cancel handler has run.
///
/// Every access happens on the provider's queue: inside the actor, in a
/// callback IOKit delivers there, or in the `queue.sync` of `init`.
private final class ManagerBox {
  weak var provider: IOKitDeviceProvider?
  /// `nil` once the cancel handler has run.
  private(set) var manager: IOHIDManager?
  private var cancelRequested = false

  init(manager: IOHIDManager) {
    self.manager = manager
  }

  /// Asks IOKit to stop calling back; the cancel handler follows on the queue.
  func cancel() {
    guard !cancelRequested, let manager else { return }
    cancelRequested = true
    IOHIDManagerCancel(manager)
  }

  /// The cancel handler's work, and nobody else's.
  func tearDown() {
    manager = nil
  }
}

/// Finds QUADROs with an `IOHIDManager` and opens a transport for each.
///
/// The manager only discovers: it is never opened, and each transport makes
/// its own `IOHIDDevice` on its own queue. The actor runs on a private serial
/// dispatch queue that is also the manager's queue, so the matching and
/// removal callbacks arrive already isolated to the actor.
public actor IOKitDeviceProvider: QuadroDeviceProvider {
  private enum Match {
    static let vendorID = 0x0C70
    static let productID = 0xF00D
    static let usagePage = 0xFF00
    static let usage = 0x01
  }

  private let queue: DispatchSerialQueue
  private let box: ManagerBox
  private var devices = DeviceTable<IOKitQuadroTransport>()
  private var listeners: [UUID: AsyncStream<[AttachedDevice]>.Continuation] = [:]
  private var waiters: [UUID: AsyncStream<[IOKitDeviceInfo]>.Continuation] = [:]

  public nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  /// A provider on a queue of its own.
  ///
  /// It only hands on to the initialiser below, which is private, and
  /// that is on purpose. An actor that runs on its own queue and has an
  /// isolated deinit must not have an initialiser that does the
  /// initialising itself and can be seen from another module: a module
  /// that calls one stops its own optimised build with "circular
  /// reference", the compiler asking for the isolation of this deinit
  /// while it works on the caller. Private, because a build with testing
  /// enabled lets other modules see what is internal.
  public init() {
    self.init(queue: DispatchSerialQueue(label: "QuadroIOKit.provider"))
  }

  /// `queue` becomes the actor's executor and the manager's queue.
  private init(queue: DispatchSerialQueue) {
    // The empty option set is kIOHIDManagerOptionNone, which Swift does not import.
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions().rawValue)
    let box = ManagerBox(manager: manager)
    self.queue = queue
    self.box = box

    // If no device shows up, these four are the first thing to compare
    // with the device's properties.
    let matching: [String: Int] = [
      kIOHIDVendorIDKey: Match.vendorID,
      kIOHIDProductIDKey: Match.productID,
      kIOHIDDeviceUsagePageKey: Match.usagePage,
      kIOHIDDeviceUsageKey: Match.usage,
    ]

    // On the queue, so that no callback runs before the box knows the actor.
    queue.sync {
      box.provider = self
      let context = Unmanaged.passRetained(box).toOpaque()
      IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
      IOHIDManagerRegisterDeviceMatchingCallback(manager, deviceMatchedCallback, context)
      IOHIDManagerRegisterDeviceRemovalCallback(manager, deviceRemovedCallback, context)
      IOHIDManagerSetDispatchQueue(manager, queue)
      IOHIDManagerSetCancelHandler(manager) {
        box.tearDown()
        Unmanaged<ManagerBox>.fromOpaque(context).release()
      }
      IOHIDManagerActivate(manager)
    }
  }

  isolated deinit {
    for continuation in listeners.values { continuation.finish() }
    for continuation in waiters.values { continuation.finish() }
    box.cancel()
  }

  // MARK: - QuadroDeviceProvider

  public func attachedDevices() -> AsyncStream<[AttachedDevice]> {
    let (stream, continuation) = AsyncStream.makeStream(
      of: [AttachedDevice].self, bufferingPolicy: .bufferingNewest(1))
    let id = UUID()
    listeners[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeListener(id) }
    }
    continuation.yield(Self.attached(current()))
    return stream
  }

  // MARK: - Devices with their IOKit facts

  /// The attached devices whose serial is known, ordered by serial.
  public func current() -> [IOKitDeviceInfo] {
    devices.listed.map {
      IOKitDeviceInfo(serial: $0.serial, locationID: $0.locationID, transport: $0.transport)
    }
  }

  /// The device with `serial`, or the only device when `serial` is `nil`, as
  /// soon as it is attached. Throws `.timedOut` after `timeout`, and also
  /// when the waiting task is cancelled, since `TransportError` has no case
  /// for that; `.rejected` when `serial` is `nil` and several are attached.
  public func waitForDevice(serial: String?, timeout: Duration) async throws(TransportError)
    -> IOKitDeviceInfo
  {
    let id = UUID()
    let (lists, continuation) = AsyncStream.makeStream(
      of: [IOKitDeviceInfo].self, bufferingPolicy: .bufferingNewest(1))
    waiters[id] = continuation
    continuation.yield(current())
    let deadline = Task { [weak self] in
      try await Task.sleep(for: timeout)
      await self?.finishWaiter(id)
    }
    defer {
      deadline.cancel()
      finishWaiter(id)
    }

    for await list in lists {
      if let index = try DeviceSelection.index(serials: list.map(\.serial), wanted: serial) {
        return list[index]
      }
    }
    throw .timedOut
  }

  // MARK: - Callbacks

  /// From the matching callback, with what it read from the manager's device
  /// object. The transport opens its own. The serial property counts only
  /// in printed form (`ListedSerial`); a device with any other is listed
  /// once its first status report has said its serial.
  fileprivate func matched(service: io_service_t, locationID: Int?, serialProperty: String?) {
    guard !devices.contains(service: service) else { return }

    let transport: IOKitQuadroTransport
    do {
      transport = try IOKitQuadroTransport(service: service)
    } catch {
      Self.logLeftOut(service: service, reason: "open failed: \(error)")
      return
    }
    let isListed = devices.add(
      service: service, locationID: locationID, transport: transport,
      serialProperty: serialProperty)

    if isListed {
      publish()
    } else {
      Task { [weak self] in
        await self?.readSerial(service: service, transport: transport)
      }
    }
  }

  /// From the removal callback. How soon it fires for a pulled cable is not
  /// measured.
  fileprivate func removed(service: io_service_t) {
    guard let transport = devices.remove(service: service) else { return }
    Task { await transport.close() }
    publish()
  }

  // MARK: - Serial and subscribers

  /// For a device without a serial property in printed form: takes the
  /// serial from its first status report, or leaves the device out when
  /// none arrives.
  private func readSerial(service: io_service_t, transport: IOKitQuadroTransport) async {
    let serial: String
    do {
      serial = try await ListedSerial.fromStatus(of: transport)
    } catch {
      // The end of this device's attach job: whatever failed, it is left out.
      Self.logLeftOut(service: service, reason: "no serial: \(error)")
      devices.leaveOut(service: service, transport: transport)
      await transport.close()
      return
    }
    // The device may have been removed, or replaced, while the report was awaited.
    guard devices.setSerial(serial, service: service, transport: transport) else { return }
    publish()
  }

  private func publish() {
    let devices = current()
    let attached = Self.attached(devices)
    for continuation in listeners.values {
      continuation.yield(attached)
    }
    for continuation in waiters.values {
      continuation.yield(devices)
    }
  }

  private func removeListener(_ id: UUID) {
    listeners[id] = nil
  }

  private func finishWaiter(_ id: UUID) {
    waiters.removeValue(forKey: id)?.finish()
  }

  private static func attached(_ devices: [IOKitDeviceInfo]) -> [AttachedDevice] {
    devices.map { AttachedDevice(id: $0.serial, transport: $0.transport) }
  }

  private static func logLeftOut(service: io_service_t, reason: String) {
    let line = "QuadroIOKit: device left out service=0x\(String(service, radix: 16)) \(reason)\n"
    FileHandle.standardError.write(Data(line.utf8))
  }
}

// IOKit calls both on the provider's queue, which is the actor's executor,
// so `assumeIsolated` holds. The context is the retained `ManagerBox`. The
// manager's device object is read here and does not enter the actor.

private let deviceMatchedCallback: IOHIDDeviceCallback = { context, _, _, device in
  guard let context else { return }
  let box = Unmanaged<ManagerBox>.fromOpaque(context).takeUnretainedValue()
  guard let provider = box.provider else { return }
  let service = IOHIDDeviceGetService(device)
  let locationID =
    (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.intValue
  // The printed serial on the bench device; used only in that form.
  let serial = IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String
  provider.assumeIsolated {
    $0.matched(service: service, locationID: locationID, serialProperty: serial)
  }
}

private let deviceRemovedCallback: IOHIDDeviceCallback = { context, _, _, device in
  guard let context else { return }
  let box = Unmanaged<ManagerBox>.fromOpaque(context).takeUnretainedValue()
  let service = IOHIDDeviceGetService(device)
  box.provider?.assumeIsolated { $0.removed(service: service) }
}
