/// An in-memory QUADRO: it stores config and names like the device, derives
/// its status report from the live config, and can be made to fail on demand.
public actor SimulatedQuadro: QuadroTransport {
  public enum Fault: Sendable {
    /// The next `setFeatureReport` throws and changes nothing.
    case failNextSet
    /// The next save throws and saves nothing.
    case failNextSave
    /// The next `setFeatureReport` succeeds; after it the device is gone
    /// until `reconnect()`.
    case disconnectAfterNextSet
    /// The next read of the config returns it with one byte damaged.
    case corruptNextConfigRead
    /// Sets succeed but change nothing, until `clearFaults()`.
    case ignoreWrites
    /// After every set of a report, or every save, the next `count` reads
    /// are refused, whatever the time, until `clearFaults()`. `.set` is
    /// what a device did to a read 2 ms after a set; `.save` has not been
    /// observed and is here so that a caller can be held to the same care
    /// there.
    case refuseReads(count: Int, after: Trigger)
    /// A read less than this long after a set or a save, by the simulator's
    /// clock (`advance(by:)`), is refused, until `clearFaults()`.
    case refuseReadsWithin(Duration)
    /// The next `setFeatureReport` does not return until
    /// `releaseHungSet()`, or until the clock has moved on by `for`; then
    /// it throws `.timedOut`, as the one set that hung on a device did
    /// after 5 s. With `taking` the report is stored before the call hangs;
    /// `hungSet` says which it was. The call does not notice cancellation.
    case hangNextSet(taking: Bool, for: Duration? = nil)
    /// A set that arrives less than `within` after a set, a save or a
    /// refused read, with no read answered in between, throws `.timedOut`
    /// and changes nothing, and from then on every read, set and save is
    /// refused until `powerCycle()`; status reports go on. A device did
    /// this after four sets begun within 19 ms. That a power cycle ends it, and that
    /// the save is refused too, are assumptions.
    case wedgeOnSet(within: Duration)
  }

  /// Which stored lighting the LEDs show: a device's LEDs may change only
  /// when a set is saved, or already at the set.
  public enum LightsFollow: Sendable, Equatable { case theSave, theSet }

  /// What a `refuseReads(count:after:)` counts from.
  public enum Trigger: Sendable, Equatable { case set, save }

  /// One call that reached the simulator, answered or not: every read,
  /// set and output report, also one made while the device is gone and
  /// one it has no answer for.
  public struct Event: Sendable, Equatable {
    /// As in `log`: "get 0x03", "set 0x08", "save". An output report that
    /// is not the save is "output", and a read of a report the device
    /// does not have is "get 0x" and its ID.
    public var name: String
    /// The simulator's clock when it arrived.
    public var at: Duration
    /// Whether it was answered without an error. A set that hung is not.
    public var answered: Bool
  }

  /// The set that `hangNextSet` held.
  public struct HungSet: Sendable, Equatable {
    public var reportID: UInt8
    /// Whether the device stored the report before the call hung.
    public var taken: Bool
    /// Whether the call has returned (by throwing `.timedOut`).
    public var released: Bool
  }

  /// What a device answered a refused control request with.
  public static let refusedRequest = TransportError.rejected("IOReturn 0xe0005000")

  private typealias StatusContinuation = AsyncThrowingStream<[UInt8], any Error>.Continuation

  private static let channels = 0..<4
  private static let fanStride = 13
  private static let controllerStride = 8
  private static let notConnected: Int16 = 0x7FFF
  private static let fullOutput = 10000
  /// The strip's readings in a status report of a device at rest: level,
  /// level scale, scale and state.
  private static let stripAtRest = StripReading(
    level: 5000, levelScale: 10000, scale: 255, state: 0)
  /// A payload byte of the config report, damaged by `corruptNextConfigRead`.
  private static let corruptedOffset = 3

  private var liveConfig: ConfigBlob
  private var savedConfig: ConfigBlob
  private var liveNames: NameTable
  private var savedNames: NameTable

  private let serial: (UInt16, UInt16)
  private let firmware: UInt16
  private let lightsFollow: LightsFollow
  private var powerCycles: UInt32 = 134
  /// What each sensor measures, before the configured offset; `nil` is unplugged.
  private var temperatures: [Int?] = [3269, nil, nil, nil]
  /// Whether a fan is connected to each channel.
  private var fanPresent = [Bool](repeating: true, count: 4)

  private var failNextSet = false
  private var failNextSave = false
  private var disconnectAfterNextSet = false
  private var corruptNextConfigRead = false
  private var ignoreWrites = false
  private var isDisconnected = false

  private var elapsed = Duration.zero
  private var refusedReadsAfter: [Trigger: Int] = [:]
  private var readsToRefuse = 0
  private var refusalWindow: Duration?
  private var wedgeWindow: Duration?
  private var armedHang: (taking: Bool, duration: Duration?)?
  private var hang: (waiter: CheckedContinuation<Void, Never>, until: Duration?)?
  /// When the last set or save arrived.
  private var lastSetAt: Duration?
  /// When the last set, save or refused read arrived, if no read was
  /// answered since.
  private var unsettledSince: Duration?

  private var subscribers: [Int: StatusContinuation] = [:]
  private var nextSubscriberID = 0

  /// The config and name traffic that succeeded, oldest first.
  public private(set) var log: [String] = []
  /// Every read, set and save that arrived while connected, oldest first,
  /// with the simulator's clock.
  public private(set) var events: [Event] = []
  /// The last set that `hangNextSet` held; `nil` when none has.
  public private(set) var hungSet: HungSet?
  /// A `wedgeOnSet` has fired: nothing is answered until `powerCycle()`.
  public private(set) var isWedged = false

  /// `config` and `names` must be valid reports, and `serial` two numbers
  /// of at most 65535 joined by a hyphen.
  public init(
    config: [UInt8], names: [UInt8], serial: String = "01234-56789", firmware: Int = 1034,
    lightsFollow: LightsFollow = .theSave
  ) {
    guard let config = try? ConfigBlob(validating: config) else {
      preconditionFailure("the simulated config is not a valid report 0x03")
    }
    guard let names = try? NameTable(validating: names) else {
      preconditionFailure("the simulated names are not a valid report 0x08")
    }
    let parts = serial.split(separator: "-", omittingEmptySubsequences: false)
    let halves = parts.compactMap { UInt16($0) }
    precondition(
      parts.count == 2 && halves.count == 2,
      "serial \(serial) is not two numbers of at most 65535")
    guard let firmware = UInt16(exactly: firmware) else {
      preconditionFailure("firmware \(firmware) does not fit the status report")
    }
    self.liveConfig = config
    self.savedConfig = config
    self.liveNames = names
    self.savedNames = names
    self.serial = (halves[0], halves[1])
    self.firmware = firmware
    self.lightsFollow = lightsFollow
  }

  // MARK: - Test controls

  public func inject(_ fault: Fault) {
    switch fault {
    case .failNextSet: failNextSet = true
    case .failNextSave: failNextSave = true
    case .disconnectAfterNextSet: disconnectAfterNextSet = true
    case .corruptNextConfigRead: corruptNextConfigRead = true
    case .ignoreWrites: ignoreWrites = true
    case .refuseReads(let count, let trigger):
      precondition(count >= 0, "a count of reads cannot be negative")
      refusedReadsAfter[trigger] = count
    case .refuseReadsWithin(let window): refusalWindow = window
    case .hangNextSet(let taking, let duration): armedHang = (taking, duration)
    case .wedgeOnSet(let window): wedgeWindow = window
    }
  }

  /// Drops every injected fault that has not fired yet. A device that has
  /// already disconnected stays so until `reconnect()`, a set that hangs
  /// until it is released, and a wedged device until `powerCycle()`.
  public func clearFaults() {
    refusedReadsAfter = [:]
    readsToRefuse = 0
    refusalWindow = nil
    wedgeWindow = nil
    armedHang = nil
    failNextSet = false
    failNextSave = false
    disconnectAfterNextSet = false
    corruptNextConfigRead = false
    ignoreWrites = false
  }

  /// Plugs the device back in after `disconnectAfterNextSet`. Status streams
  /// that ended stay ended; subscribe again.
  public func reconnect() {
    isDisconnected = false
  }

  public func clearLog() {
    log = []
  }

  /// The stored lighting the LEDs would show now: that of the saved config,
  /// or of the live one, as `lightsFollow` says. Nothing is drawn.
  public var shownLighting: Lighting {
    switch lightsFollow {
    case .theSave: savedConfig.decodeLighting()
    case .theSet: liveConfig.decodeLighting()
    }
  }

  /// The simulator's clock: time since it was made, moved only by
  /// `advance(by:)`.
  public var now: Duration { elapsed }

  /// Moves the simulator's clock on. A test's `sleep` calls this with what
  /// it was asked to sleep, so the timing faults see the pauses a session
  /// makes and no wall clock is involved.
  public func advance(by duration: Duration) {
    elapsed += duration
    if let until = hang?.until, elapsed >= until { releaseHungSet() }
  }

  /// Lets the set that `hangNextSet` holds return, by throwing `.timedOut`.
  /// Does nothing when none hangs.
  public func releaseHungSet() {
    guard let hang else { return }
    self.hang = nil
    hungSet?.released = true
    hang.waiter.resume()
  }

  /// What `sensor` (0...3) measures, ×0.01 °C, before the configured offset;
  /// `nil` unplugs it.
  public func setTemperature(_ centiDegrees: Int?, sensor: Int) {
    precondition(Self.channels.contains(sensor), "sensor \(sensor) is outside 0...3")
    temperatures[sensor] = centiDegrees
    publishStatus()
  }

  /// A channel (0...3) with no fan: its status reports 0 rpm, 0 mA and 0 W,
  /// while power and voltage stay as driven. Every channel starts with a fan.
  ///
  /// 0 rpm and 0 mA are what the empty channels of the bench read. Their
  /// power read 100 % in most reads, for a cause that is not
  /// established; that is not modelled.
  public func setFanPresent(_ present: Bool, fan: Int) {
    precondition(Self.channels.contains(fan), "fan \(fan) is outside 0...3")
    fanPresent[fan] = present
    publishStatus()
  }

  /// Removes and restores power: unsaved config and names are lost.
  public func powerCycle() {
    isWedged = false
    readsToRefuse = 0
    lastSetAt = nil
    unsettledSince = nil
    liveConfig = savedConfig
    liveNames = savedNames
    powerCycles += 1
    publishStatus()
  }

  // MARK: - QuadroTransport

  public func getFeatureReport(id: UInt8, length: Int) throws -> [UInt8] {
    let name =
      switch id {
      case Report.config: "get 0x03"
      case Report.names: "get 0x08"
      default: "get 0x" + String(id, radix: 16, uppercase: true)
      }
    try checkConnected(for: name)
    guard length > 0 else {
      events.append(Event(name: name, at: elapsed, answered: false))
      throw TransportError.rejected("bad length")
    }
    guard id == Report.config || id == Report.names else {
      events.append(Event(name: name, at: elapsed, answered: false))
      throw TransportError.rejected("unknown report ID")
    }
    if isRefusingReads() {
      unsettledSince = elapsed
      events.append(Event(name: name, at: elapsed, answered: false))
      throw Self.refusedRequest
    }
    unsettledSince = nil
    events.append(Event(name: name, at: elapsed, answered: true))
    var report: [UInt8]
    switch id {
    case Report.config:
      report = liveConfig.bytes
      if corruptNextConfigRead {
        corruptNextConfigRead = false
        report[Self.corruptedOffset] ^= 0xFF
      }
      log.append("get 0x03")
    case Report.names:
      report = liveNames.bytes
      log.append("get 0x08")
    default:
      preconditionFailure("report IDs were checked above")
    }
    // Like the device, never more than the report holds.
    return Array(report.prefix(length))
  }

  public func setFeatureReport(_ bytes: [UInt8]) async throws {
    let name = bytes.first == Report.names ? "set 0x08" : "set 0x03"
    try checkConnected(for: name)
    do {
      try arrive(setOrSave: name)
      if failNextSet {
        failNextSet = false
        throw TransportError.rejected("injected")
      }
      if let armedHang {
        self.armedHang = nil
        try await hangSet(bytes, taking: armedHang.taking, for: armedHang.duration)
      }
      try take(bytes)
    } catch {
      events.append(Event(name: name, at: lastSetAt ?? elapsed, answered: false))
      throw error
    }
    events.append(Event(name: name, at: elapsed, answered: true))
    log.append(name)
    readsToRefuse = refusedReadsAfter[.set] ?? 0
    if disconnectAfterNextSet {
      disconnectAfterNextSet = false
      disconnect()
    } else {
      publishStatus()
    }
  }

  public func setOutputReport(_ bytes: [UInt8]) throws {
    // Other bytes than the save are on record under a name of their own.
    let name = bytes == Report.save ? "save" : "output"
    try checkConnected(for: name)
    guard bytes == Report.save else {
      events.append(Event(name: name, at: elapsed, answered: false))
      throw TransportError.rejected("unknown output report")
    }
    do {
      try arrive(setOrSave: "save")
      if failNextSave {
        failNextSave = false
        throw TransportError.rejected("injected")
      }
    } catch {
      events.append(Event(name: "save", at: elapsed, answered: false))
      throw error
    }
    savedConfig = liveConfig
    savedNames = liveNames
    events.append(Event(name: "save", at: elapsed, answered: true))
    log.append("save")
    readsToRefuse = refusedReadsAfter[.save] ?? 0
    publishStatus()
  }

  public func statusReports() -> AsyncThrowingStream<[UInt8], any Error> {
    let (stream, continuation) = AsyncThrowingStream.makeStream(
      of: [UInt8].self, throwing: (any Error).self, bufferingPolicy: .bufferingNewest(1))
    guard !isDisconnected else {
      continuation.finish(throwing: TransportError.disconnected)
      return stream
    }
    let id = nextSubscriberID
    nextSubscriberID += 1
    subscribers[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeSubscriber(id) }
    }
    continuation.yield(statusBytes())
    return stream
  }

  // MARK: - Timing faults

  private func isRefusingReads() -> Bool {
    if isWedged { return true }
    if readsToRefuse > 0 {
      readsToRefuse -= 1
      return true
    }
    if let refusalWindow, let lastSetAt, elapsed - lastSetAt < refusalWindow { return true }
    return false
  }

  /// Notes that a set or a save has arrived, and throws what a wedged
  /// device, or one this request wedges, answers it with.
  private func arrive(setOrSave name: String) throws {
    let unsettled = unsettledSince
    lastSetAt = elapsed
    unsettledSince = elapsed
    if isWedged { throw Self.refusedRequest }
    if name != "save", let wedgeWindow, let unsettled, elapsed - unsettled < wedgeWindow {
      isWedged = true
      throw TransportError.timedOut
    }
  }

  /// Holds the calling set until it is released, then throws `.timedOut`.
  private func hangSet(_ bytes: [UInt8], taking: Bool, for duration: Duration?) async throws {
    if taking {
      try take(bytes)
      publishStatus()
    }
    hungSet = HungSet(reportID: bytes.first ?? 0, taken: taking, released: false)
    await withCheckedContinuation { waiter in
      hang = (waiter, duration.map { elapsed + $0 })
    }
    throw TransportError.timedOut
  }

  /// Stores a set report as the live config or names, unless sets are
  /// ignored. Rejecting a malformed report is an assumption: whether the
  /// real device refuses a wrong length, ID or checksum is not known.
  private func take(_ bytes: [UInt8]) throws {
    do {
      if bytes.first == Report.names {
        let names = try NameTable(validating: bytes)
        if !ignoreWrites { liveNames = names }
      } else {
        let config = try ConfigBlob(validating: bytes)
        if !ignoreWrites { liveConfig = config }
      }
    } catch {
      throw TransportError.rejected(Self.reason(error))
    }
  }

  // MARK: - Connection and streams

  /// A call named `name` made while the device is gone is on record as
  /// not answered, and throws.
  private func checkConnected(for name: String) throws {
    guard isDisconnected else { return }
    events.append(Event(name: name, at: elapsed, answered: false))
    throw TransportError.disconnected
  }

  private func disconnect() {
    isDisconnected = true
    for continuation in subscribers.values {
      continuation.finish(throwing: TransportError.disconnected)
    }
    subscribers = [:]
  }

  private func removeSubscriber(_ id: Int) {
    subscribers[id] = nil
  }

  private func publishStatus() {
    guard !isDisconnected else { return }
    let status = statusBytes()
    for continuation in subscribers.values {
      continuation.yield(status)
    }
  }

  private static func reason(_ error: ReportError) -> String {
    switch error {
    case .wrongLength: "wrong length"
    case .wrongReportID: "wrong report ID"
    case .badChecksum: "bad checksum"
    case .unknownStructure: "unknown structure"
    }
  }

  // MARK: - Status

  /// The status report (0x01) the device would send for the live config.
  private func statusBytes() -> [UInt8] {
    let config = liveConfig.decode()
    let sensors = Self.channels.map { sensor in
      temperatures[sensor].map { $0 + config.sensorOffsets[sensor] }
    }

    var report = [UInt8](repeating: 0, count: StatusReport.size)
    report[0] = StatusReport.reportID
    report.setBE16(0x0003, at: 1)
    report.setBE16(serial.0, at: StatusReport.Offset.serial)
    report.setBE16(serial.1, at: StatusReport.Offset.serial + 2)
    report.setBE16(firmware, at: StatusReport.Offset.firmware)
    report.setBE32(powerCycles, at: StatusReport.Offset.powerCycles)

    for channel in Self.channels {
      // A temperature that does not fit reads as the not-connected marker.
      let raw = sensors[channel].map { Int16(clamping: $0) } ?? Self.notConnected
      report.setBE16(UInt16(bitPattern: raw), at: StatusReport.Offset.temperatures + 2 * channel)

      let drive = Self.drive(fan: channel, config: config, sensors: sensors)
      func set(_ value: Int, at offset: Int) {
        report.setBE16(UInt16(clamping: value), at: offset)
      }

      let power = Int(UInt16(clamping: drive.power))
      let voltage = power > 0 ? 1204 : 0
      let current = fanPresent[channel] ? power * 321 / 10000 : 0
      let fan = StatusReport.Offset.fans + Self.fanStride * channel
      set(power, at: fan)
      set(voltage, at: fan + 2)
      set(current, at: fan + 4)
      set(voltage * current / 1000, at: fan + 6)
      set(fanPresent[channel] ? power * 2450 / 10000 : 0, at: fan + 8)

      // Input offset and output offset stay 0: no controller override.
      let controller = StatusReport.Offset.controllers + Self.controllerStride * channel
      set(1000, at: controller + 4)
      set(drive.output, at: controller + 6)
    }

    let strip = StatusReport.Offset.strip
    report.setBE16(UInt16(clamping: Self.stripAtRest.level), at: strip)
    report.setBE16(UInt16(clamping: Self.stripAtRest.levelScale), at: strip + 2)
    report[strip + 4] = UInt8(clamping: Self.stripAtRest.scale)
    report.setBE16(UInt16(clamping: Self.stripAtRest.state), at: strip + 5)
    return report
  }

  /// The controller output and fan power of one channel, both ×0.01 %.
  private static func drive(
    fan: Int, config: QuadroConfig, sensors: [Int?]
  ) -> (output: Int, power: Int) {
    let setup = config.fans[fan].setup
    let fallback = (output: 0, power: setup.fallbackPower)
    guard let controller = resolvedController(fan: fan, config: config) else {
      return fallback
    }

    switch controller.mode {
    case .powerPreset:
      // Not scaled by min..max, and no source involved.
      return (controller.presetPower, controller.presetPower)

    case .curve:
      guard let temperature = sourceTemperature(controller, sensors) else { return fallback }
      // The startup temperature is not modelled: its effect on the output
      // is unproven.
      let output = interpolate(controller.curve, at: temperature)
      return (output, scaled(output, setup))

    case .targetTemperature:
      guard let temperature = sourceTemperature(controller, sensors) else { return fallback }
      // A two-point stand-in for the PID loop, and an assumption that min..max
      // applies in this mode.
      let output = temperature < controller.targetTemperature ? 0 : fullOutput
      if output == 0 && !setup.holdMinPower {
        return (0, 0)  // the fan is taken to stop
      }
      return (output, scaled(output, setup))

    case .follow, .unknown:
      return fallback
    }
  }

  /// The controller that drives `fan`: its own, or its leader's when it
  /// follows another fan. `nil` when it follows itself, a fan that does
  /// not exist, or another follower.
  private static func resolvedController(fan: Int, config: QuadroConfig) -> Controller? {
    let own = config.fans[fan].controller
    guard case .follow(let leader) = own.mode else { return own }
    guard leader != fan, channels.contains(leader) else { return nil }
    let leading = config.fans[leader].controller
    if case .follow = leading.mode { return nil }
    return leading
  }

  /// The status temperature of the controller's source; `nil` when the
  /// source is not a sensor or that sensor is not connected.
  private static func sourceTemperature(_ controller: Controller, _ sensors: [Int?]) -> Int? {
    guard case .sensor(let sensor) = controller.source, channels.contains(sensor) else {
      return nil
    }
    return sensors[sensor]
  }

  /// Piecewise-linear between the curve points, clamped to the first and
  /// last point, rounded to nearest.
  private static func interpolate(_ curve: Curve, at temperature: Int) -> Int {
    let points = zip(curve.temperatures, curve.outputs).map { (temperature: $0, output: $1) }
    guard let first = points.first, let last = points.last else { return 0 }
    if temperature <= first.temperature { return first.output }
    if temperature >= last.temperature { return last.output }
    for (low, high) in zip(points, points.dropFirst())
    where low.temperature <= temperature && temperature < high.temperature {
      let rise = (high.output - low.output) * (temperature - low.temperature)
      return low.output + divideRounding(rise, by: high.temperature - low.temperature)
    }
    return last.output  // temperatures out of order: no segment holds the value
  }

  /// min + output × (max − min) / 100 %, with the fan's own min and max.
  private static func scaled(_ output: Int, _ setup: FanSetup) -> Int {
    setup.minPower + divideRounding(output * (setup.maxPower - setup.minPower), by: fullOutput)
  }

  /// `dividend / divisor` rounded to nearest, halves up; `divisor` is positive.
  private static func divideRounding(_ dividend: Int, by divisor: Int) -> Int {
    let (quotient, remainder) = (2 * dividend + divisor).quotientAndRemainder(
      dividingBy: 2 * divisor)
    return remainder < 0 ? quotient - 1 : quotient
  }
}

/// A device list that a test or a preview changes by hand.
public actor SimulatedDeviceProvider: QuadroDeviceProvider {
  private var devices: [AttachedDevice]
  private var subscribers: [Int: AsyncStream<[AttachedDevice]>.Continuation] = [:]
  private var nextSubscriberID = 0

  public init(_ devices: [AttachedDevice] = []) {
    self.devices = devices
  }

  /// Adds `device`, or replaces the attached device with the same serial.
  public func attach(_ device: AttachedDevice) {
    if let index = devices.firstIndex(where: { $0.id == device.id }) {
      devices[index] = device
    } else {
      devices.append(device)
    }
    publish()
  }

  public func detach(serial: String) {
    devices.removeAll { $0.id == serial }
    publish()
  }

  public func attachedDevices() -> AsyncStream<[AttachedDevice]> {
    let (stream, continuation) = AsyncStream.makeStream(
      of: [AttachedDevice].self, bufferingPolicy: .bufferingNewest(1))
    let id = nextSubscriberID
    nextSubscriberID += 1
    subscribers[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeSubscriber(id) }
    }
    continuation.yield(devices)
    return stream
  }

  private func removeSubscriber(_ id: Int) {
    subscribers[id] = nil
  }

  private func publish() {
    for continuation in subscribers.values {
      continuation.yield(devices)
    }
  }
}
