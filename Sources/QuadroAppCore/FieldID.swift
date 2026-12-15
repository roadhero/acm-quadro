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

/// One editable setting of a lighting zone: a field of its stored record,
/// or its name. What a parameter, an option bit or a colour slot means
/// depends on the zone's effect.
public enum LightField: Hashable, Sendable {
  case name, firstLED, ledCount, effect, source
  case smoothingRising, smoothingFalling
  /// Whether the source drives the first curve, and the second.
  case firstFollows, secondFollows
  case firstInputLow, firstInputHigh, firstOutputLow, firstOutputHigh
  case secondInputLow, secondInputHigh, secondOutputLow, secondOutputHigh
  /// One of the record's twelve parameters.
  case parameter(slot: Int)
  /// One bit, 0...7, of the effect's options.
  case option(bit: Int)
  /// The three parts of one of the record's six colours.
  case hue(slot: Int)
  case saturation(slot: Int)
  case value(slot: Int)

  static let parameterSlots = 0..<LEDRecord.parameterCount
  static let optionBits = 0...7
  static let colourSlots = 0..<LEDRecord.colourCount

  /// Every field of one zone, in the order of the cases above, a colour's
  /// three parts together.
  static let all: [LightField] =
    [
      .name, .firstLED, .ledCount, .effect, .source, .smoothingRising, .smoothingFalling,
      .firstFollows, .secondFollows, .firstInputLow, .firstInputHigh, .firstOutputLow,
      .firstOutputHigh, .secondInputLow, .secondInputHigh, .secondOutputLow, .secondOutputHigh,
    ]
    + parameterSlots.map { .parameter(slot: $0) }
    + optionBits.map { .option(bit: $0) }
    + colourSlots.flatMap { [.hue(slot: $0), .saturation(slot: $0), .value(slot: $0)] }
}

/// One setting of the strip as a whole.
public enum StripField: Hashable, Sendable {
  case isOn, brightness
}

/// One editable setting of a device: a field of the config report or a name
/// of the name table. Fans and sensors are indexed 0...3, lighting zones
/// 0...7.
public enum FieldID: Hashable, Sendable {
  case fan(Int, FanField)
  case sensorOffset(Int)
  case sensorName(Int)
  case strip(StripField)
  case light(Int, LightField)

  static let channels = 0...3
  static let zones = 0..<Lighting.recordCount

  /// Every field, in page order: fans 0...3, then the sensor offsets, then
  /// the sensor names, then the strip and the zones 0...7.
  public static let all: [FieldID] =
    channels.flatMap { fan in FanField.all.map { FieldID.fan(fan, $0) } }
    + channels.map { .sensorOffset($0) }
    + channels.map { .sensorName($0) }
    + [.strip(.isOn), .strip(.brightness)]
    + zones.flatMap { zone in LightField.all.map { FieldID.light(zone, $0) } }

  /// `all` without the fields that read the lighting of a config: the
  /// strip's and the zones' but their names, which are in the name table.
  static let allOutsideLighting: [FieldID] = all.filter { field in
    switch field {
    case .strip: false
    case .light(_, let lightField): lightField == .name
    case .fan, .sensorOffset, .sensorName: true
    }
  }
}

/// The value of a field. Numbers are raw device integers.
public enum FieldValue: Equatable, Sendable {
  case number(Int)
  case flag(Bool)
  case mode(FanMode)
  case source(ControllerSource)
  case text(String)
  case effect(EffectKind)
  case lightSource(LightSource)
}
