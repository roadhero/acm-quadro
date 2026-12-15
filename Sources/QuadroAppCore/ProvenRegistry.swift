import QuadroKit

/// How far a field's place and scaling are confirmed. `unconfirmed` is the
/// level of the lighting: nothing of its layout is confirmed yet. No level
/// refuses editing; a field that is not proven is marked.
public enum MapConfidence: Equatable, Sendable { case confirmed, partial, unconfirmed }

/// What of the lighting can be confirmed apart. What a parameter, an option
/// or a colour of a zone means depends on the zone's effect, so a lighting
/// field's confidence is that of its key (`ProvenRegistry.lightingKey`).
public enum LightingKey: Hashable, Sendable {
  case stripBrightness, stripSwitch
  /// A field every record has, whatever its effect: the range, the
  /// smoothing, the curves and their switches, the name; and the places of
  /// the effect and of the source.
  case frame(LightField)
  /// An effect's code, its initial record, and the preview's likeness.
  case effect(EffectKind)
  case parameter(EffectKind, slot: Int)
  case option(EffectKind, bit: Int)
  case colours(EffectKind)
  /// What a source id stands for.
  case source(LightSource)
  /// Which of two zones on the same LEDs shows.
  case zoneOrder
}

/// What a test on a real device showed for some fields.
public struct BenchResult: Equatable, Sendable {
  public var fields: [FieldID]
  /// The lighting the result is about, whichever zone holds it.
  public var lighting: [LightingKey]
  public var proven: Bool
  /// A name for the result.
  public var label: String

  public init(
    fields: [FieldID] = [], lighting: [LightingKey] = [], proven: Bool, label: String
  ) {
    self.fields = fields
    self.lighting = lighting
    self.proven = proven
    self.label = label
  }
}

/// Which fields have a confirmed layout (place and scaling), or a bench
/// result that says otherwise. A field that is not proven is still
/// editable; the app only marks it.
public struct ProvenRegistry: Sendable {
  public enum Basis: Equatable, Sendable {
    case map(MapConfidence)
    case bench(label: String)
  }

  /// The confidence of every field in `FieldID.all`.
  public static let mapConfidence: [FieldID: MapConfidence] = Dictionary(
    uniqueKeysWithValues: FieldID.all.map { ($0, confidenceByMap($0)) })

  /// The confidence of everything of the lighting that can be confirmed
  /// apart. Every key is `unconfirmed` today.
  public static let lightingConfidence: [LightingKey: MapConfidence] = Dictionary(
    uniqueKeysWithValues: lightingKeys.map { ($0, MapConfidence.unconfirmed) })

  /// The key of a lighting field, which for a parameter, an option, a
  /// colour and the effect itself depends on the effect of the field's zone
  /// in `content`, and for the source on the source chosen there. `nil`
  /// for a field that is not the lighting's and for a zone `content` lacks.
  public static func lightingKey(of field: FieldID, in content: DraftContent) -> LightingKey? {
    switch field {
    case .fan, .sensorOffset, .sensorName: return nil
    case .strip(.brightness): return .stripBrightness
    case .strip(.isOn): return .stripSwitch
    case .light(let zone, let lightField):
      guard let records = content.config.lighting?.records, records.indices.contains(zone) else {
        return nil
      }
      let record = records[zone]
      switch lightField {
      case .effect: return .effect(record.kind)
      case .source: return .source(record.source)
      case .parameter(let slot): return .parameter(record.kind, slot: slot)
      case .option(let bit): return .option(record.kind, bit: bit)
      case .hue, .saturation, .value: return .colours(record.kind)
      case .name, .firstLED, .ledCount, .smoothingRising, .smoothingFalling, .firstFollows,
        .secondFollows, .firstInputLow, .firstInputHigh, .firstOutputLow, .firstOutputHigh,
        .secondInputLow, .secondInputHigh, .secondOutputLow, .secondOutputHigh:
        return .frame(lightField)
      }
    }
  }

  /// Bench results, oldest first.
  public static let benchResults: [BenchResult] = []

  public static let current = ProvenRegistry(benchResults: benchResults)

  private let latestResult: [FieldID: BenchResult]
  private let latestLighting: [LightingKey: BenchResult]

  /// `benchResults` are oldest first: a later result for a field or a
  /// lighting key replaces an earlier one. A strip or zone field named in
  /// `fields` is left out: what a zone's field means depends on its effect,
  /// so a result about lighting names keys.
  public init(benchResults: [BenchResult]) {
    var latest: [FieldID: BenchResult] = [:]
    var latestLighting: [LightingKey: BenchResult] = [:]
    for result in benchResults {
      for field in result.fields where !Self.isLighting(field) {
        latest[field] = result
      }
      for key in result.lighting {
        latestLighting[key] = result
      }
    }
    self.latestResult = latest
    self.latestLighting = latestLighting
  }

  /// The newest bench result for the field, else whether its place and
  /// scaling are confirmed. A field outside `FieldID.all` is not proven.
  public func isProven(_ field: FieldID) -> Bool {
    latestResult[field]?.proven ?? (Self.mapConfidence[field] == .confirmed)
  }

  public func basis(_ field: FieldID) -> Basis {
    if let result = latestResult[field] {
      return .bench(label: result.label)
    }
    return .map(Self.mapConfidence[field] ?? .partial)
  }

  private static func isLighting(_ field: FieldID) -> Bool {
    switch field {
    case .strip, .light: true
    case .fan, .sensorOffset, .sensorName: false
    }
  }

  /// As `isProven(_:)`, with a lighting field judged by its key in
  /// `content`: the newest result for its key, else the key's confidence.
  /// Without `content` a lighting field has no key and is not proven.
  public func isProven(_ field: FieldID, in content: DraftContent?) -> Bool {
    guard let content,
      let key = Self.lightingKey(of: field, in: content)
    else { return isProven(field) }
    return latestLighting[key]?.proven ?? (Self.lightingConfidence[key] == .confirmed)
  }

  /// Whether what `key` stands for is confirmed: the newest result for it,
  /// else its confidence. For a key no field has, as the order of the zones.
  public func isProven(_ key: LightingKey) -> Bool {
    latestLighting[key]?.proven ?? (Self.lightingConfidence[key] == .confirmed)
  }

  /// As `basis(_:)`, with a lighting field judged by its key in `content`.
  public func basis(_ field: FieldID, in content: DraftContent?) -> Basis {
    guard let content,
      let key = Self.lightingKey(of: field, in: content)
    else { return basis(field) }
    if let result = latestLighting[key] {
      return .bench(label: result.label)
    }
    return .map(Self.lightingConfidence[key] ?? .unconfirmed)
  }

  /// Every lighting key the table of effects gives, with the strip's, the
  /// frame's, the named sources and the order of the zones.
  private static var lightingKeys: [LightingKey] {
    var keys: [LightingKey] = [.stripBrightness, .stripSwitch, .zoneOrder]
    keys += LightField.all.compactMap { lightField in
      switch lightField {
      case .parameter, .option, .hue, .saturation, .value: nil
      default: LightingKey.frame(lightField)
      }
    }
    keys.append(.effect(.none))
    keys += [.soundFlash, .soundBars, .soundSlider, .soundShift, .ambient].map {
      .effect(.computerFed($0))
    }
    for spec in EffectCatalogue.editable {
      keys.append(.effect(spec.kind))
      keys.append(.colours(spec.kind))
      keys += spec.parameters.map { .parameter(spec.kind, slot: $0.slot) }
      for option in spec.options {
        keys += LightField.optionBits.filter { option.mask & (1 << $0) != 0 }.map {
          .option(spec.kind, bit: $0)
        }
      }
    }
    keys += [LightSource.none, .flow].map { .source($0) }
    keys += (0...3).map { .source(.sensor($0)) }
    return keys
  }

  private static func confidenceByMap(_ field: FieldID) -> MapConfidence {
    switch field {
    case .strip, .light: .unconfirmed
    case .fan, .sensorOffset, .sensorName: isConfirmedByMap(field) ? .confirmed : .partial
    }
  }

  private static func isConfirmedByMap(_ field: FieldID) -> Bool {
    switch field {
    // Confirmed for sensors 1 and 2 only.
    case .sensorOffset(let sensor): sensor < 2
    // Confirmed for Sensor 1, slot 17, only.
    case .sensorName(let sensor): sensor == 0
    // Confirmed for Fan 1, slot 0, only.
    case .fan(let fan, .name): fan == 0
    case .fan(0, let fanField): !valueUnconfirmedOnFan1(fanField)
    // Of fan 2 only the mode and the preset power are confirmed.
    case .fan(1, let fanField): fanField == .mode || fanField == .presetPower
    case .fan(_, let fanField):
      fanField == .mode || fanField == .presetPower || fanField == .curveOutput(point: 0)
    // No lighting field is confirmed.
    case .strip, .light: false
    }
  }

  /// The fan 1 fields whose values are not confirmed: maximum power,
  /// fallback power, the source, and the curve points between the two ends.
  private static func valueUnconfirmedOnFan1(_ field: FanField) -> Bool {
    switch field {
    case .maxPower, .fallbackPower, .source: true
    case .curveTemperature(let point), .curveOutput(let point): (1...14).contains(point)
    default: false
    }
  }
}
