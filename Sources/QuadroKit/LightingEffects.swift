// What a record's effect code means, and for each effect that can be edited
// which parameter sits in which slot, which option is which bit of the flags,
// what each colour slot is and what the two curves drive. One table, read by
// everything that shows, checks or draws a record. A record itself stays as
// stored; an effect's meaning is a view of it. The table is not yet confirmed.

/// An effect that only shows something while a computer feeds it. It is
/// named when found on a device and kept as stored, never edited.
public enum ComputerFedEffect: Equatable, Hashable, Sendable {
  case soundFlash, soundBars, soundSlider, soundShift, ambient
}

public enum EffectKind: Equatable, Hashable, Sendable {
  /// The record has no effect.
  case none
  case singleColour, breathing, rotatingRainbow, blinking, colourChange, sequence, scanner, laser
  case wave, colourSequence, colourShift, barGraph, flame, rain, snowfall, stardust
  case colourSwitch, swipingRainbow, colourGradient
  case computerFed(ComputerFedEffect)
  /// A code with no named case. Produced only by `init(code:)`, so a code
  /// read from a device is written back as it was.
  case unknown(UInt8)

  /// The kind of a stored effect code. A code wider than the field's one
  /// byte has no kind of its own and reads as `.unknown` of its low byte;
  /// `ConfigBlob.apply` refuses a record that holds one.
  public init(code: Int) {
    switch code {
    case 0x00: self = .none
    case 0x01: self = .singleColour
    case 0x02: self = .breathing
    case 0x03: self = .rotatingRainbow
    case 0x04: self = .blinking
    case 0x05: self = .colourChange
    case 0x07: self = .sequence
    case 0x08: self = .scanner
    case 0x09: self = .laser
    case 0x0A: self = .wave
    case 0x0B: self = .colourSequence
    case 0x0C: self = .colourShift
    case 0x0D: self = .barGraph
    case 0x0E: self = .flame
    case 0x0F: self = .rain
    case 0x10: self = .snowfall
    case 0x11: self = .stardust
    case 0x12: self = .colourSwitch
    case 0x13: self = .swipingRainbow
    case 0x14: self = .computerFed(.soundFlash)
    case 0x15: self = .computerFed(.soundBars)
    case 0x16: self = .computerFed(.soundSlider)
    case 0x17: self = .computerFed(.soundShift)
    case 0x18: self = .computerFed(.ambient)
    case 0x21: self = .colourGradient
    default: self = .unknown(UInt8(truncatingIfNeeded: code))
    }
  }

  public var code: Int {
    switch self {
    case .none: 0x00
    case .singleColour: 0x01
    case .breathing: 0x02
    case .rotatingRainbow: 0x03
    case .blinking: 0x04
    case .colourChange: 0x05
    case .sequence: 0x07
    case .scanner: 0x08
    case .laser: 0x09
    case .wave: 0x0A
    case .colourSequence: 0x0B
    case .colourShift: 0x0C
    case .barGraph: 0x0D
    case .flame: 0x0E
    case .rain: 0x0F
    case .snowfall: 0x10
    case .stardust: 0x11
    case .colourSwitch: 0x12
    case .swipingRainbow: 0x13
    case .computerFed(.soundFlash): 0x14
    case .computerFed(.soundBars): 0x15
    case .computerFed(.soundSlider): 0x16
    case .computerFed(.soundShift): 0x17
    case .computerFed(.ambient): 0x18
    case .colourGradient: 0x21
    case .unknown(let code): Int(code)
    }
  }

  /// Whether the effect runs with no computer and has an entry in
  /// `EffectCatalogue`.
  public var isEditable: Bool {
    switch self {
    case .singleColour, .breathing, .rotatingRainbow, .blinking, .colourChange, .sequence,
      .scanner, .laser, .wave, .colourSequence, .colourShift, .barGraph, .flame, .rain,
      .snowfall, .stardust, .colourSwitch, .swipingRainbow, .colourGradient:
      true
    case .none, .computerFed, .unknown: false
    }
  }

  /// Whether the effect shows a sensor's value and so is of no use without
  /// a source.
  public var needsSource: Bool {
    switch self {
    case .colourSwitch, .barGraph: true
    case .none, .singleColour, .breathing, .rotatingRainbow, .blinking, .colourChange, .sequence,
      .scanner, .laser, .wave, .colourSequence, .colourShift, .flame, .rain, .snowfall,
      .stardust, .swipingRainbow, .colourGradient, .computerFed, .unknown:
      false
    }
  }
}

extension LEDRecord {
  public var kind: EffectKind { EffectKind(code: effectCode) }
}

// MARK: - What a spec is made of

public enum EffectParameter: Hashable, Sendable {
  case speed, intensity, pauseAtBrightest, pauseAtDimmest
  case colourRange, colourCount, colourChangeSpeed, totalArea
  case smoothness, width, pauseAfter, pauseBefore
  case startDelay, shortestInterval, longestInterval
  case dropSpeed, drops, dropSize, dropSmoothness, runTime
  case pointSpeed, pointSmoothness, pointSize
  case emptyAt, fullAt, rotation, partCount, stepCount
  /// The value at which one step, part or colour ends and the next begins,
  /// counted from 0.
  case limit(Int)
  /// A slot the effect needs at one value. It has no control, and an effect
  /// can have several.
  case fixed
}

public struct ParameterSpec: Sendable {
  public var parameter: EffectParameter
  /// Which of the record's twelve parameters.
  public var slot: Int
  /// What can be entered, in stored units.
  public var range: ClosedRange<Int>
  /// What choosing the effect writes.
  public var initial: Int

  public init(parameter: EffectParameter, slot: Int, range: ClosedRange<Int>, initial: Int) {
    self.parameter = parameter
    self.slot = slot
    self.range = range
    self.initial = initial
  }
}

public enum EffectOption: Hashable, Sendable {
  case reverse, reverseRotation, circular
  case fade, fadeIn, fadeOut, fadeParts
  case random, randomColour, slideColours, colourMode2, colourChange
  case showBar, showParts, showPeak, blink
  /// Bits the effect needs set. They have no control.
  case fixed
}

public struct OptionSpec: Sendable {
  public var option: EffectOption
  /// The option's bits in the low byte of the record's flags. It is on
  /// when all of them are set.
  public var mask: Int
  /// What choosing the effect writes.
  public var initial: Bool

  public init(option: EffectOption, mask: Int, initial: Bool) {
    self.option = option
    self.mask = mask
    self.initial = initial
  }
}

public enum ColourRole: Hashable, Sendable {
  case colour, background, start, peak
  /// A colour of the effect's list, a step's colour, a part's colour:
  /// counted from 0.
  case listed(Int)
  case step(Int)
  case part(Int)
  /// A slot the effect needs at one colour. It has no control, and an
  /// effect can have several.
  case fixed
}

/// What a curve of the record drives when its switch is on.
public enum CurveUse: Sendable {
  case speed, brightness, saturation, intensity, rotation, unused
}

public struct EffectSpec: Sendable {
  public var kind: EffectKind
  public var parameters: [ParameterSpec]
  public var options: [OptionSpec]
  /// The role of each colour slot the effect uses, from slot 0.
  public var colours: [ColourRole]
  /// What choosing the effect writes into the six colour slots.
  public var initialColours: [HSV]
  /// For an effect with a list of colours, steps or parts: the parameter
  /// that holds the list's length, how short and long the list can be, and
  /// what is added to the stored value to give the length.
  public var counted: (parameter: EffectParameter, range: ClosedRange<Int>, offset: Int)?
  /// What the first and the second curve drive.
  public var curves: (CurveUse, CurveUse)

  public init(
    kind: EffectKind,
    parameters: [ParameterSpec],
    options: [OptionSpec],
    colours: [ColourRole],
    initialColours: [HSV],
    counted: (parameter: EffectParameter, range: ClosedRange<Int>, offset: Int)?,
    curves: (CurveUse, CurveUse)
  ) {
    self.kind = kind
    self.parameters = parameters
    self.options = options
    self.colours = colours
    self.initialColours = initialColours
    self.counted = counted
    self.curves = curves
  }

  /// `record` as it is when this effect has just been chosen for it: the
  /// run of LEDs and the output are kept, and everything else is the
  /// effect's own, so no record is part one effect and part another. The
  /// source is none with both of its switches off, and the curves are those
  /// of a record without a source.
  public func initialRecord(keeping record: LEDRecord) -> LEDRecord {
    var values = [Int](repeating: 0, count: LEDRecord.parameterCount)
    for parameter in parameters {
      values[parameter.slot] = parameter.initial
    }
    return LEDRecord(
      output: record.output,
      firstLED: record.firstLED,
      ledCount: record.ledCount,
      effectCode: kind.code,
      flags: options.filter(\.initial).reduce(0) { $0 | $1.mask },
      source: .none,
      smoothingRising: 10,
      smoothingFalling: 15,
      firstCurve: SourceCurve(inputLow: 0, inputHigh: 1000, outputLow: 1, outputHigh: 100),
      secondCurve: SourceCurve(inputLow: 0, inputHigh: 1000, outputLow: 1, outputHigh: 255),
      parameters: values,
      colours: initialColours)
  }
}

// MARK: - A record read through its spec

/// A record read through its effect's `EffectSpec`. Reads only: nothing here
/// changes or repairs a value, and one outside its range reads as stored.
public struct EffectView: Sendable {
  public let record: LEDRecord
  public let spec: EffectSpec

  /// `nil` for a record whose effect has no spec: none, one a computer
  /// feeds, an unknown code.
  public init?(_ record: LEDRecord) {
    guard let spec = EffectCatalogue.spec(record.kind) else { return nil }
    self.record = record
    self.spec = spec
  }

  /// The stored value of a parameter, or `nil` when the effect has none of
  /// that name.
  public subscript(_ parameter: EffectParameter) -> Int? {
    guard let slot = spec.parameters.first(where: { $0.parameter == parameter })?.slot,
      record.parameters.indices.contains(slot)
    else { return nil }
    return record.parameters[slot]
  }

  public func isOn(_ option: EffectOption) -> Bool? {
    guard let mask = spec.options.first(where: { $0.option == option })?.mask else { return nil }
    return record.flags & mask == mask
  }

  public func colour(_ role: ColourRole) -> HSV? {
    guard let slot = spec.colours.firstIndex(of: role), record.colours.indices.contains(slot)
    else { return nil }
    return record.colours[slot]
  }

  /// How many colours, steps or parts the record's list has, as stored; a
  /// stored count outside the list's range is not brought into it. `nil`
  /// for an effect without such a list.
  public var listLength: Int? {
    guard let counted = spec.counted, let stored = self[counted.parameter] else { return nil }
    return stored + counted.offset
  }

  /// The colour slots of the effect's list, in order. A list without a
  /// count has every one of its colours, always. A list with one has as
  /// many as the stored count says, taken inside the list's range. Empty
  /// for an effect without a list.
  public var listSlots: [Int] {
    let listed = spec.colours.indices.filter { slot in
      guard record.colours.indices.contains(slot) else { return false }
      switch spec.colours[slot] {
      case .listed, .step, .part: return true
      case .colour, .background, .start, .peak, .fixed: return false
      }
    }
    guard let counted = spec.counted else { return listed }
    guard let length = listLength else { return [] }
    return Array(
      listed.prefix(min(max(length, counted.range.lowerBound), counted.range.upperBound)))
  }

  /// The colours the effect shows, in slot order: every slot with a role
  /// but the fixed ones, and of a counted list as many as it is long.
  public var coloursInUse: [HSV] {
    let length = listLength
    return zip(spec.colours, record.colours).compactMap { role, colour in
      switch role {
      case .fixed: return nil
      case .colour, .background, .start, .peak: return colour
      case .listed(let index), .step(let index), .part(let index):
        guard spec.counted != nil else { return colour }
        guard let length, index < length else { return nil }
        return colour
      }
    }
  }
}

// MARK: - The table

public enum EffectCatalogue {
  /// The entry of an effect that can be edited; `nil` for every other kind.
  public static func spec(_ kind: EffectKind) -> EffectSpec? {
    editable.first { $0.kind == kind }
  }

  /// The effects that can be edited, in the order of their codes.
  public static let editable: [EffectSpec] = [
    singleColour, breathing, rotatingRainbow, blinking, colourChange, sequence,
    runner(.scanner), runner(.laser), wave, colourSequence, colourShift, barGraph, flame,
    falling(.rain), falling(.snowfall), falling(.stardust), colourSwitch, swipingRainbow,
    colourGradient,
  ]

  // The colours a QUADRO is delivered with.
  private static let dimWhite = HSV(hue: 0, saturation: 0, value: 15)
  private static let red = HSV(hue: 0, saturation: 255, value: 255)
  private static let green = HSV(hue: 509, saturation: 255, value: 255)
  private static let blue = HSV(hue: 1023, saturation: 255, value: 255)
  private static let yellow = HSV(hue: 250, saturation: 255, value: 255)
  private static let nearWhite = HSV(hue: 462, saturation: 16, value: 255)

  /// For an effect whose slot 0 is its background.
  private static let backgroundFirst = [dimWhite, red, green, blue, yellow, nearWhite]
  /// For an effect whose slot 0 is its colour, or the first of its list.
  private static let colourFirst = [red, green, blue, yellow, nearWhite, red]

  private static let percent = 0...100
  private static let fromOne = 1...100
  /// A value in whole units of the source, as wide as its slot.
  private static let sensorUnits = Int(Int16.min)...Int(Int16.max)

  private static func parameter(
    _ parameter: EffectParameter, slot: Int, _ range: ClosedRange<Int>, initial: Int
  ) -> ParameterSpec {
    ParameterSpec(parameter: parameter, slot: slot, range: range, initial: initial)
  }

  private static func fixed(slot: Int, _ value: Int) -> ParameterSpec {
    ParameterSpec(parameter: .fixed, slot: slot, range: value...value, initial: value)
  }

  private static func option(_ option: EffectOption, _ mask: Int, on: Bool = false) -> OptionSpec {
    OptionSpec(option: option, mask: mask, initial: on)
  }

  private static func listed(_ count: Int) -> [ColourRole] { (0..<count).map { .listed($0) } }

  private static let singleColour = EffectSpec(
    kind: .singleColour, parameters: [], options: [], colours: [.colour],
    initialColours: colourFirst, counted: nil, curves: (.brightness, .saturation))

  private static let breathing = EffectSpec(
    kind: .breathing,
    parameters: [
      parameter(.speed, slot: 0, fromOne, initial: 60),
      parameter(.intensity, slot: 1, fromOne, initial: 80),
      parameter(.pauseAtBrightest, slot: 2, fromOne, initial: 5),
      parameter(.pauseAtDimmest, slot: 3, fromOne, initial: 20),
    ],
    options: [], colours: [.colour], initialColours: colourFirst, counted: nil,
    curves: (.speed, .intensity))

  private static let rotatingRainbow = EffectSpec(
    kind: .rotatingRainbow,
    parameters: [
      parameter(.speed, slot: 0, percent, initial: 50),
      parameter(.colourRange, slot: 1, percent, initial: 100),
    ],
    options: [option(.reverse, 0x02)], colours: [.start], initialColours: colourFirst,
    counted: nil, curves: (.speed, .brightness))

  private static let blinking = EffectSpec(
    kind: .blinking,
    parameters: [
      parameter(.speed, slot: 0, fromOne, initial: 40),
      parameter(.colourCount, slot: 1, 1...5, initial: 1),
    ],
    options: [
      option(.fadeIn, 0x02, on: true), option(.fadeOut, 0x04, on: true),
      option(.randomColour, 0x08), option(.slideColours, 0x10),
    ],
    colours: [.background] + listed(5), initialColours: backgroundFirst,
    counted: (.colourCount, 1...5, 0), curves: (.speed, .brightness))

  private static let colourChange = EffectSpec(
    kind: .colourChange,
    parameters: [
      parameter(.speed, slot: 0, fromOne, initial: 40),
      parameter(.colourCount, slot: 1, 1...6, initial: 2),
    ],
    options: [
      option(.fade, 0x04, on: true), option(.randomColour, 0x08), option(.slideColours, 0x10),
    ],
    colours: listed(6), initialColours: colourFirst, counted: (.colourCount, 1...6, 0),
    curves: (.speed, .brightness))

  private static let sequence = EffectSpec(
    kind: .sequence,
    parameters: [
      parameter(.speed, slot: 0, fromOne, initial: 25),
      parameter(.smoothness, slot: 1, percent, initial: 30),
      parameter(.colourCount, slot: 2, 1...5, initial: 2),
      parameter(.pauseAfter, slot: 3, fromOne, initial: 10),
      parameter(.pauseBefore, slot: 4, fromOne, initial: 5),
    ],
    options: [option(.reverse, 0x02), option(.fade, 0x04), option(.randomColour, 0x08)],
    colours: [.background] + listed(5), initialColours: backgroundFirst,
    counted: (.colourCount, 1...5, 0), curves: (.speed, .brightness))

  /// Scanner and Laser: the same settings under two codes.
  private static func runner(_ kind: EffectKind) -> EffectSpec {
    EffectSpec(
      kind: kind,
      parameters: [
        parameter(.speed, slot: 0, percent, initial: 25),
        parameter(.smoothness, slot: 1, percent, initial: 40),
        parameter(.width, slot: 2, fromOne, initial: 20),
        parameter(.startDelay, slot: 3, percent, initial: 0),
        parameter(.shortestInterval, slot: 4, percent, initial: 0),
        parameter(.longestInterval, slot: 5, percent, initial: 0),
      ],
      options: [
        option(.reverse, 0x02), option(.random, 0x08), option(.colourMode2, 0x20),
        option(.colourChange, 0x40), option(.circular, 0x80),
      ],
      colours: [.background] + listed(2), initialColours: backgroundFirst, counted: nil,
      curves: (.speed, .brightness))
  }

  /// Slots 4 and 6 have no entry: what they hold is not placed.
  private static let wave = EffectSpec(
    kind: .wave,
    parameters: [
      parameter(.speed, slot: 0, percent, initial: 25),
      parameter(.smoothness, slot: 1, percent, initial: 40),
      parameter(.width, slot: 2, fromOne, initial: 20),
      parameter(.colourCount, slot: 3, 1...5, initial: 1),
      parameter(.startDelay, slot: 5, percent, initial: 0),
      parameter(.longestInterval, slot: 7, percent, initial: 0),
    ],
    options: [option(.reverse, 0x02), option(.random, 0x08), option(.circular, 0x80)],
    colours: [.background] + listed(5), initialColours: backgroundFirst,
    counted: (.colourCount, 1...5, 0), curves: (.speed, .brightness))

  private static let colourSequence = EffectSpec(
    kind: .colourSequence,
    parameters: [
      parameter(.speed, slot: 0, fromOne, initial: 30),
      parameter(.smoothness, slot: 1, percent, initial: 40),
      fixed(slot: 2, 1),
      parameter(.colourCount, slot: 3, 1...6, initial: 2),
      parameter(.colourChangeSpeed, slot: 4, fromOne, initial: 80),
    ],
    options: [option(.reverse, 0x02), option(.randomColour, 0x08)],
    colours: listed(6), initialColours: colourFirst, counted: (.colourCount, 1...6, 0),
    curves: (.speed, .brightness))

  private static let colourShift = EffectSpec(
    kind: .colourShift,
    parameters: [
      parameter(.speed, slot: 0, percent, initial: 30),
      parameter(.colourRange, slot: 1, percent, initial: 50),
      parameter(.totalArea, slot: 2, fromOne, initial: 25),
    ],
    options: [option(.reverse, 0x02)], colours: [.colour], initialColours: colourFirst,
    counted: nil, curves: (.speed, .brightness))

  /// The bar has one part more than limits in use; the stored count is the
  /// number of limits. How long the peak is held has no entry: its slot is
  /// not placed.
  private static let barGraph = EffectSpec(
    kind: .barGraph,
    parameters: [
      parameter(.emptyAt, slot: 0, sensorUnits, initial: 0),
      parameter(.fullAt, slot: 1, sensorUnits, initial: 100),
      parameter(.rotation, slot: 2, percent, initial: 0),
      parameter(.partCount, slot: 3, 0...3, initial: 1),
      parameter(.limit(0), slot: 4, sensorUnits, initial: 50),
      parameter(.limit(1), slot: 5, sensorUnits, initial: 100),
      parameter(.limit(2), slot: 6, sensorUnits, initial: 100),
    ],
    options: [
      option(.fadeParts, 0x01), option(.showBar, 0x02, on: true),
      option(.showParts, 0x04, on: true), option(.reverse, 0x08), option(.showPeak, 0x20),
      option(.blink, 0x80),
    ],
    colours: [.background, .peak] + (0..<4).map { .part($0) },
    initialColours: [dimWhite, nearWhite, red, green, blue, yellow],
    counted: (.partCount, 1...4, 1), curves: (.rotation, .brightness))

  private static let flame = EffectSpec(
    kind: .flame, parameters: [parameter(.intensity, slot: 0, fromOne, initial: 50)],
    options: [], colours: [.background], initialColours: backgroundFirst, counted: nil,
    curves: (.intensity, .unused))

  /// Rain, Snowfall and Stardust: the same settings under three codes. Bit
  /// 0x10 of their flags has no entry: what it does is not placed.
  private static func falling(_ kind: EffectKind) -> EffectSpec {
    EffectSpec(
      kind: kind,
      parameters: [
        parameter(.dropSpeed, slot: 0, fromOne, initial: 50),
        parameter(.drops, slot: 1, 1...4, initial: 2),
        parameter(.dropSize, slot: 2, fromOne, initial: 20),
        parameter(.dropSmoothness, slot: 3, fromOne, initial: 50),
        parameter(.runTime, slot: 4, percent, initial: 50),
        parameter(.shortestInterval, slot: 5, percent, initial: 0),
        parameter(.longestInterval, slot: 6, percent, initial: 0),
      ],
      options: [option(.reverse, 0x02), option(.random, 0x08)],
      colours: [.background, .colour], initialColours: backgroundFirst, counted: nil,
      curves: (.speed, .brightness))
  }

  /// One step more than limits in use; the stored count is the number of
  /// limits. A limit not in use holds 100. Its brightness is the first
  /// curve's.
  private static let colourSwitch = EffectSpec(
    kind: .colourSwitch,
    parameters: [
      parameter(.stepCount, slot: 0, 1...5, initial: 1),
      fixed(slot: 1, 0),
      parameter(.limit(0), slot: 2, sensorUnits, initial: 25),
      parameter(.limit(1), slot: 3, sensorUnits, initial: 100),
      parameter(.limit(2), slot: 4, sensorUnits, initial: 100),
      parameter(.limit(3), slot: 5, sensorUnits, initial: 100),
      parameter(.limit(4), slot: 6, sensorUnits, initial: 100),
      fixed(slot: 7, 100),
    ],
    options: [option(.fade, 0x01), option(.blink, 0x02)],
    colours: (0..<6).map { .step($0) },
    initialColours: [blue, red, green, yellow, nearWhite, red],
    counted: (.stepCount, 2...6, 1), curves: (.brightness, .unused))

  private static let swipingRainbow = EffectSpec(
    kind: .swipingRainbow,
    parameters: [
      parameter(.pointSpeed, slot: 0, fromOne, initial: 35),
      parameter(.pointSmoothness, slot: 1, fromOne, initial: 10),
      parameter(.pointSize, slot: 2, fromOne, initial: 5),
      parameter(.colourChangeSpeed, slot: 3, fromOne, initial: 90),
      parameter(.colourRange, slot: 4, fromOne, initial: 25),
    ],
    options: [option(.reverse, 0x01)], colours: [.colour], initialColours: colourFirst,
    counted: nil, curves: (.speed, .brightness))

  /// One colour more than limits in use; the stored count is the number of
  /// limits. A limit is in tenths of a percent of the zone.
  private static let colourGradient = EffectSpec(
    kind: .colourGradient,
    parameters: [
      fixed(slot: 0, 0),
      fixed(slot: 1, 1000),
      parameter(.rotation, slot: 2, percent, initial: 0),
      parameter(.colourCount, slot: 3, 1...3, initial: 3),
      parameter(.limit(0), slot: 4, 10...990, initial: 250),
      parameter(.limit(1), slot: 5, 10...990, initial: 500),
      parameter(.limit(2), slot: 6, 10...990, initial: 750),
    ],
    options: [
      option(.fixed, 0x07, on: true), option(.reverse, 0x08), option(.reverseRotation, 0x10),
    ],
    colours: [.fixed, .fixed] + listed(4),
    initialColours: [
      HSV(hue: 0, saturation: 0, value: 0), HSV(hue: 0, saturation: 0, value: 5), red, green,
      blue, yellow,
    ],
    counted: (.colourCount, 2...4, 1), curves: (.rotation, .brightness))
}
