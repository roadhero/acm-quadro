import QuadroKit

/// One editable setting of a fan channel. Curve points are 0...15.
public enum FanField: Hashable, Sendable {
  case name, mode, presetPower, source, targetTemperature, p, i, d, resetTime, hysteresis
  case startupTemperature
  case curveTemperature(point: Int)
  case curveOutput(point: Int)
  case holdMinPower, startBoost, minPower, maxPower, fallbackPower, chartMaxRPM

  static let curvePoints = 0...15

  /// Every field of one fan, in the order of the cases above.
  static let all: [FanField] =
    [
      .name, .mode, .presetPower, .source, .targetTemperature, .p, .i, .d, .resetTime,
      .hysteresis, .startupTemperature,
    ]
    + curvePoints.map { .curveTemperature(point: $0) }
    + curvePoints.map { .curveOutput(point: $0) }
    + [.holdMinPower, .startBoost, .minPower, .maxPower, .fallbackPower, .chartMaxRPM]
}

/// One editable setting of a device: a field of the config report or a name
/// of the name table. Fans and sensors are indexed 0...3.
public enum FieldID: Hashable, Sendable {
  case fan(Int, FanField)
  case sensorOffset(Int)
  case sensorName(Int)

  static let channels = 0...3

  /// Every field, in page order: fans 0...3, then the sensor offsets, then
  /// the sensor names.
  public static let all: [FieldID] =
    channels.flatMap { fan in FanField.all.map { FieldID.fan(fan, $0) } }
    + channels.map { .sensorOffset($0) }
    + channels.map { .sensorName($0) }
}

/// The value of a field. Numbers are raw device integers.
public enum FieldValue: Equatable, Sendable {
  case number(Int)
  case flag(Bool)
  case mode(FanMode)
  case source(ControllerSource)
  case text(String)
}
