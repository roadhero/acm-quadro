import Foundation
import QuadroAppCore
import QuadroKit

/// The label of each field, and the names of fans, sensors, pages and modes.
public enum FieldLabels {
  /// The label of the field's control, in sentence case: "Minimum power".
  /// A curve point's output is the controller's, not the fan's power.
  public static func label(_ field: FieldID) -> String {
    switch field {
    case .sensorOffset(let sensor): "\(self.sensor(sensor)) offset"
    case .sensorName(let sensor): "\(self.sensor(sensor)) name"
    case .strip(.isOn): "Strip"
    case .strip(.brightness): "Strip brightness"
    case .light(let zone, let lightField): "\(self.zone(zone)) \(setting(lightField))"
    case .fan(_, let fanField):
      switch fanField {
      case .name: "Name"
      case .mode: "Mode"
      case .presetPower: "Output power"
      case .source: "Source sensor"
      case .targetTemperature: "Target temperature"
      case .p: "Factor P"
      case .i: "Factor I"
      case .d: "Factor D"
      case .resetTime: "Reset time"
      case .hysteresis: "Hysteresis"
      case .startupTemperature: "Startup temperature"
      case .curveTemperature(let point): "Point \(point + 1) temperature"
      case .curveOutput(let point): "Point \(point + 1) controller output"
      case .holdMinPower: "Hold minimum power"
      case .startBoost: "Start boost"
      case .minPower: "Minimum power"
      case .maxPower: "Maximum power"
      case .fallbackPower: "Fallback power"
      case .chartMaxRPM: "Chart speed"
      }
    }
  }

  /// The label as it stands inside a sentence: "minimum power". A label that
  /// begins with a name, "Sensor 1 offset", keeps its capital.
  public static func inSentence(_ field: FieldID) -> String {
    let label = label(field)
    switch field {
    case .sensorOffset, .sensorName, .light: return label
    case .fan, .strip: return label.prefix(1).lowercased() + label.dropFirst()
    }
  }

  /// The unit shown beside the field; `nil` for a field without one. A
  /// sensor offset is shown in °C, as the design does.
  /// The same in `content`, where a number whose meaning is its effect's
  /// has that effect's unit: a share of a zone is in percent.
  public static func unit(_ field: FieldID, in content: DraftContent?) -> String? {
    content?.isShareOfZone(field) == true ? "%" : unit(field)
  }

  public static func unit(_ field: FieldID) -> String? {
    switch field {
    case .sensorOffset: "°C"
    case .sensorName: nil
    case .strip(.isOn): nil
    case .strip(.brightness): "%"
    case .light(_, let lightField):
      switch lightField {
      case .hue: "°"
      case .saturation, .value, .secondOutputLow, .secondOutputHigh: "%"
      case .name, .firstLED, .ledCount, .effect, .source, .smoothingRising, .smoothingFalling,
        .firstFollows, .secondFollows, .firstInputLow, .firstInputHigh, .firstOutputLow,
        .firstOutputHigh, .secondInputLow, .secondInputHigh, .parameter, .option:
        nil
      }
    case .fan(_, let fanField):
      switch fanField {
      case .name, .mode, .source, .holdMinPower, .startBoost, .p, .i, .d: nil
      case .presetPower, .curveOutput, .minPower, .maxPower, .fallbackPower: "%"
      case .targetTemperature, .startupTemperature, .curveTemperature: "°C"
      case .resetTime: "s"
      case .hysteresis: "K"
      case .chartMaxRPM: "rpm"
      }
    }
  }

  /// What a name field says of itself: where the name is kept and what
  /// the app lets it hold. The limit is the app's: what the device takes
  /// beyond it has not been tested.
  public static var nameHint: String { "Saved on the device. \(nameLimit)" }

  /// Whose limit the length of a name is: the one sentence for it,
  /// wherever names are spoken of (a name field, the Sensors page).
  public static var nameLimit: String {
    "Up to \(NameTable.maxNameLength) plain characters, without accents."
      + " The device’s own limit is not tested."
  }

  /// "Fan 1" for fan 0.
  public static func fan(_ fan: Int) -> String { "Fan \(fan + 1)" }

  /// "Sensor 1" for sensor 0.
  public static func sensor(_ sensor: Int) -> String { "Sensor \(sensor + 1)" }

  /// The title of a page: "Fan 1", "Sensors", "Device".
  public static func page(_ page: Page) -> String {
    switch page {
    case .fan(let index): fan(index)
    case .sensors: "Sensors"
    case .lighting: "Lighting"
    case .device: "Device"
    }
  }

  /// The page a field is edited on.
  public static func page(of field: FieldID) -> Page {
    switch field {
    case .fan(let fan, _): .fan(fan)
    case .sensorOffset, .sensorName: .sensors
    case .strip, .light: .lighting
    }
  }

  /// "Zone 3", counted from 1.
  public static func zone(_ zone: Int) -> String { "Zone \(zone + 1)" }

  /// The label with a zone's settings called what its effect calls them:
  /// "Zone 1 speed", "Zone 1 reverse direction", "Zone 1 background hue",
  /// where `label(_:)` can only say "Zone 1 setting 1". `content` is where
  /// the zone's effect is read; without it, or for a field the effect has
  /// no name for, the label is `label(_:)`'s.
  public static func label(_ field: FieldID, in content: DraftContent?) -> String {
    guard case .light(let zone, let lightField) = field,
      case .effect(let kind)? = content?.value(of: .light(zone, .effect))
    else { return label(field) }
    let name = setting(lightField, of: kind)
    return "\(self.zone(zone)) \(name.prefix(1).lowercased() + name.dropFirst())"
  }

  /// What a field of a zone is called on its own, as its control and its
  /// row in the review have it, by the zone's effect: "Speed", "Reverse
  /// direction", "Background hue", "Speed follows the sensor". A slot or a
  /// bit the effect has no name for is called by its place.
  public static func setting(_ field: LightField, of kind: EffectKind) -> String {
    let spec = EffectCatalogue.spec(kind)
    func curve(_ second: Bool) -> String {
      spec.flatMap { EffectLabels.word(second ? $0.curves.1 : $0.curves.0) }
        ?? (second ? "Second value" : "First value")
    }
    func colour(_ slot: Int) -> String {
      spec.flatMap {
        $0.colours.indices.contains(slot) ? EffectLabels.label($0.colours[slot]) : nil
      } ?? "Colour \(slot + 1)"
    }
    switch field {
    case .name: return "Name"
    case .firstLED: return "First LED"
    case .ledCount: return "Number of LEDs"
    case .effect: return LightingCopy.effectColumn
    case .source: return LightingCopy.sensor
    case .smoothingRising: return "Smoothing, rising"
    case .smoothingFalling: return "Smoothing, falling"
    case .firstFollows: return "\(curve(false)) follows the sensor"
    case .secondFollows: return "\(curve(true)) follows the sensor"
    case .firstInputLow: return "\(curve(false)), from"
    case .firstInputHigh: return "\(curve(false)), to"
    case .firstOutputLow: return "\(curve(false)) at from"
    case .firstOutputHigh: return "\(curve(false)) at to"
    case .secondInputLow: return "\(curve(true)), from"
    case .secondInputHigh: return "\(curve(true)), to"
    case .secondOutputLow: return "\(curve(true)) at from"
    case .secondOutputHigh: return "\(curve(true)) at to"
    case .parameter(let slot):
      return spec?.parameters.first { $0.slot == slot }
        .flatMap { EffectLabels.label($0.parameter, of: kind) } ?? "Setting \(slot + 1)"
    case .option(let bit):
      return spec?.options.first { $0.mask == 1 << bit }
        .flatMap { EffectLabels.label($0.option, of: kind) } ?? "Option \(bit + 1)"
    case .hue(let slot): return "\(colour(slot)) hue"
    case .saturation(let slot): return "\(colour(slot)) saturation"
    case .value(let slot): return "\(colour(slot)) brightness"
    }
  }

  /// What a field of a zone is, after the zone's name: "first LED",
  /// "colour 2 hue". What a parameter or an option does depends on the
  /// zone's effect, so those are named by their place.
  private static func setting(_ field: LightField) -> String {
    switch field {
    case .name: "name"
    case .firstLED: "first LED"
    case .ledCount: "number of LEDs"
    case .effect: "effect"
    case .source: "sensor"
    case .smoothingRising: "smoothing, rising"
    case .smoothingFalling: "smoothing, falling"
    case .firstFollows: "first value follows the sensor"
    case .secondFollows: "second value follows the sensor"
    case .firstInputLow: "first value, from"
    case .firstInputHigh: "first value, to"
    case .firstOutputLow: "first value at from"
    case .firstOutputHigh: "first value at to"
    case .secondInputLow: "second value, from"
    case .secondInputHigh: "second value, to"
    case .secondOutputLow: "second value at from"
    case .secondOutputHigh: "second value at to"
    case .parameter(let slot): "setting \(slot + 1)"
    case .option(let bit): "option \(bit + 1)"
    case .hue(let slot): "colour \(slot + 1) hue"
    case .saturation(let slot): "colour \(slot + 1) saturation"
    case .value(let slot): "colour \(slot + 1) brightness"
    }
  }

  /// The name of an effect, "Not used" for a zone without one.
  public static func effect(_ kind: EffectKind) -> String { EffectLabels.name(kind) }

  /// What a zone follows: "None", "Sensor 2", "Flow", or "Source 21" for a
  /// source without a name.
  public static func lightSource(_ source: LightSource) -> String {
    switch LightSource(raw: source.raw) {
    case .none: LightingCopy.noSensor
    case .sensor(let sensor): self.sensor(sensor)
    case .flow: LightingCopy.flow
    case .unknown(let raw): LightingCopy.source(Int(raw))
    }
  }

  /// A mode as a sentence names it: "Power preset", "Follows Fan 2".
  public static func mode(_ mode: FanMode) -> String {
    switch mode.normalized {
    case .powerPreset: "Power preset"
    case .targetTemperature: "Target temperature"
    case .curve: "Curve"
    case .follow(let leader): "Follows \(fan(leader))"
    case .unknown(let raw): "Unknown (\(raw))"
    }
  }

  /// The four segments of the mode picker, in title case and picker order.
  public static let modeSegments = ["Power Preset", "Target Temperature", "Curve", "Follow Fan"]

  /// A source as a sentence names it: "Sensor 1", "None".
  public static func source(_ source: ControllerSource) -> String {
    switch source.normalized {
    case .sensor(let sensor): self.sensor(sensor)
    case .none: "None"
    case .unknown(let raw): "Unknown (\(raw))"
    }
  }
}

/// How numbers are put into a sentence: with the unit's symbol to be read,
/// or with its name to be spoken. Every number goes through the formats of
/// `Units.swift`, so a sentence shows what the field shows.
struct Wording {
  var locale: Locale
  var isSpoken = false
  /// The content the fields are of, for a number whose format and unit are
  /// its effect's; without one every field has its own.
  var content: DraftContent?

  private func format(of field: FieldID) -> FieldFormat? {
    content.map { $0.format(of: field) } ?? field.format
  }

  /// "90 %" or "90 percent"; "33.5 °C" or "33.5 degrees Celsius"; "1400".
  func value(_ raw: Int, of field: FieldID) -> String {
    guard let format = format(of: field) else { return signed(String(raw)) }
    return withUnit(signed(format.string(raw, locale: locale)), of: field)
  }

  /// "35.0–41.0 °C" or "35.0 to 41.0 degrees Celsius", with the field's own
  /// decimals.
  func range(_ range: ClosedRange<Int>, of field: FieldID) -> String {
    guard let format = format(of: field) else {
      return span(range, signed("\(range.lowerBound)"), signed("\(range.upperBound)"))
    }
    let bounds = span(
      range, signed(format.string(range.lowerBound, locale: locale)),
      signed(format.string(range.upperBound, locale: locale)))
    return withUnit(bounds, of: field)
  }

  /// A temperature range in whole degrees, "0–100 °C", for bounds that are
  /// whole degrees; any other bound is shown with a temperature's decimal.
  func wholeDegrees(_ range: ClosedRange<Int>) -> String {
    func text(_ raw: Int) -> String {
      signed(
        raw % 100 == 0 ? String(raw / 100) : FieldFormat.temperature.string(raw, locale: locale))
    }
    let bounds = span(range, text(range.lowerBound), text(range.upperBound))
    return isSpoken ? "\(bounds) degrees Celsius" : ShownNumber.with(bounds, "°C")
  }

  /// "0–100 %" or "0 to 100 percent".
  var percentRange: String { isSpoken
      ? "\(span(0...100, "0", "100")) percent"
      : ShownNumber.with(span(0...100, "0", "100"), "%") }

  /// "0 %" or "0 percent".
  var zeroPercent: String { isSpoken ? "0 percent" : "0\u{00A0}%" }

  /// A value said in passing at the end of a clause: " (90 %)" or
  /// ", 90 percent".
  func aside(_ text: String) -> String { isSpoken ? ", \(text)" : " (\(text))" }

  /// The same inside a clause that goes on: " (90 %)" or ", 90 percent,".
  func inset(_ text: String) -> String { isSpoken ? ", \(text)," : " (\(text))" }

  /// A formatted number with the one minus sign of shown text, U+2212, or
  /// the word when spoken. The formats write a hyphen.
  private func signed(_ number: String) -> String {
    ShownNumber.signed(number, isSpoken: isSpoken)
  }

  /// "0–100", or "−10 to 100": a dash after a minus sign reads as a second one.
  private func span(_ range: ClosedRange<Int>, _ low: String, _ high: String) -> String {
    isSpoken || range.lowerBound < 0 ? "\(low) to \(high)" : "\(low)–\(high)"
  }

  private func withUnit(_ number: String, of field: FieldID) -> String {
    let unit =
      isSpoken
      ? Self.spokenUnit(of: field, in: content) : FieldLabels.unit(field, in: content)
    guard let unit else { return number }
    return isSpoken ? "\(number) \(unit)" : ShownNumber.with(number, unit)
  }

  /// The unit as it is spoken; `nil` for a field without one.
  static func spokenUnit(of field: FieldID) -> String? {
    spokenUnit(of: field, in: nil)
  }

  /// The same in `content` (`FieldLabels.unit(_:in:)`).
  static func spokenUnit(of field: FieldID, in content: DraftContent?) -> String? {
    switch FieldLabels.unit(field, in: content) {
    case "%": "percent"
    case "°C": "degrees Celsius"
    case "°": "degrees"
    case "s": "seconds"
    case "K": "kelvin"
    case "rpm": "r p m"
    default: nil
    }
  }
}
