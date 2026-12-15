// The lighting part of a config report: the strip's settings and the eight
// stored records, each one effect on one run of LEDs. Every field is held as
// the device stores it. Nothing is clamped or repaired, so a value outside
// its usual range is written back as it was read.

/// A colour as stored: hue, saturation and value.
public struct HSV: Equatable, Hashable, Sendable {
  /// 0..<`hueTurn` is one turn of the colour wheel. A stored hue can lie
  /// outside it.
  public var hue: Int  // u16
  public var saturation: Int  // u8
  public var value: Int  // u8

  public static let hueTurn = 1536

  public init(hue: Int, saturation: Int, value: Int) {
    self.hue = hue
    self.saturation = saturation
    self.value = value
  }
}

/// What a record's curves follow.
public enum LightSource: Equatable, Hashable, Sendable {
  case none
  /// A temperature sensor input, 0-based.
  case sensor(Int)
  case flow
  /// A source word with no named case. Produced only by `init(raw:)`, so a
  /// value read from a device is written back as it was.
  case unknown(UInt16)

  public init(raw: UInt16) {
    switch raw {
    case 0...3: self = .sensor(Int(raw))
    case 4: self = .flow
    case 0xFFFF: self = .none
    default: self = .unknown(raw)
    }
  }

  /// A sensor outside 0...3 has no device value: it yields 0xFFFE, which
  /// reads back as `.unknown`, never as "no source" or another sensor.
  /// `ConfigBlob.apply` rejects it before anything is written.
  public var raw: UInt16 {
    switch self {
    case .sensor(let sensor): (0...3).contains(sensor) ? UInt16(sensor) : 0xFFFE
    case .flow: 4
    case .none: 0xFFFF
    case .unknown(let raw): raw
    }
  }
}

extension LightSource {
  /// This source under its name: an `.unknown` whose word has a named case
  /// is that case. Every other source is itself, a sensor the device lacks
  /// too, so that it is still refused and never written as another.
  var named: LightSource {
    if case .unknown(let raw) = self { LightSource(raw: raw) } else { self }
  }
}

/// A straight line from a source value to an output: the source's value at
/// either end, in whole units, and the output there.
public struct SourceCurve: Equatable, Sendable {
  public var inputLow: Int  // s16
  public var inputHigh: Int  // s16
  public var outputLow: Int  // u8
  public var outputHigh: Int  // u8

  public init(inputLow: Int, inputHigh: Int, outputLow: Int, outputHigh: Int) {
    self.inputLow = inputLow
    self.inputHigh = inputHigh
    self.outputLow = outputLow
    self.outputHigh = outputHigh
  }
}

/// One stored record: one effect on one run of LEDs. What a parameter, an
/// option bit of `flags` or a colour means depends on the effect.
public struct LEDRecord: Equatable, Sendable {
  public static let byteCount = 70
  public static let parameterCount = 12
  public static let colourCount = 6

  public var output: Int  // u8
  /// Counted from 0.
  public var firstLED: Int  // u8
  public var ledCount: Int  // u8
  /// 0: the record has no effect.
  public var effectCode: Int  // u8
  /// The whole word: the two switches that let the source drive a curve,
  /// and the effect's options in the low byte.
  public var flags: Int  // u16
  /// Held under its name: a source word that has one is never `.unknown`
  /// here, so a source that was set equals the same one decoded.
  public var source: LightSource {
    didSet { source = source.named }
  }
  public var smoothingRising: Int  // u8
  public var smoothingFalling: Int  // u8
  public var firstCurve: SourceCurve
  public var secondCurve: SourceCurve
  public var parameters: [Int]  // 12, s16
  public var colours: [HSV]  // 6

  public init(
    output: Int,
    firstLED: Int,
    ledCount: Int,
    effectCode: Int,
    flags: Int,
    source: LightSource,
    smoothingRising: Int,
    smoothingFalling: Int,
    firstCurve: SourceCurve,
    secondCurve: SourceCurve,
    parameters: [Int],
    colours: [HSV]
  ) {
    self.output = output
    self.firstLED = firstLED
    self.ledCount = ledCount
    self.effectCode = effectCode
    self.flags = flags
    self.source = source.named
    self.smoothingRising = smoothingRising
    self.smoothingFalling = smoothingFalling
    self.firstCurve = firstCurve
    self.secondCurve = secondCurve
    self.parameters = parameters
    self.colours = colours
  }

  public var isInUse: Bool { effectCode != 0 }

  /// This record as a zone that is not used has it: the first LED alone,
  /// no effect, no source, smoothing 10 and 15, both curves from 0 to 100.
  /// Whatever else the record has stays: its parameters, its colours, its
  /// flags and what no field shows.
  public func notUsed() -> LEDRecord {
    var record = self
    record.firstLED = 0
    record.ledCount = 1
    record.effectCode = 0
    record.source = .none
    record.smoothingRising = 10
    record.smoothingFalling = 15
    let emptyCurve = SourceCurve(inputLow: 0, inputHigh: 100, outputLow: 0, outputHigh: 100)
    record.firstCurve = emptyCurve
    record.secondCurve = emptyCurve
    return record
  }
}

public struct StripSettings: Equatable, Sendable {
  public var brightness: Int  // u8
  public var isOff: Bool

  public init(brightness: Int, isOff: Bool) {
    self.brightness = brightness
    self.isOff = isOff
  }
}

public struct Lighting: Equatable, Sendable {
  public static let recordCount = 8
  /// The most LEDs one output drives.
  public static let ledLimit = 90

  public var strip: StripSettings
  public var records: [LEDRecord]  // 8

  public init(strip: StripSettings, records: [LEDRecord]) {
    self.strip = strip
    self.records = records
  }
}
