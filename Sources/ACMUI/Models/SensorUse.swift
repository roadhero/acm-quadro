import QuadroAppCore
import QuadroKit

/// The fans that read a sensor, followers included.
///
/// `Draft.fansUsing(sensor:)` lists the fans whose own controller reads the
/// sensor. A fan that follows one of them runs on that controller too, so
/// it is listed after its leader: "Fan 2, Fan 3 via Fan 2".
public enum SensorUse {
  /// One fan a sensor drives.
  public struct Reader: Equatable, Sendable {
    public var fan: Int
    /// The fan it follows, whose controller reads the sensor; `nil` for a
    /// fan with a controller of its own.
    public var leader: Int?

    public init(fan: Int, leader: Int?) {
      self.fan = fan
      self.leader = leader
    }
  }

  /// What stands for a sensor nothing reads.
  public static let noFan = "No fan"

  /// The fans in curve or target temperature mode with `sensor` as their
  /// source, each followed by the fans that follow it. A fan that follows
  /// a follower, or itself, is not listed: the draft blocks both, and
  /// neither runs on a controller that reads a sensor.
  public static func readers(of sensor: Int, in content: DraftContent) -> [Reader] {
    let fans = content.config.fans
    return fans.indices.flatMap { fan -> [Reader] in
      let controller = fans[fan].controller
      switch controller.mode.normalized {
      case .curve, .targetTemperature:
        guard controller.source.normalized == .sensor(sensor) else { return [] }
      case .powerPreset, .follow, .unknown:
        return []
      }
      let followers = fans.indices.filter { follower in
        follower != fan && fans[follower].controller.mode.normalized == .follow(fan: fan)
      }
      return [Reader(fan: fan, leader: nil)] + followers.map { Reader(fan: $0, leader: fan) }
    }
  }

  /// "Fan 2, Fan 3 via Fan 2"; "No fan" for a sensor nothing reads.
  public static func text(sensor: Int, in content: DraftContent) -> String {
    let readers = readers(of: sensor, in: content).map { reader in
      reader.leader.map { "\(FieldLabels.fan(reader.fan)) via \(FieldLabels.fan($0))" }
        ?? FieldLabels.fan(reader.fan)
    }
    return readers.isEmpty ? noFan : readers.joined(separator: ", ")
  }

  /// The cell as it is spoken: "Used by Fan 2, Fan 3 via Fan 2", "Used by
  /// no fan".
  public static func spoken(sensor: Int, in content: DraftContent) -> String {
    let text = text(sensor: sensor, in: content)
    return "Used by \(text == noFan ? "no fan" : text)"
  }
}
