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
  /// draft has. The lighting is left out, since no field of the draft
  /// reaches it: a write of this content then takes the lighting bytes from
  /// the device as it is read for that write, and a draft that is kept
  /// across a read cannot put older lighting back.
  public init(reading config: ConfigBlob, names: NameTable) {
    var fields = config.decode()
    fields.lighting = nil
    self.init(config: fields, names: names)
  }
}

extension FieldID {
  /// How the field's number is shown and typed; `nil` for a mode, a source,
  /// a flag and a name.
  public var format: FieldFormat? {
    switch self {
    case .sensorOffset: .offset
    case .sensorName: nil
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
  /// of `FieldID.all`.
  public static func changes(from device: DraftContent, to draft: DraftContent) -> [FieldChange] {
    FieldID.all.compactMap { field in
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
