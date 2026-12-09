public enum ApplyError: Error, Equatable {
  case valueDoesNotFit(field: String, value: Int)
  case wrongCount(field: String, expected: Int, actual: Int)
}

/// Where the mapped fields sit in a config report. Offsets are absolute; the
/// per-fan blocks are a base plus a field offset.
private enum Layout {
  static let channels = 4
  static let curvePoints = 16

  static func sensorOffset(_ sensor: Int) -> Int { 0x0A + 2 * sensor }
  static func setup(_ fan: Int) -> Int { 0x12 + 9 * fan }
  static func controller(_ fan: Int) -> Int { 0x36 + 0x55 * fan }

  enum Setup {
    static let flags = 0
    static let minPower = 1
    static let maxPower = 3
    static let fallbackPower = 5
    static let chartMaxRPM = 7

    static let holdMinPower: UInt8 = 0x01
    static let startBoost: UInt8 = 0x02
  }

  enum Controller {
    static let mode = 0x00
    static let presetPower = 0x01
    static let source = 0x03
    static let targetTemperature = 0x05
    static let p = 0x07
    static let i = 0x09
    static let d = 0x0B
    static let resetTime = 0x0D
    static let hysteresis = 0x0F
    static let startupTemperature = 0x13
    static let curveTemperatures = 0x15
    static let curveOutputs = 0x35
  }
}

/// The byte changes of one `apply`, collected and range-checked before any
/// of them is made.
struct FieldWrites {
  var words: [(offset: Int, value: UInt16)] = []
  var bytes: [(offset: Int, value: UInt8)] = []

  mutating func unsigned(_ value: Int, at offset: Int, _ field: String) throws(ApplyError) {
    guard let raw = UInt16(exactly: value) else {
      throw .valueDoesNotFit(field: field, value: value)
    }
    words.append((offset, raw))
  }

  mutating func signed(_ value: Int, at offset: Int, _ field: String) throws(ApplyError) {
    guard let raw = Int16(exactly: value) else {
      throw .valueDoesNotFit(field: field, value: value)
    }
    words.append((offset, UInt16(bitPattern: raw)))
  }

  mutating func byte(_ value: Int, at offset: Int, _ field: String) throws(ApplyError) {
    guard let raw = UInt8(exactly: value) else {
      throw .valueDoesNotFit(field: field, value: value)
    }
    bytes.append((offset, raw))
  }
}

extension ConfigBlob {
  public func decode() -> QuadroConfig {
    QuadroConfig(
      sensorOffsets: (0..<Layout.channels).map { Int(bytes.sbe16(Layout.sensorOffset($0))) },
      fans: (0..<Layout.channels).map {
        FanChannel(setup: decodeSetup($0), controller: decodeController($0))
      },
      lighting: decodeLighting()
    )
  }

  /// Writes the mapped fields of `config` onto this blob and reseals it.
  /// Every other byte, including flag bits 2–7 of each fan, is kept. So are
  /// the lighting bytes when `config.lighting` is `nil`.
  ///
  /// Counts are checked first, then the range of every value; on a throw
  /// the blob is unchanged.
  public mutating func apply(_ config: QuadroConfig) throws(ApplyError) {
    try Self.checkCounts(config)

    var writes = FieldWrites()
    for (sensor, offset) in config.sensorOffsets.enumerated() {
      try writes.signed(offset, at: Layout.sensorOffset(sensor), "sensorOffsets[\(sensor)]")
    }
    for (fan, channel) in config.fans.enumerated() {
      try collect(channel.setup, fan: fan, into: &writes)
      try Self.collect(channel.controller, fan: fan, into: &writes)
    }
    if let lighting = config.lighting {
      try collect(lighting, into: &writes)
    }

    patch { patched in
      for word in writes.words { patched.setBE16(word.value, at: word.offset) }
      for byte in writes.bytes { patched[byte.offset] = byte.value }
    }
  }

  // MARK: - Decode

  private func decodeSetup(_ fan: Int) -> FanSetup {
    let base = Layout.setup(fan)
    let flags = bytes[base + Layout.Setup.flags]
    return FanSetup(
      holdMinPower: flags & Layout.Setup.holdMinPower != 0,
      startBoost: flags & Layout.Setup.startBoost != 0,
      minPower: Int(bytes.be16(base + Layout.Setup.minPower)),
      maxPower: Int(bytes.be16(base + Layout.Setup.maxPower)),
      fallbackPower: Int(bytes.be16(base + Layout.Setup.fallbackPower)),
      chartMaxRPM: Int(bytes.be16(base + Layout.Setup.chartMaxRPM))
    )
  }

  private func decodeController(_ fan: Int) -> Controller {
    let base = Layout.controller(fan)
    func word(_ field: Int) -> Int { Int(bytes.be16(base + field)) }
    return Controller(
      mode: FanMode(raw: bytes[base + Layout.Controller.mode]),
      presetPower: word(Layout.Controller.presetPower),
      source: ControllerSource(raw: bytes.be16(base + Layout.Controller.source)),
      targetTemperature: word(Layout.Controller.targetTemperature),
      p: word(Layout.Controller.p),
      i: word(Layout.Controller.i),
      d: word(Layout.Controller.d),
      resetTime: word(Layout.Controller.resetTime),
      hysteresis: word(Layout.Controller.hysteresis),
      startupTemperature: Int(bytes.sbe16(base + Layout.Controller.startupTemperature)),
      curve: Curve(
        temperatures: (0..<Layout.curvePoints).map {
          Int(bytes.sbe16(base + Layout.Controller.curveTemperatures + 2 * $0))
        },
        outputs: (0..<Layout.curvePoints).map {
          word(Layout.Controller.curveOutputs + 2 * $0)
        }
      )
    )
  }

  // MARK: - Apply

  private static func checkCounts(_ config: QuadroConfig) throws(ApplyError) {
    func check(_ actual: Int, _ expected: Int, _ field: String) throws(ApplyError) {
      guard actual == expected else {
        throw .wrongCount(field: field, expected: expected, actual: actual)
      }
    }
    try check(config.fans.count, Layout.channels, "fans")
    try check(config.sensorOffsets.count, Layout.channels, "sensorOffsets")
    for (fan, channel) in config.fans.enumerated() {
      let curve = channel.controller.curve
      try check(
        curve.temperatures.count, Layout.curvePoints, "fans[\(fan)].controller.curve.temperatures")
      try check(curve.outputs.count, Layout.curvePoints, "fans[\(fan)].controller.curve.outputs")
    }
    if let lighting = config.lighting {
      try checkCounts(lighting)
    }
  }

  /// Not static: the flags byte is merged with the bits this blob already has.
  private func collect(
    _ setup: FanSetup, fan: Int, into writes: inout FieldWrites
  ) throws(ApplyError) {
    let base = Layout.setup(fan)
    let name = "fans[\(fan)].setup"
    let mapped = Layout.Setup.holdMinPower | Layout.Setup.startBoost
    var flags = bytes[base + Layout.Setup.flags] & ~mapped
    if setup.holdMinPower { flags |= Layout.Setup.holdMinPower }
    if setup.startBoost { flags |= Layout.Setup.startBoost }
    writes.bytes.append((base + Layout.Setup.flags, flags))
    try writes.unsigned(setup.minPower, at: base + Layout.Setup.minPower, "\(name).minPower")
    try writes.unsigned(setup.maxPower, at: base + Layout.Setup.maxPower, "\(name).maxPower")
    try writes.unsigned(
      setup.fallbackPower, at: base + Layout.Setup.fallbackPower, "\(name).fallbackPower")
    try writes.unsigned(
      setup.chartMaxRPM, at: base + Layout.Setup.chartMaxRPM, "\(name).chartMaxRPM")
  }

  private static func collect(
    _ controller: Controller, fan: Int, into writes: inout FieldWrites
  ) throws(ApplyError) {
    let base = Layout.controller(fan)
    let name = "fans[\(fan)].controller"
    typealias Field = Layout.Controller

    if case .follow(let leader) = controller.mode, !(0..<Layout.channels).contains(leader) {
      throw .valueDoesNotFit(field: "\(name).mode", value: leader)
    }
    writes.bytes.append((base + Field.mode, controller.mode.raw))
    if case .sensor(let sensor) = controller.source, !(0..<Layout.channels).contains(sensor) {
      throw .valueDoesNotFit(field: "\(name).source", value: sensor)
    }
    writes.words.append((base + Field.source, controller.source.raw))

    try writes.unsigned(controller.presetPower, at: base + Field.presetPower, "\(name).presetPower")
    try writes.unsigned(
      controller.targetTemperature, at: base + Field.targetTemperature, "\(name).targetTemperature")
    try writes.unsigned(controller.p, at: base + Field.p, "\(name).p")
    try writes.unsigned(controller.i, at: base + Field.i, "\(name).i")
    try writes.unsigned(controller.d, at: base + Field.d, "\(name).d")
    try writes.unsigned(controller.resetTime, at: base + Field.resetTime, "\(name).resetTime")
    try writes.unsigned(controller.hysteresis, at: base + Field.hysteresis, "\(name).hysteresis")
    try writes.signed(
      controller.startupTemperature, at: base + Field.startupTemperature,
      "\(name).startupTemperature")
    for (point, temperature) in controller.curve.temperatures.enumerated() {
      try writes.signed(
        temperature, at: base + Field.curveTemperatures + 2 * point,
        "\(name).curve.temperatures[\(point)]")
    }
    for (point, output) in controller.curve.outputs.enumerated() {
      try writes.unsigned(
        output, at: base + Field.curveOutputs + 2 * point, "\(name).curve.outputs[\(point)]")
    }
  }
}
