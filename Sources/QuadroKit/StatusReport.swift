/// One fan channel as the device reports it. Values are raw device integers.
public struct FanReading: Equatable, Sendable {
  public var power: Int  // ×0.01 %
  public var voltage: Int  // ×0.01 V
  public var current: Int  // mA
  public var watts: Int  // ×0.01 W
  public var rpm: Int
  public var flags: UInt8  // meaning unproven; exposed raw

  public init(power: Int, voltage: Int, current: Int, watts: Int, rpm: Int, flags: UInt8) {
    self.power = power
    self.voltage = voltage
    self.current = current
    self.watts = watts
    self.rpm = rpm
    self.flags = flags
  }
}

/// One controller slot as the device reports it. Values are raw device integers.
public struct ControllerReading: Equatable, Sendable {
  public var inputOffset: Int  // ×0.01 °C
  public var outputOffset: Int  // ×0.01 %
  public var scale: Int  // ×0.001
  public var output: Int  // ×0.01 %

  public init(inputOffset: Int, outputOffset: Int, scale: Int, output: Int) {
    self.inputOffset = inputOffset
    self.outputOffset = outputOffset
    self.scale = scale
    self.output = output
  }
}

/// The strip's part of a status report, as raw numbers. What these readings
/// mean is not known; they are kept so that they can be put on record.
public struct StripReading: Equatable, Sendable {
  public var level: Int  // 16 bits
  public var levelScale: Int  // 16 bits
  public var scale: Int  // 8 bits
  public var state: Int  // 16 bits

  public init(level: Int, levelScale: Int, scale: Int, state: Int) {
    self.level = level
    self.levelScale = levelScale
    self.scale = scale
    self.state = state
  }
}

/// A validated status report (0x01). The bytes always have the right length
/// and report ID; the report carries no checksum. Fields are read from the
/// bytes on demand, so the unmapped part of the report is kept as received.
public struct StatusReport: Equatable, Sendable {
  public static let size = 220
  public static let reportID: UInt8 = 0x01

  /// Absolute offsets of the mapped fields.
  internal enum Offset {
    static let serial = 0x03
    static let firmware = 0x0D
    static let powerCycles = 0x18
    static let temperatures = 0x34
    static let fans = 0x70
    static let controllers = 0xA4
    static let strip = 0xD4
  }

  private static let channels = 0..<4
  private static let fanStride = 13
  private static let controllerStride = 8
  /// The raw temperature of a sensor input with nothing connected.
  private static let notConnected: Int16 = 0x7FFF

  public let bytes: [UInt8]

  public init(validating bytes: [UInt8]) throws(ReportError) {
    guard bytes.count == Self.size else {
      throw .wrongLength(expected: Self.size, actual: bytes.count)
    }
    guard bytes[0] == Self.reportID else {
      throw .wrongReportID(expected: Self.reportID, actual: bytes[0])
    }
    self.bytes = bytes
  }

  /// Both halves zero-padded to five digits, as printed on the device: `01234-56789`.
  public var serial: String {
    let halves = [bytes.be16(Offset.serial), bytes.be16(Offset.serial + 2)].map { half in
      let digits = String(half)
      return String(repeating: "0", count: 5 - digits.count) + digits
    }
    return halves.joined(separator: "-")
  }

  /// Whether `text` is a serial as `serial` gives it and the device has it
  /// printed: exactly five digits, a hyphen and five digits.
  public static func isPrintedSerial(_ text: String) -> Bool {
    let characters = Array(text.utf8)
    let separator = 5
    return characters.count == 2 * separator + 1
      && characters.indices.allSatisfy { index in
        index == separator
          ? characters[index] == UInt8(ascii: "-")
          : (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(characters[index])
      }
  }

  public var firmware: Int {
    Int(bytes.be16(Offset.firmware))
  }

  public var powerCycles: Int {
    Int(bytes.be32(Offset.powerCycles))
  }

  /// Four sensor inputs, ×0.01 °C; `nil` where nothing is connected.
  public var temperatures: [Int?] {
    Self.channels.map { n in
      let raw = bytes.sbe16(Offset.temperatures + 2 * n)
      return raw == Self.notConnected ? nil : Int(raw)
    }
  }

  public var fans: [FanReading] {
    Self.channels.map { n in
      let o = Offset.fans + Self.fanStride * n
      return FanReading(
        power: Int(bytes.be16(o)),
        voltage: Int(bytes.be16(o + 2)),
        current: Int(bytes.be16(o + 4)),
        watts: Int(bytes.be16(o + 6)),
        rpm: Int(bytes.be16(o + 8)),
        flags: bytes[o + 12]
      )
    }
  }

  public var controllers: [ControllerReading] {
    Self.channels.map { n in
      let o = Offset.controllers + Self.controllerStride * n
      return ControllerReading(
        inputOffset: Int(bytes.sbe16(o)),
        outputOffset: Int(bytes.sbe16(o + 2)),
        scale: Int(bytes.be16(o + 4)),
        output: Int(bytes.be16(o + 6))
      )
    }
  }

  public var strip: StripReading {
    let o = Offset.strip
    return StripReading(
      level: Int(bytes.be16(o)),
      levelScale: Int(bytes.be16(o + 2)),
      scale: Int(bytes[o + 4]),
      state: Int(bytes.be16(o + 5))
    )
  }
}
