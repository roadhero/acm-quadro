import QuadroKit

/// Everything the app edits on one device: the typed config and the names.
public struct DraftContent: Equatable, Sendable {
  public var config: QuadroConfig
  public var names: NameTable

  public init(config: QuadroConfig, names: NameTable) {
    self.config = config
    self.names = names
  }

  /// What a draft holds of a config report and a name table: the fields a
  /// draft has, the lighting among them.
  public init(reading config: ConfigBlob, names: NameTable) {
    self.init(config: config.decode(), names: names)
  }

  /// This content with the lighting nobody edited taken from `device`. The
  /// strip's brightness, its switch and each zone's record are judged apart:
  /// a piece that is here as `read` had it follows `device`, and one that
  /// was changed since stays. So a draft that is kept across a read holds
  /// its own lighting edits and nothing older than the device's; what no
  /// field shows is the device's by `holdingWhatHasNoField(of:)`.
  func followingUneditedLighting(readAs read: DraftContent, of device: DraftContent)
    -> DraftContent
  {
    guard var kept = config.lighting, let old = read.config.lighting,
      let new = device.config.lighting,
      kept.records.count == old.records.count, kept.records.count == new.records.count
    else { return self }
    if kept.strip.brightness == old.strip.brightness {
      kept.strip.brightness = new.strip.brightness
    }
    if kept.strip.isOff == old.strip.isOff { kept.strip.isOff = new.strip.isOff }
    for zone in kept.records.indices where kept.records[zone] == old.records[zone] {
      kept.records[zone] = new.records[zone]
    }
    var followed = self
    followed.config.lighting = kept
    return followed
  }

  /// This content with what no field shows of each zone's record, its
  /// output and its flag bits without a field, as `device` holds it. No
  /// edit can have changed either, so a draft never holds another value
  /// there than the device as last read: not from an edit kept across a
  /// read, and not from a backup or a sent config it takes up. A record
  /// the app cannot name is no exception: it is moved only where the device
  /// holds the same there, and when that changes it is no longer a record
  /// of the device's, which the rules block.
  func holdingWhatHasNoField(of device: DraftContent) -> DraftContent {
    guard var lighting = config.lighting, let held = device.config.lighting,
      lighting.records.count == held.records.count
    else { return self }
    for zone in lighting.records.indices {
      lighting.records[zone].keepWhatHasNoField(of: held.records[zone])
    }
    var content = self
    content.config.lighting = lighting
    return content
  }
}

extension LEDRecord {
  /// The bits of a record's flags that are neither a follow switch nor an
  /// option of the effect: no field shows them.
  static let flagsWithoutField = 0x3F00

  /// Whether the app has a name for the record's effect and its source.
  var isNamed: Bool {
    guard kind == .none || kind.isEditable else { return false }
    if case .unknown = LightSource(raw: source.raw) { return false }
    return true
  }

  /// Gives the record what no field shows of `place`, the device's record
  /// at the place it is in: the output and the flag bits without a field.
  mutating func keepWhatHasNoField(of place: LEDRecord) {
    output = place.output
    flags = flags & ~Self.flagsWithoutField | place.flags & Self.flagsWithoutField
  }

  /// Whether the record and `place` hold the same where no field shows.
  func holdsWhatHasNoField(of place: LEDRecord) -> Bool {
    output == place.output
      && flags & Self.flagsWithoutField == place.flags & Self.flagsWithoutField
  }
}

extension DraftContent {
  /// Whether `field` is a share of its zone, stored in tenths of a percent:
  /// where a colour of Colour gradient ends. The same place of another
  /// effect is that effect's own number.
  public func isShareOfZone(_ field: FieldID) -> Bool {
    guard case .light(let zone, .parameter(let slot)) = field,
      let records = config.lighting?.records, records.indices.contains(zone),
      records[zone].kind == .colourGradient,
      let spec = EffectCatalogue.spec(.colourGradient)
    else { return false }
    return spec.parameters.contains {
      if case .limit = $0.parameter { $0.slot == slot } else { false }
    }
  }

  /// How the field's number is shown and typed in this content: the
  /// field's own format, but for a number whose meaning is its effect's.
  public func format(of field: FieldID) -> FieldFormat? {
    isShareOfZone(field) ? .tenthsAsPercent : field.format
  }
}

extension FieldID {
  /// How the field's number is shown and typed; `nil` for a mode, a source,
  /// a flag and a name. A number whose meaning is its effect's is asked of
  /// the content (`DraftContent.format(of:)`).
  public var format: FieldFormat? {
    switch self {
    case .sensorOffset: .offset
    case .sensorName: nil
    case .strip(.isOn): nil
    case .strip(.brightness): .byteAsPercent
    case .light(_, let lightField):
      switch lightField {
      case .name, .effect, .source, .firstFollows, .secondFollows, .option: nil
      case .firstLED: .ledNumber
      case .ledCount: .ledCount
      case .smoothingRising, .smoothingFalling, .firstOutputLow, .firstOutputHigh: .level
      case .secondOutputLow, .secondOutputHigh, .saturation, .value: .byteAsPercent
      case .firstInputLow, .firstInputHigh, .secondInputLow, .secondInputHigh, .parameter:
        .wholeUnits
      case .hue: .hueDegrees
      }
    case .fan(_, let fanField):
      switch fanField {
      case .name, .mode, .source, .holdMinPower, .startBoost: nil
      case .presetPower, .curveOutput, .minPower, .maxPower, .fallbackPower: .percent
      case .targetTemperature: .targetTemperature
      case .p, .i, .d, .chartMaxRPM: .integer
      case .resetTime: .seconds
      case .hysteresis: .kelvin
      case .startupTemperature, .curveTemperature: .temperature
      }
    }
  }
}

extension FanField {
  /// The setup fields a follower takes from its leader
  /// (`QuadroConfig.syncFollowers`). Fallback power is not one of them.
  static let mirrored: [FanField] = [
    .holdMinPower, .startBoost, .minPower, .maxPower, .chartMaxRPM,
  ]
}

/// One field whose draft value differs from the device's.
public struct FieldChange: Equatable, Sendable, Identifiable {
  public var field: FieldID
  public var old: FieldValue
  public var new: FieldValue
  /// A follower's mirrored field, holding its leader's draft value: changed
  /// by editing the leader, not by editing this field.
  public var isDerived: Bool

  public var id: FieldID { field }

  public init(field: FieldID, old: FieldValue, new: FieldValue, isDerived: Bool) {
    self.field = field
    self.old = old
    self.new = new
    self.isDerived = isDerived
  }
}

public enum DraftDiff {
  /// The fields whose value in `draft` differs from `device`, in the order
  /// of `FieldID.all`. Most fields are lighting's, and most edits are not:
  /// where both hold the same lighting, its fields are not compared one by
  /// one.
  public static func changes(from device: DraftContent, to draft: DraftContent) -> [FieldChange] {
    let fields =
      device.config.lighting == draft.config.lighting ? FieldID.allOutsideLighting : FieldID.all
    return fields.compactMap { field in
      guard let old = device.value(of: field), let new = draft.value(of: field),
        old != new
      else { return nil }
      return FieldChange(field: field, old: old, new: new, isDerived: draft.mirrors(field))
    }
  }
}

// MARK: - Field access by FieldID

/// Where a field lives. Made only by `DraftContent.place(of:)`, which checks
/// every index, so reading or writing through a key path cannot trap.
private enum FieldPlace {
  case number(WritableKeyPath<QuadroConfig, Int>)
  case flag(WritableKeyPath<QuadroConfig, Bool>)
  case mode(WritableKeyPath<QuadroConfig, FanMode>)
  case source(WritableKeyPath<QuadroConfig, ControllerSource>)
  case name(slot: Int)
}

extension DraftContent {
  /// The value of `field`; `nil` when this content has no such field, such
  /// as fan 7.
  public func value(of field: FieldID) -> FieldValue? {
    // Read in place, not through `place(of:)`: a key path that holds an
    // index is built anew on every call, and every edit reads every field
    // of the draft and of the device. The fields and their checks are the
    // ones of `place(of:)`.
    switch field {
    case .strip(let stripField):
      guard let strip = config.lighting?.strip else { return nil }
      switch stripField {
      case .isOn: return .flag(!strip.isOff)
      case .brightness: return .number(strip.brightness)
      }
    case .light(let zone, .name):
      guard FieldID.zones.contains(zone) else { return nil }
      return .text(names.name(slot: NameTable.zoneSlot(zone)))
    case .light(let zone, let lightField):
      guard let records = config.lighting?.records, records.indices.contains(zone) else {
        return nil
      }
      return Self.value(of: lightField, in: records[zone])
    case .sensorOffset(let sensor):
      guard config.sensorOffsets.indices.contains(sensor) else { return nil }
      return .number(config.sensorOffsets[sensor])
    case .sensorName(let sensor):
      guard FieldID.channels.contains(sensor) else { return nil }
      return .text(names.name(slot: NameTable.sensorSlot(sensor)))
    case .fan(let fan, .name):
      guard FieldID.channels.contains(fan) else { return nil }
      return .text(names.name(slot: NameTable.fanSlot(fan)))
    case .fan(let fan, let fanField):
      guard config.fans.indices.contains(fan) else { return nil }
      let controller = config.fans[fan].controller
      let setup = config.fans[fan].setup
      switch fanField {
      case .name: return nil  // handled above
      case .mode: return .mode(controller.mode)
      case .source: return .source(controller.source)
      case .presetPower: return .number(controller.presetPower)
      case .targetTemperature: return .number(controller.targetTemperature)
      case .p: return .number(controller.p)
      case .i: return .number(controller.i)
      case .d: return .number(controller.d)
      case .resetTime: return .number(controller.resetTime)
      case .hysteresis: return .number(controller.hysteresis)
      case .startupTemperature: return .number(controller.startupTemperature)
      case .curveTemperature(let point):
        guard controller.curve.temperatures.indices.contains(point) else { return nil }
        return .number(controller.curve.temperatures[point])
      case .curveOutput(let point):
        guard controller.curve.outputs.indices.contains(point) else { return nil }
        return .number(controller.curve.outputs[point])
      case .holdMinPower: return .flag(setup.holdMinPower)
      case .startBoost: return .flag(setup.startBoost)
      case .minPower: return .number(setup.minPower)
      case .maxPower: return .number(setup.maxPower)
      case .fallbackPower: return .number(setup.fallbackPower)
      case .chartMaxRPM: return .number(setup.chartMaxRPM)
      }
    }
  }

  /// Stores `value` in `field`. A value of another kind than the field's, a
  /// field this content does not have, a number outside the field's raw
  /// range and a name the table refuses all throw and change nothing.
  mutating func store(_ value: FieldValue, in field: FieldID) throws(EditRejection) {
    switch field {
    case .strip, .light:
      try storeLighting(value, in: field)
      return
    case .fan, .sensorOffset, .sensorName:
      break
    }
    switch (place(of: field), value) {
    case (.number(let path), .number(let number)):
      if let range = field.format?.rawRange {
        guard number >= range.lowerBound else {
          throw .parse(.belowField(minimum: range.lowerBound))
        }
        guard number <= range.upperBound else {
          throw .parse(.aboveField(maximum: range.upperBound))
        }
      }
      config[keyPath: path] = number
    case (.flag(let path), .flag(let flag)):
      config[keyPath: path] = flag
    case (.mode(let path), .mode(let mode)):
      config[keyPath: path] = mode
    case (.source(let path), .source(let source)):
      config[keyPath: path] = source
    case (.name(let slot), .text(let name)):
      do {
        try names.setName(name, slot: slot)
      } catch {
        throw .name(error)
      }
    default:
      throw .wrongKind
    }
  }

  /// The fan that `fan` takes its mirrored setup from: another fan of this
  /// config that it follows. `nil` for a fan that does not follow, follows
  /// itself or follows a fan that does not exist, which is exactly when
  /// `QuadroConfig.syncFollowers` leaves it alone.
  func leader(of fan: Int) -> Int? {
    guard config.fans.indices.contains(fan),
      case .follow(let leader) = config.fans[fan].controller.mode,
      leader != fan, config.fans.indices.contains(leader)
    else { return nil }
    return leader
  }

  /// Whether `field` is a follower's mirrored field holding its leader's value.
  func mirrors(_ field: FieldID) -> Bool {
    guard case .fan(let fan, let fanField) = field, FanField.mirrored.contains(fanField),
      let leader = leader(of: fan)
    else { return false }
    return value(of: field) == value(of: .fan(leader, fanField))
  }

  private func place(of field: FieldID) -> FieldPlace? {
    switch field {
    // Stored by `storeLighting`.
    case .strip, .light: return nil
    case .sensorOffset(let sensor):
      guard config.sensorOffsets.indices.contains(sensor) else { return nil }
      return .number(\.sensorOffsets[sensor])
    case .sensorName(let sensor):
      guard FieldID.channels.contains(sensor) else { return nil }
      return .name(slot: NameTable.sensorSlot(sensor))
    case .fan(let fan, .name):
      guard FieldID.channels.contains(fan) else { return nil }
      return .name(slot: NameTable.fanSlot(fan))
    case .fan(let fan, let fanField):
      guard config.fans.indices.contains(fan) else { return nil }
      let curve = config.fans[fan].controller.curve
      switch fanField {
      case .name: return nil  // handled above
      case .mode: return .mode(\.fans[fan].controller.mode)
      case .source: return .source(\.fans[fan].controller.source)
      case .presetPower: return .number(\.fans[fan].controller.presetPower)
      case .targetTemperature: return .number(\.fans[fan].controller.targetTemperature)
      case .p: return .number(\.fans[fan].controller.p)
      case .i: return .number(\.fans[fan].controller.i)
      case .d: return .number(\.fans[fan].controller.d)
      case .resetTime: return .number(\.fans[fan].controller.resetTime)
      case .hysteresis: return .number(\.fans[fan].controller.hysteresis)
      case .startupTemperature: return .number(\.fans[fan].controller.startupTemperature)
      case .curveTemperature(let point):
        guard curve.temperatures.indices.contains(point) else { return nil }
        return .number(\.fans[fan].controller.curve.temperatures[point])
      case .curveOutput(let point):
        guard curve.outputs.indices.contains(point) else { return nil }
        return .number(\.fans[fan].controller.curve.outputs[point])
      case .holdMinPower: return .flag(\.fans[fan].setup.holdMinPower)
      case .startBoost: return .flag(\.fans[fan].setup.startBoost)
      case .minPower: return .number(\.fans[fan].setup.minPower)
      case .maxPower: return .number(\.fans[fan].setup.maxPower)
      case .fallbackPower: return .number(\.fans[fan].setup.fallbackPower)
      case .chartMaxRPM: return .number(\.fans[fan].setup.chartMaxRPM)
      }
    }
  }
}

// MARK: - Lighting fields

extension DraftContent {
  /// The two bits of a record's flags that let the source drive its first
  /// and its second curve.
  private static let firstFollows = 0x4000
  private static let secondFollows = 0x8000

  /// What can be entered into a lighting number field, in stored units;
  /// `nil` for every other field. A parameter's range is its effect's, and
  /// that of its slot's width where the effect has no setting there. A
  /// stored value outside the range is kept until it is edited.
  public func editRange(of field: FieldID) -> ClosedRange<Int>? {
    switch field {
    case .strip(.brightness): return 0...255
    case .light(let zone, let lightField):
      switch lightField {
      case .firstLED: return 0...(Lighting.ledLimit - 1)
      case .ledCount: return 1...Lighting.ledLimit
      case .smoothingRising, .smoothingFalling: return 1...100
      case .firstOutputLow, .firstOutputHigh: return 0...100
      case .secondOutputLow, .secondOutputHigh, .saturation, .value: return 0...255
      case .firstInputLow, .firstInputHigh, .secondInputLow, .secondInputHigh:
        return FieldFormat.wholeUnits.rawRange
      case .hue: return 0...(HSV.hueTurn - 1)
      case .parameter(let slot):
        guard let records = config.lighting?.records, records.indices.contains(zone) else {
          return nil
        }
        let spec = EffectCatalogue.spec(records[zone].kind)
        return spec?.parameters.first { $0.slot == slot }?.range
          ?? FieldFormat.wholeUnits.rawRange
      case .name, .effect, .source, .firstFollows, .secondFollows, .option: return nil
      }
    case .strip(.isOn), .fan, .sensorOffset, .sensorName: return nil
    }
  }

  fileprivate static func value(of field: LightField, in record: LEDRecord) -> FieldValue? {
    func flag(_ mask: Int) -> FieldValue { .flag(record.flags & mask != 0) }
    func colour(_ slot: Int) -> HSV? {
      record.colours.indices.contains(slot) ? record.colours[slot] : nil
    }
    switch field {
    case .name: return nil  // read from the name table
    case .firstLED: return .number(record.firstLED)
    case .ledCount: return .number(record.ledCount)
    case .effect: return .effect(record.kind)
    case .source: return .lightSource(record.source)
    case .smoothingRising: return .number(record.smoothingRising)
    case .smoothingFalling: return .number(record.smoothingFalling)
    case .firstFollows: return flag(firstFollows)
    case .secondFollows: return flag(secondFollows)
    case .firstInputLow: return .number(record.firstCurve.inputLow)
    case .firstInputHigh: return .number(record.firstCurve.inputHigh)
    case .firstOutputLow: return .number(record.firstCurve.outputLow)
    case .firstOutputHigh: return .number(record.firstCurve.outputHigh)
    case .secondInputLow: return .number(record.secondCurve.inputLow)
    case .secondInputHigh: return .number(record.secondCurve.inputHigh)
    case .secondOutputLow: return .number(record.secondCurve.outputLow)
    case .secondOutputHigh: return .number(record.secondCurve.outputHigh)
    case .parameter(let slot):
      guard record.parameters.indices.contains(slot) else { return nil }
      return .number(record.parameters[slot])
    case .option(let bit):
      guard LightField.optionBits.contains(bit) else { return nil }
      return flag(1 << bit)
    case .hue(let slot): return colour(slot).map { .number($0.hue) }
    case .saturation(let slot): return colour(slot).map { .number($0.saturation) }
    case .value(let slot): return colour(slot).map { .number($0.value) }
    }
  }

  /// Stores `value` in a strip or zone field. A value of another kind than
  /// the field's, a field this content does not have and a number outside
  /// `editRange(of:)` all throw and change nothing.
  fileprivate mutating func storeLighting(
    _ value: FieldValue, in field: FieldID
  ) throws(EditRejection) {
    if case .light(let zone, .name) = field {
      guard FieldID.zones.contains(zone), case .text(let name) = value else { throw .wrongKind }
      do {
        try names.setName(name, slot: NameTable.zoneSlot(zone))
      } catch {
        throw .name(error)
      }
      return
    }
    // The field exists here, and the value is of its kind.
    guard var lighting = config.lighting, let current = self.value(of: field) else {
      throw .wrongKind
    }
    if case .number(let number) = value, let range = editRange(of: field) {
      guard number >= range.lowerBound else {
        throw .parse(.belowField(minimum: range.lowerBound))
      }
      guard number <= range.upperBound else {
        throw .parse(.aboveField(maximum: range.upperBound))
      }
    }
    switch (field, current, value) {
    case (.strip(.isOn), .flag, .flag(let isOn)):
      lighting.strip.isOff = !isOn
    case (.strip(.brightness), .number, .number(let number)):
      lighting.strip.brightness = number
    case (.light(let zone, let lightField), _, _):
      try Self.store(value, in: lightField, of: &lighting.records[zone])
    default:
      throw .wrongKind
    }
    config.lighting = lighting
  }

  private static func store(
    _ value: FieldValue, in field: LightField, of record: inout LEDRecord
  ) throws(EditRejection) {
    func set(_ mask: Int, _ isOn: Bool) {
      record.flags = isOn ? record.flags | mask : record.flags & ~mask
    }
    switch (field, value) {
    case (.firstLED, .number(let number)): record.firstLED = number
    case (.ledCount, .number(let number)): record.ledCount = number
    case (.effect, .effect(let kind)): record.effectCode = kind.code
    case (.source, .lightSource(let source)): record.source = source
    case (.smoothingRising, .number(let number)): record.smoothingRising = number
    case (.smoothingFalling, .number(let number)): record.smoothingFalling = number
    case (.firstFollows, .flag(let isOn)): set(firstFollows, isOn)
    case (.secondFollows, .flag(let isOn)): set(secondFollows, isOn)
    case (.firstInputLow, .number(let number)): record.firstCurve.inputLow = number
    case (.firstInputHigh, .number(let number)): record.firstCurve.inputHigh = number
    case (.firstOutputLow, .number(let number)): record.firstCurve.outputLow = number
    case (.firstOutputHigh, .number(let number)): record.firstCurve.outputHigh = number
    case (.secondInputLow, .number(let number)): record.secondCurve.inputLow = number
    case (.secondInputHigh, .number(let number)): record.secondCurve.inputHigh = number
    case (.secondOutputLow, .number(let number)): record.secondCurve.outputLow = number
    case (.secondOutputHigh, .number(let number)): record.secondCurve.outputHigh = number
    // The slots and bits were checked by the read of the field's value.
    case (.parameter(let slot), .number(let number)): record.parameters[slot] = number
    case (.option(let bit), .flag(let isOn)): set(1 << bit, isOn)
    case (.hue(let slot), .number(let number)): record.colours[slot].hue = number
    case (.saturation(let slot), .number(let number)): record.colours[slot].saturation = number
    case (.value(let slot), .number(let number)): record.colours[slot].value = number
    default: throw .wrongKind
    }
  }
}
