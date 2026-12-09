// The typed view of the mapped fields of a config report. Values are raw
// device integers (hundredths of %, hundredths of °C, tenths of a second);
// converting to display units is the caller's job. Fans, controllers and
// sensors are indexed 0...3.

public enum FanMode: Equatable, Sendable {
  case powerPreset, targetTemperature, curve
  /// Follows another fan's controller; the leader is 0-based.
  case follow(fan: Int)
  /// A mode byte with no named case. Produced only by `init(raw:)`, so a
  /// value read from a device is written back as it was.
  case unknown(UInt8)

  public init(raw: UInt8) {
    switch raw {
    case 0: self = .powerPreset
    case 1: self = .targetTemperature
    case 2: self = .curve
    case 3...6: self = .follow(fan: Int(raw) - 3)
    default: self = .unknown(raw)
    }
  }

  /// A leader outside 0...3 has no device value: it yields 0xFF, which
  /// reads back as `.unknown`, never as another fan. `ConfigBlob.apply`
  /// rejects it before anything is written.
  public var raw: UInt8 {
    switch self {
    case .powerPreset: 0
    case .targetTemperature: 1
    case .curve: 2
    case .follow(let fan): (0...3).contains(fan) ? UInt8(3 + fan) : 0xFF
    case .unknown(let raw): raw
    }
  }

  /// The named case of the raw value, so a hand-built `.unknown(2)` is
  /// `.curve`. `.unknown` is left only for values with no named case.
  public var normalized: FanMode { FanMode(raw: raw) }
}

public enum ControllerSource: Equatable, Sendable {
  /// A temperature sensor input, 0-based.
  case sensor(Int)
  case none
  /// A source word with no named case. Produced only by `init(raw:)`.
  case unknown(UInt16)

  public init(raw: UInt16) {
    switch raw {
    case 0...3: self = .sensor(Int(raw))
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
    case .none: 0xFFFF
    case .unknown(let raw): raw
    }
  }

  /// The named case of the raw value, so a hand-built `.unknown(0xFFFF)` is
  /// `.none`. `.unknown` is left only for values with no named case.
  public var normalized: ControllerSource { ControllerSource(raw: raw) }
}

public struct FanSetup: Equatable, Sendable {
  public var holdMinPower: Bool
  public var startBoost: Bool
  public var minPower: Int  // ×0.01 %
  public var maxPower: Int  // ×0.01 %
  public var fallbackPower: Int  // ×0.01 %
  public var chartMaxRPM: Int

  public init(
    holdMinPower: Bool,
    startBoost: Bool,
    minPower: Int,
    maxPower: Int,
    fallbackPower: Int,
    chartMaxRPM: Int
  ) {
    self.holdMinPower = holdMinPower
    self.startBoost = startBoost
    self.minPower = minPower
    self.maxPower = maxPower
    self.fallbackPower = fallbackPower
    self.chartMaxRPM = chartMaxRPM
  }
}

public struct Curve: Equatable, Sendable {
  public var temperatures: [Int]  // 16, signed ×0.01 °C
  public var outputs: [Int]  // 16, ×0.01 %

  public init(temperatures: [Int], outputs: [Int]) {
    self.temperatures = temperatures
    self.outputs = outputs
  }
}

public struct Controller: Equatable, Sendable {
  public var mode: FanMode
  public var presetPower: Int  // ×0.01 %
  public var source: ControllerSource
  public var targetTemperature: Int  // ×0.01 °C, unsigned
  public var p: Int
  public var i: Int
  public var d: Int
  public var resetTime: Int  // ×0.1 s
  public var hysteresis: Int  // ×0.01 K
  public var startupTemperature: Int  // signed ×0.01 °C
  public var curve: Curve

  public init(
    mode: FanMode,
    presetPower: Int,
    source: ControllerSource,
    targetTemperature: Int,
    p: Int,
    i: Int,
    d: Int,
    resetTime: Int,
    hysteresis: Int,
    startupTemperature: Int,
    curve: Curve
  ) {
    self.mode = mode
    self.presetPower = presetPower
    self.source = source
    self.targetTemperature = targetTemperature
    self.p = p
    self.i = i
    self.d = d
    self.resetTime = resetTime
    self.hysteresis = hysteresis
    self.startupTemperature = startupTemperature
    self.curve = curve
  }
}

public struct FanChannel: Equatable, Sendable {
  public var setup: FanSetup
  public var controller: Controller

  public init(setup: FanSetup, controller: Controller) {
    self.setup = setup
    self.controller = controller
  }
}

public struct QuadroConfig: Equatable, Sendable {
  public var sensorOffsets: [Int]  // 4, signed ×0.01 °C
  public var fans: [FanChannel]  // 4
  /// The strip and its eight records. `nil` leaves the lighting bytes of a
  /// report as they are when the config is applied to it.
  public var lighting: Lighting?

  public init(sensorOffsets: [Int], fans: [FanChannel], lighting: Lighting? = nil) {
    self.sensorOffsets = sensorOffsets
    self.fans = fans
    self.lighting = lighting
  }

  /// Gives each follower its leader's hold-minimum, start boost, minimum
  /// and maximum power and chart range. Fallback power stays the follower's
  /// own.
  ///
  /// Leaders are read as they were before the call, so the result does not
  /// depend on fan order; a fan that follows itself, or a leader that is not
  /// one of this config's fans, is left alone.
  public mutating func syncFollowers() {
    let leaders = fans
    for index in fans.indices {
      guard case .follow(let leader) = fans[index].controller.mode,
        leader != index, leaders.indices.contains(leader)
      else { continue }
      let setup = leaders[leader].setup
      fans[index].setup.holdMinPower = setup.holdMinPower
      fans[index].setup.startBoost = setup.startBoost
      fans[index].setup.minPower = setup.minPower
      fans[index].setup.maxPower = setup.maxPower
      fans[index].setup.chartMaxRPM = setup.chartMaxRPM
    }
  }
}
