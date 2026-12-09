import Foundation
import QuadroKit

/// One status report per line. Values are the raw device integers; an empty
/// cell is a sensor input with nothing connected.
public enum StatusCSV {
  private static let channels = 1...4
  /// An unmapped word of the status report, logged because it may count
  /// config writes.
  private static let unmappedWordOffset = 0x0F

  public static let header: String = {
    let fixed = ["time_utc", "t_rel_s", "event", "serial", "firmware", "power_cycles"]
    let unmapped = ["status_0x0F_be16"]
    let temperatures = channels.map { "temp\($0)" }
    let fans = channels.flatMap { fan in
      ["power", "voltage", "current", "watts", "rpm", "flags"].map { "fan\(fan)_\($0)" }
    }
    let controllers = channels.flatMap { controller in
      ["in_offset", "out_offset", "scale", "output"].map { "ctl\(controller)_\($0)" }
    }
    // The strip's readings as raw numbers: what they mean is not known.
    let strip = ["strip_level", "strip_level_scale", "strip_scale", "strip_state"]
    return (fixed + unmapped + temperatures + fans + controllers + strip).joined(separator: ",")
  }()

  /// The power-cycle counter of the last status row of a CSV this type
  /// wrote; `nil` when no row has one. Marker rows have none.
  public static func lastPowerCycles(in csv: String) -> Int? {
    let lines = csv.split(separator: "\n", omittingEmptySubsequences: true)
    guard let header = lines.first,
      let column = header.split(separator: ",", omittingEmptySubsequences: false)
        .firstIndex(of: "power_cycles")
    else { return nil }
    for line in lines.dropFirst().reversed() {
      let cells = line.split(separator: ",", omittingEmptySubsequences: false)
      if cells.indices.contains(column), let count = Int(cells[column]) {
        return count
      }
    }
    return nil
  }

  /// `event` marks what the bench did at this sample; it must not hold a comma.
  public static func row(
    _ status: StatusReport, at time: Date, since start: Date, event: String
  ) -> String {
    let bytes = status.bytes
    let unmappedWord =
      Int(bytes[unmappedWordOffset]) << 8 | Int(bytes[unmappedWordOffset + 1])

    var cells = stamp(time, since: start, event: event)
    cells += [status.serial, String(status.firmware), String(status.powerCycles)]
    cells.append(String(unmappedWord))
    cells += status.temperatures.map { $0.map(String.init) ?? "" }
    for fan in status.fans {
      cells += [fan.power, fan.voltage, fan.current, fan.watts, fan.rpm, Int(fan.flags)]
        .map(String.init)
    }
    for controller in status.controllers {
      cells += [
        controller.inputOffset, controller.outputOffset, controller.scale, controller.output,
      ].map(String.init)
    }
    let strip = status.strip
    cells += [strip.level, strip.levelScale, strip.scale, strip.state].map(String.init)
    return cells.joined(separator: ",")
  }

  /// A row for something the bench did between two status reports: the
  /// time and the event, every status cell empty.
  public static func marker(at time: Date, since start: Date, event: String) -> String {
    let cells = stamp(time, since: start, event: event)
    let columns = header.split(separator: ",").count
    return (cells + [String](repeating: "", count: columns - cells.count)).joined(separator: ",")
  }

  /// The first three cells of a row.
  private static func stamp(_ time: Date, since start: Date, event: String) -> [String] {
    [
      time.formatted(RunFolder.timeStyle),
      String(format: "%.3f", time.timeIntervalSince(start)),
      event,
    ]
  }
}
