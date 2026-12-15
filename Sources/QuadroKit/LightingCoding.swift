/// Where the lighting fields sit in a config report: the strip block, then
/// the eight records one after another. Offsets of the strip block are
/// absolute; a record's are a base plus a field offset. Multi-byte values
/// are big-endian. The placing is not yet confirmed.
enum LightLayout {
  static let stripBrightness = 0x18A
  static let stripFlags = 0x18B
  /// The one bit of the strip flags with a field. The others are kept.
  static let stripOff: UInt16 = 0x0002

  static func record(_ n: Int) -> Int { 0x18D + LEDRecord.byteCount * n }

  enum Record {
    static let output = 0
    static let firstLED = 1
    static let ledCount = 2
    static let effectCode = 3
    static let flags = 4
    static let source = 6
    static let smoothingRising = 8
    static let smoothingFalling = 9
    static let firstCurve = 10
    static let secondCurve = 16
    static let parameters = 22
    static let colours = 46
  }

  enum Curve {
    static let inputLow = 0
    static let inputHigh = 2
    static let outputLow = 4
    static let outputHigh = 5
  }

  enum Colour {
    static let size = 4
    static let hue = 0
    static let saturation = 2
    static let value = 3
  }
}

/// One stored field of a record: where it sits in the record, how wide it
/// is, its value, and its name for an `ApplyError`.
private struct RecordField {
  enum Width { case u8, u16, s16 }

  var offset: Int
  var width: Width
  var value: Int
  var name: String
}

extension LEDRecord {
  /// The record's 70 bytes. A value wider than its field is cut to the
  /// field's width here, and parameters or colours beyond the record's
  /// twelve and six are left out; `ConfigBlob.apply` refuses such a record.
  public var bytes: [UInt8] {
    var bytes = [UInt8](repeating: 0, count: Self.byteCount)
    for field in fields {
      switch field.width {
      case .u8: bytes[field.offset] = UInt8(truncatingIfNeeded: field.value)
      case .u16, .s16:
        bytes.setBE16(UInt16(truncatingIfNeeded: field.value), at: field.offset)
      }
    }
    return bytes
  }

  /// Every stored field, in the order of the record.
  private var fields: [RecordField] {
    typealias Field = LightLayout.Record
    var fields = [
      RecordField(offset: Field.output, width: .u8, value: output, name: "output"),
      RecordField(offset: Field.firstLED, width: .u8, value: firstLED, name: "firstLED"),
      RecordField(offset: Field.ledCount, width: .u8, value: ledCount, name: "ledCount"),
      RecordField(offset: Field.effectCode, width: .u8, value: effectCode, name: "effectCode"),
      RecordField(offset: Field.flags, width: .u16, value: flags, name: "flags"),
      RecordField(offset: Field.source, width: .u16, value: Int(source.raw), name: "source"),
      RecordField(
        offset: Field.smoothingRising, width: .u8, value: smoothingRising,
        name: "smoothingRising"),
      RecordField(
        offset: Field.smoothingFalling, width: .u8, value: smoothingFalling,
        name: "smoothingFalling"),
    ]
    for (curve, base, name) in [
      (firstCurve, Field.firstCurve, "firstCurve"), (secondCurve, Field.secondCurve, "secondCurve"),
    ] {
      typealias End = LightLayout.Curve
      fields += [
        RecordField(
          offset: base + End.inputLow, width: .s16, value: curve.inputLow,
          name: "\(name).inputLow"),
        RecordField(
          offset: base + End.inputHigh, width: .s16, value: curve.inputHigh,
          name: "\(name).inputHigh"),
        RecordField(
          offset: base + End.outputLow, width: .u8, value: curve.outputLow,
          name: "\(name).outputLow"),
        RecordField(
          offset: base + End.outputHigh, width: .u8, value: curve.outputHigh,
          name: "\(name).outputHigh"),
      ]
    }
    for (slot, parameter) in parameters.prefix(Self.parameterCount).enumerated() {
      fields.append(
        RecordField(
          offset: Field.parameters + 2 * slot, width: .s16, value: parameter,
          name: "parameters[\(slot)]"))
    }
    for (slot, colour) in colours.prefix(Self.colourCount).enumerated() {
      typealias Part = LightLayout.Colour
      let base = Field.colours + Part.size * slot
      fields += [
        RecordField(
          offset: base + Part.hue, width: .u16, value: colour.hue, name: "colours[\(slot)].hue"),
        RecordField(
          offset: base + Part.saturation, width: .u8, value: colour.saturation,
          name: "colours[\(slot)].saturation"),
        RecordField(
          offset: base + Part.value, width: .u8, value: colour.value,
          name: "colours[\(slot)].value"),
      ]
    }
    return fields
  }

  /// Checks the range of every field and collects its bytes at `base`.
  fileprivate func collect(
    at base: Int, _ name: String, into writes: inout FieldWrites
  ) throws(ApplyError) {
    if case .sensor(let sensor) = source, !(0...3).contains(sensor) {
      throw .valueDoesNotFit(field: "\(name).source", value: sensor)
    }
    for field in fields {
      let offset = base + field.offset
      let fieldName = "\(name).\(field.name)"
      switch field.width {
      case .u8: try writes.byte(field.value, at: offset, fieldName)
      case .u16: try writes.unsigned(field.value, at: offset, fieldName)
      case .s16: try writes.signed(field.value, at: offset, fieldName)
      }
    }
  }
}

extension ConfigBlob {
  /// The bytes the lighting is stored in, as they are: the strip block and
  /// the eight records, with the bits and bytes no field reads.
  public var lightingBytes: ArraySlice<UInt8> {
    bytes[LightLayout.stripBrightness..<LightLayout.record(Lighting.recordCount)]
  }

  /// The lighting this report holds. Every 563 bytes decode: no value is
  /// refused, clamped or repaired.
  public func decodeLighting() -> Lighting {
    Lighting(
      strip: StripSettings(
        brightness: Int(bytes[LightLayout.stripBrightness]),
        isOff: bytes.be16(LightLayout.stripFlags) & LightLayout.stripOff != 0),
      records: (0..<Lighting.recordCount).map {
        LEDRecord(decoding: bytes, at: LightLayout.record($0))
      })
  }
}

extension Lighting {
  /// How many bytes the lighting takes in a config report: the strip's
  /// three and the eight records.
  public static let byteCount = 3 + recordCount * LEDRecord.byteCount

  /// The lighting those bytes hold, as they lie in a config report: the
  /// strip's brightness, its flags, the records. `nil` unless there are
  /// `byteCount` of them. No value is refused, clamped or repaired.
  public init?(bytes: [UInt8]) {
    guard bytes.count == Self.byteCount else { return nil }
    self.init(
      strip: StripSettings(
        brightness: Int(bytes[0]), isOff: bytes.be16(1) & LightLayout.stripOff != 0),
      records: (0..<Self.recordCount).map {
        LEDRecord(decoding: bytes, at: 3 + LEDRecord.byteCount * $0)
      })
  }

  /// The lighting as it lies in a config report. Of the strip's flags only
  /// the switch is in the model, so the other bits are 0 here; a value
  /// wider than its field is cut as `LEDRecord.bytes` cuts it.
  public var bytes: [UInt8] {
    var bytes = [UInt8(truncatingIfNeeded: strip.brightness)]
    let flags = strip.isOff ? LightLayout.stripOff : 0
    bytes += [UInt8(flags >> 8), UInt8(flags & 0xFF)]
    for record in records { bytes += record.bytes }
    return bytes
  }
}

extension LEDRecord {
  /// The record whose 70 bytes begin at `base` of `bytes`.
  fileprivate init(decoding bytes: [UInt8], at base: Int) {
    typealias Field = LightLayout.Record
    func byte(_ offset: Int) -> Int { Int(bytes[base + offset]) }
    func curve(_ offset: Int) -> SourceCurve {
      typealias End = LightLayout.Curve
      return SourceCurve(
        inputLow: Int(bytes.sbe16(base + offset + End.inputLow)),
        inputHigh: Int(bytes.sbe16(base + offset + End.inputHigh)),
        outputLow: byte(offset + End.outputLow),
        outputHigh: byte(offset + End.outputHigh))
    }
    self.init(
      output: byte(Field.output),
      firstLED: byte(Field.firstLED),
      ledCount: byte(Field.ledCount),
      effectCode: byte(Field.effectCode),
      flags: Int(bytes.be16(base + Field.flags)),
      source: LightSource(raw: bytes.be16(base + Field.source)),
      smoothingRising: byte(Field.smoothingRising),
      smoothingFalling: byte(Field.smoothingFalling),
      firstCurve: curve(Field.firstCurve),
      secondCurve: curve(Field.secondCurve),
      parameters: (0..<LEDRecord.parameterCount).map {
        Int(bytes.sbe16(base + Field.parameters + 2 * $0))
      },
      colours: (0..<LEDRecord.colourCount).map {
        typealias Part = LightLayout.Colour
        let colour = Field.colours + Part.size * $0
        return HSV(
          hue: Int(bytes.be16(base + colour + Part.hue)),
          saturation: byte(colour + Part.saturation),
          value: byte(colour + Part.value))
      })
  }
}

extension ConfigBlob {
  /// The counts `apply` needs before it reads a value: eight records, each
  /// with twelve parameters and six colours.
  static func checkCounts(_ lighting: Lighting) throws(ApplyError) {
    func check(_ actual: Int, _ expected: Int, _ field: String) throws(ApplyError) {
      guard actual == expected else {
        throw .wrongCount(field: field, expected: expected, actual: actual)
      }
    }
    try check(lighting.records.count, Lighting.recordCount, "lighting.records")
    for (n, record) in lighting.records.enumerated() {
      try check(
        record.parameters.count, LEDRecord.parameterCount, "lighting.records[\(n)].parameters")
      try check(record.colours.count, LEDRecord.colourCount, "lighting.records[\(n)].colours")
    }
  }

  /// Not static: the strip's flags are merged with the bits this blob
  /// already has.
  func collect(_ lighting: Lighting, into writes: inout FieldWrites) throws(ApplyError) {
    try writes.byte(
      lighting.strip.brightness, at: LightLayout.stripBrightness, "lighting.strip.brightness")
    var flags = bytes.be16(LightLayout.stripFlags) & ~LightLayout.stripOff
    if lighting.strip.isOff { flags |= LightLayout.stripOff }
    writes.words.append((LightLayout.stripFlags, flags))
    for (n, record) in lighting.records.enumerated() {
      try record.collect(at: LightLayout.record(n), "lighting.records[\(n)]", into: &writes)
    }
  }
}
