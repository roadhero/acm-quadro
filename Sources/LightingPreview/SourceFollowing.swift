import QuadroKit

/// A record as its effect is drawn while a sensor drives part of it.
struct Followed {
  /// The record with each value a curve drives in the place of the stored
  /// one.
  var record: LEDRecord
  /// The zone's own brightness, 0 to 255, on top of the strip's.
  var brightness = 255
}

enum SourceFollowing {
  /// The switch of the first curve and of the second, in a record's flags.
  static let switches = [0x4000, 0x8000]

  /// More than any sensor reads, either way: a reading beyond it is taken
  /// at it, so that no number put in can overflow what is reckoned from it.
  static let furthestReading = 1_000_000

  /// The value of `source` in hundredths of its unit: a temperature as the
  /// status report gives it, the flow from whole units. `nil` without a
  /// source, without a reading, and for a source the app has no name for.
  static func reading(of source: LightSource, inputs: PreviewInputs) -> Int? {
    func held(_ reading: Int) -> Int { min(max(reading, -furthestReading), furthestReading) }
    switch source {
    case .sensor(let sensor):
      return inputs.temperatures.indices.contains(sensor)
        ? inputs.temperatures[sensor].map(held) : nil
    case .flow: return inputs.flow.map { held($0) * 100 }
    case .none, .unknown: return nil
    }
  }

  /// What `curve` gives at `level`, in hundredths of the source's unit: a
  /// straight line between its two ends, and the end's output beyond
  /// either. Without a reading, the low end's.
  static func output(of curve: SourceCurve, at level: Int?) -> Int {
    // Each end as its field can hold it.
    func end(_ value: Int) -> Int { min(max(value, Int(Int16.min)), Int(Int16.max)) * 100 }
    func byte(_ value: Int) -> Int { min(max(value, 0), 255) }
    let (low, high) = (end(curve.inputLow), end(curve.inputHigh))
    let (from, to) = (byte(curve.outputLow), byte(curve.outputHigh))
    guard let level, low != high else {
      return level.map { $0 >= low ? to : from } ?? from
    }
    let along = min(max((level - low) * full / (high - low), 0), full)
    return from + Colour.rounded(abs(to - from) * along, over: full) * (to < from ? -1 : 1)
  }

  /// `record` with what its curves drive put in the place of the stored
  /// values, for a zone that follows its source at `level`. A curve
  /// drives only with its switch on and a source chosen. The first
  /// curve's output is a value of 0 to 100, the second's a byte.
  static func followed(_ record: LEDRecord, spec: EffectSpec, level: Int?) -> Followed {
    var result = Followed(record: record)
    guard record.source != .none else { return result }
    let curves = [(spec.curves.0, record.firstCurve), (spec.curves.1, record.secondCurve)]
    for (index, (use, curve)) in curves.enumerated() where record.flags & switches[index] != 0 {
      let output = min(max(output(of: curve, at: level), 0), index == 0 ? 100 : 255)
      let percent = index == 0 ? output : Colour.rounded(output * 100, over: 255)
      let byte = index == 0 ? Colour.rounded(output * 255, over: 100) : output
      switch use {
      case .speed:
        set([.speed, .dropSpeed, .pointSpeed], to: percent, in: &result.record, spec: spec)
      case .intensity: set([.intensity], to: percent, in: &result.record, spec: spec)
      case .rotation: set([.rotation], to: percent, in: &result.record, spec: spec)
      case .saturation:
        if let slot = spec.colours.firstIndex(of: .colour),
          result.record.colours.indices.contains(slot)
        {
          result.record.colours[slot].saturation = byte
        }
      case .brightness: result.brightness = byte
      case .unused: break
      }
    }
    return result
  }

  /// Puts `value` into the slot of the first of `parameters` the effect has.
  private static func set(
    _ parameters: [EffectParameter], to value: Int, in record: inout LEDRecord, spec: EffectSpec
  ) {
    guard
      let slot = spec.parameters.first(where: { parameters.contains($0.parameter) })?.slot,
      record.parameters.indices.contains(slot)
    else { return }
    record.parameters[slot] = value
  }
}
