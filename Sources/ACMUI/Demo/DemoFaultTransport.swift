import QuadroKit

/// A simulated device that fails on request, in the two ways the simulator
/// itself cannot: a names report that is not taken, and a config that reads
/// back differently once. Everything else is passed on to the simulator,
/// whose own faults (`SimulatedQuadro.inject`) work through it as before.
///
/// Nothing here touches a model: a fault changes what the transport
/// answers, and the session and the models find it out the way they would
/// on a device.
public actor DemoFaultTransport: QuadroTransport {
  public enum Fault: Sendable, Equatable {
    /// The next set of the names report is answered as taken and not passed
    /// on, so the device keeps the names it has: the names read back
    /// differ, before the save.
    case dropNamesSet
    /// From the `occurrence`-th read of the config on, counted from 1 and
    /// from now, every read answers a valid report with Fan 1's maximum
    /// power changed: 100 %, or 90 % when it is 100 %. What the simulator
    /// holds is not touched. In a write of settings the config is read
    /// three times (what the device holds, the read-back before the save,
    /// the read-back after it), so 2 fails before the save and 3 after it.
    ///
    /// It lasts until `clearFaults()`, like a device that stored something
    /// else than it was sent: the read the model makes after the failure
    /// answers the same way. Clear it before a retry or a restore that is
    /// to succeed.
    case alterConfigRead(from: Int)
  }

  private static let fullPower = 10000
  private static let reducedPower = 9000

  private let simulator: SimulatedQuadro
  /// Gives the simulator its readings. Every call waits for it, so no
  /// report leaves before the readings are in place.
  private let bench: Task<Void, Never>?
  /// Called at the start of every set of a report, in the caller's task.
  private let beforeSet: @Sendable () -> Void
  private var dropsNextNamesSet = false
  /// How many config reads are left before the first altered one; 0 once
  /// every read is altered, `nil` without the fault.
  private var configReadsBeforeAltered: Int?

  /// With `readings`, the simulator measures them from this transport's
  /// first answer on: they are set in the background from here, and every
  /// call waits for that. Whoever sets a reading on the simulator itself
  /// before the first call races with it and can be overwritten.
  public init(_ simulator: SimulatedQuadro, readings: DemoReadings? = nil) {
    self.init(simulator, readings: readings, beforeSet: {})
  }

  init(
    _ simulator: SimulatedQuadro, readings: DemoReadings?,
    beforeSet: @escaping @Sendable () -> Void
  ) {
    self.simulator = simulator
    self.beforeSet = beforeSet
    self.bench = readings.map { readings in
      Task {
        for (sensor, temperature) in readings.temperatures.prefix(4).enumerated() {
          await simulator.setTemperature(temperature, sensor: sensor)
        }
        for fan in readings.emptyChannels.sorted() where (0...3).contains(fan) {
          await simulator.setFanPresent(false, fan: fan)
        }
      }
    }
  }

  public func inject(_ fault: Fault) {
    switch fault {
    case .dropNamesSet:
      dropsNextNamesSet = true
    case .alterConfigRead(let occurrence):
      precondition(occurrence >= 1, "config reads are counted from 1")
      configReadsBeforeAltered = occurrence - 1
    }
  }

  /// Arms one of the simulator's own faults, the timing faults among them:
  /// reads refused after a set, a set that hangs, a device that stops
  /// answering.
  public func injectDeviceFault(_ fault: SimulatedQuadro.Fault) async {
    await simulator.inject(fault)
  }

  /// Lets a set that the simulator holds (`hangNextSet`) return.
  public func releaseHungSet() async {
    await simulator.releaseHungSet()
  }

  /// Moves the simulator's clock on, which its timing faults go by.
  public func advanceDeviceClock(by duration: Duration) async {
    await simulator.advance(by: duration)
  }

  /// Drops every injected fault that has not fired yet. The simulator's own
  /// faults are its own to clear.
  public func clearFaults() {
    dropsNextNamesSet = false
    configReadsBeforeAltered = nil
  }

  // MARK: - QuadroTransport

  public func getFeatureReport(id: UInt8, length: Int) async throws -> [UInt8] {
    await bench?.value
    let report = try await simulator.getFeatureReport(id: id, length: length)
    guard id == Report.config, let before = configReadsBeforeAltered else { return report }
    guard before == 0 else {
      configReadsBeforeAltered = before - 1
      return report
    }
    return try Self.altered(report)
  }

  public func setFeatureReport(_ bytes: [UInt8]) async throws {
    beforeSet()
    await bench?.value
    if dropsNextNamesSet, bytes.first == Report.names {
      dropsNextNamesSet = false
      return
    }
    try await simulator.setFeatureReport(bytes)
  }

  public func setOutputReport(_ bytes: [UInt8]) async throws {
    await bench?.value
    try await simulator.setOutputReport(bytes)
  }

  public func statusReports() async -> AsyncThrowingStream<[UInt8], any Error> {
    await bench?.value
    return await simulator.statusReports()
  }

  // MARK: - Private

  /// `report` with Fan 1's maximum power changed and the checksum made to
  /// match, so that it decodes and the difference can be named. Throws the
  /// `ReportError` of a read that is not a whole, valid config, which
  /// cannot be altered: the fault is never dropped without a word.
  private static func altered(_ report: [UInt8]) throws -> [UInt8] {
    var blob = try ConfigBlob(validating: report)
    var config = blob.decode()
    let maximum = config.fans[0].setup.maxPower
    config.fans[0].setup.maxPower = maximum == fullPower ? reducedPower : fullPower
    try blob.apply(config)
    return blob.bytes
  }
}
