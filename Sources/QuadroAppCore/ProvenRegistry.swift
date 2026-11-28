/// How far a field's place and scaling are confirmed.
public enum MapConfidence: Equatable, Sendable { case confirmed, partial }

/// What a test on a real device showed for some fields.
public struct BenchResult: Equatable, Sendable {
  public var fields: [FieldID]
  public var proven: Bool
  /// A name for the result.
  public var label: String

  public init(fields: [FieldID], proven: Bool, label: String) {
    self.fields = fields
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
    uniqueKeysWithValues: FieldID.all.map { ($0, isConfirmedByMap($0) ? .confirmed : .partial) })

  /// Bench results, oldest first.
  public static let benchResults: [BenchResult] = []

  public static let current = ProvenRegistry(benchResults: benchResults)

  private let latestResult: [FieldID: BenchResult]

  /// `benchResults` are oldest first: a later result for a field replaces an
  /// earlier one.
  public init(benchResults: [BenchResult]) {
    var latest: [FieldID: BenchResult] = [:]
    for result in benchResults {
      for field in result.fields {
        latest[field] = result
      }
    }
    self.latestResult = latest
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
