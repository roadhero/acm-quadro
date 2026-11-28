import Observation
import QuadroKit

/// The recent temperatures of each sensor of each device, for the sparklines.
@MainActor @Observable public final class SensorHistory {
  /// How many samples are kept for one sensor. At one report a second
  /// with the sensor connected throughout that is two minutes; the Sensors
  /// page gives the count, which is true whatever the reports' pace.
  public nonisolated static let capacity = 120

  /// By serial, then by sensor: ×0.01 °C, oldest first.
  private var samples: [String: [[Int]]] = [:]
  /// The devices whose reports stopped: their next report starts anew.
  private var ended: Set<String> = []

  public init() {}

  /// Adds what `report` measured to the history of the device `serial`. A
  /// sensor that is not connected adds nothing, and leaves no gap.
  public func append(_ report: StatusReport, serial: String) {
    let temperatures = report.temperatures
    // What was measured before a gap is not part of the history on show.
    if ended.remove(serial) != nil { samples[serial] = nil }
    var sensors = samples[serial] ?? Array(repeating: [], count: temperatures.count)
    for (sensor, temperature) in temperatures.enumerated() {
      guard let temperature, sensors.indices.contains(sensor) else { continue }
      sensors[sensor].append(temperature)
      let surplus = sensors[sensor].count - Self.capacity
      if surplus > 0 { sensors[sensor].removeFirst(surplus) }
    }
    samples[serial] = sensors
  }

  /// The device `serial` went away: its reports have stopped. What it
  /// reported stays on show, as its last readings do, until it reports
  /// again; that report is then the first of a new history.
  public func endRun(serial: String) {
    guard samples[serial] != nil else { return }
    ended.insert(serial)
  }

  /// Drops the history of every device but those with `serials`: of the
  /// devices the app has forgotten.
  public func forget(allBut serials: [String]) {
    samples = samples.filter { serials.contains($0.key) }
    ended.formIntersection(serials)
  }

  /// The samples of one sensor (0-based), oldest first; none for a device
  /// or a sensor nothing was reported for.
  public func samples(serial: String, sensor: Int) -> [Int] {
    guard let sensors = samples[serial], sensors.indices.contains(sensor) else { return [] }
    return sensors[sensor]
  }
}
