/// Why a fan can stop. A fan gets one finding per reason, in this order.
public enum CanStopReason: Equatable, Sendable {
  /// A power preset of 0 %.
  case presetZero
  /// Target mode without a held minimum above 0 %: the fan is taken to
  /// stop while the sensor is below the target.
  case belowTarget
  /// A curve with an output of 0 % and no held minimum above 0 %.
  case curveReachesZero
  /// Curve or target mode, the fan's own or its leader's, with the fan's
  /// own fallback power at 0 %.
  case fallbackZero
  /// A follower that stops with its leader `fan`, 0-based: the leader has
  /// the same reason, a zero preset, target mode or a curve reaching zero,
  /// itself. A reason only the follower's own setup gives it, it gets
  /// itself, also when the leader can stop for another one.
  case leaderCanStop(fan: Int)
}

/// What is wrong with a zone's run of LEDs.
public enum LEDRangeFault: Equatable, Sendable {
  /// The zone has a count of 0.
  case noLEDs
  /// The zone starts or ends past the last LED the output drives.
  case pastLastLED
}

/// What of a zone's record has no name here.
public enum LightNameFault: Equatable, Sendable {
  /// Its effect: an unknown code, or one a computer has to feed.
  case effect
  /// Its source, while its effect has a name.
  case source
}

/// Something `Rules.check` has to say about a config: a block (must not be
/// written) or a warning (writable, but the person should know).
public struct Finding: Equatable, Sendable {
  public enum Severity: Equatable, Sendable { case block, warning }

  public enum Code: Equatable, Sendable {
    // Blocks
    /// A power or output outside 0...10000.
    case percentOutOfRange(field: String)
    case minAboveMax
    /// `index` is the first curve point colder than the one before it.
    case curveTemperaturesDecrease(index: Int)
    case followsItself
    case followsAFollower
    /// Target or curve mode with a source that is not one of the four sensors.
    case sourceRequired

    // Warnings
    /// Curve or target mode, the fan's own or its leader's, with a maximum
    /// power of 0 %.
    case willNotRun
    case canStop(CanStopReason)
    /// Raised only when a status report is supplied.
    case sourceNotConnected(sensor: Int)
    /// Outside the usual values, which are not device limits.
    case outsideUsualRange(field: String)
    /// A temperature outside `Rules.plausibleTemperatures`, or a startup
    /// temperature outside `Rules.plausibleStartupTemperatures`. `field` is
    /// `"targetTemperature"`, `"startupTemperature"` or `"curve.temperatures"`:
    /// a curve is named once, however many of its points are outside.
    case outsidePlausibleRange(field: String)
    /// A mode or source with no named meaning, left in place.
    case unknownValue(field: String)

    // Lighting. The zone is the finding's `zone`. Blocks are raised only
    // for a record the write changes.
    /// A zone in use that has no LEDs, or starts or ends past the last LED.
    case ledRangeOutsideLimit(LEDRangeFault)
    /// An effect with limits between its steps, parts or colours whose
    /// limits in use do not rise.
    case lightLimitsNotRising
    /// A record with an effect or a source that has no name here, which
    /// the device does not hold as it is.
    case lightNotEditable(LightNameFault)
    /// The fault of `ledRangeOutsideLimit` on a record the write does not
    /// change.
    case ledRangeOutsideLimitHeld(LEDRangeFault)
    /// A zone in use that shows on no LED: the zones `by`, 0-based, cover
    /// every one of its LEDs.
    case zoneCovered(by: [Int])
    /// An effect that shows a sensor's value, or a curve switched to
    /// follow the source, with no source chosen.
    case lightSourceMissing
    /// Raised only when a status report is supplied.
    case lightSourceNotConnected(sensor: Int)

    public var severity: Severity {
      switch self {
      case .percentOutOfRange, .minAboveMax, .curveTemperaturesDecrease, .followsItself,
        .followsAFollower, .sourceRequired, .ledRangeOutsideLimit, .lightLimitsNotRising,
        .lightNotEditable:
        .block
      case .willNotRun, .canStop, .sourceNotConnected, .outsideUsualRange,
        .outsidePlausibleRange, .unknownValue, .ledRangeOutsideLimitHeld, .zoneCovered,
        .lightSourceMissing, .lightSourceNotConnected:
        .warning
      }
    }
  }

  /// The fan the finding is about, 0-based; `nil` for a device-wide field.
  public var fan: Int?
  /// The lighting zone the finding is about, 0-based; `nil` for any other.
  public var zone: Int?
  public var code: Code

  /// Always the code's severity, so the two cannot disagree.
  public var severity: Severity { code.severity }

  public init(fan: Int?, code: Code) {
    self.fan = fan
    self.code = code
  }

  public init(zone: Int, code: Code) {
    self.zone = zone
    self.code = code
  }
}

/// What `Rules.check` judges a config against, beside the config itself.
public struct RuleContext: Sendable {
  /// The device's last status report. Sensor connection is judged only
  /// with one.
  public var status: StatusReport?
  /// The config the device holds. A lighting record that equals the
  /// device's is not changed by a write and never blocks one; with no
  /// device config every record counts as changed.
  public var device: QuadroConfig?

  public init(status: StatusReport? = nil, device: QuadroConfig? = nil) {
    self.status = status
    self.device = device
  }
}

/// What may be written to a device and what deserves a warning. Rules look
/// only at the typed model; whether a value fits its field, and whether the
/// arrays have the right counts, is `ConfigBlob.apply`'s job.
public enum Rules {
  /// The usual span of each field's values, in raw device units.
  /// `sensorOffset` covers each of the four sensor offsets.
  public static let usualRanges: [String: ClosedRange<Int>] = [
    "targetTemperature": 3500...4100,
    "p": 0...4000,
    "i": 0...3500,
    "d": 0...1000,
    "resetTime": 5...330,
    "hysteresis": 9...30,
    "sensorOffset": 0...200,
  ]

  /// 0 to 100 °C, in raw device units: what a temperature a fan is
  /// controlled by can sensibly be. Not a device limit.
  public static let plausibleTemperatures: ClosedRange<Int> = 0...10000
  /// The same for a startup temperature, which is one the sensor has only
  /// to exceed: down to -10 °C.
  public static let plausibleStartupTemperatures: ClosedRange<Int> = -1000...10000

  private static let percent = 0...10000
  private static let channels = 0...3

  /// Findings ordered by fan, device-wide ones last; within a fan: blocks,
  /// `willNotRun`, one `canStop` per reason in the order `CanStopReason`
  /// declares them, then the other warnings. Sensor connection is judged
  /// only when `status` is given.
  public static func check(_ config: QuadroConfig, status: StatusReport? = nil) -> [Finding] {
    check(config, context: RuleContext(status: status))
  }

  /// The findings of `check(_:status:)`, then those of the lighting, by
  /// zone: within a zone its blocks, then its warnings. A config without
  /// lighting has none of those.
  public static func check(_ config: QuadroConfig, context: RuleContext) -> [Finding] {
    let lighting = config.lighting.map {
      lightingFindings($0, device: context.device?.lighting, status: context.status)
    }
    let config = namingUnknownValues(in: config)
    let temperatures = context.status?.temperatures
    var findings: [Finding] = []
    for fan in config.fans.indices {
      let codes = codes(fan: fan, in: config, temperatures: temperatures)
      let ordered = (0...3).flatMap { rank in codes.filter { self.rank(of: $0) == rank } }
      findings += ordered.map { Finding(fan: fan, code: $0) }
    }
    for (sensor, offset) in config.sensorOffsets.enumerated()
    where isOutsideUsualRange(offset, "sensorOffset") {
      findings.append(
        Finding(fan: nil, code: .outsideUsualRange(field: "sensorOffsets[\(sensor)]")))
    }
    return findings + (lighting ?? [])
  }

  // MARK: - Private

  /// `config` with every `.unknown` mode and source that has a named case
  /// replaced by that case, so `.unknown(2)` is judged as `.curve`. A leader
  /// or sensor outside 0...3 is not an `.unknown` and stays as given.
  private static func namingUnknownValues(in config: QuadroConfig) -> QuadroConfig {
    var config = config
    for fan in config.fans.indices {
      let controller = config.fans[fan].controller
      if case .unknown = controller.mode {
        config.fans[fan].controller.mode = controller.mode.normalized
      }
      if case .unknown = controller.source {
        config.fans[fan].controller.source = controller.source.normalized
      }
    }
    return config
  }

  /// Where a code goes among the findings of its fan.
  private static func rank(of code: Finding.Code) -> Int {
    switch code {
    case .willNotRun: 1
    case .canStop: 2
    default: code.severity == .block ? 0 : 3
    }
  }

  private static func codes(
    fan: Int, in config: QuadroConfig, temperatures: [Int?]?
  ) -> [Finding.Code] {
    let setup = config.fans[fan].setup
    let controller = config.fans[fan].controller
    var codes: [Finding.Code] = []

    func checkPercent(_ value: Int, _ field: String) {
      if !percent.contains(value) { codes.append(.percentOutOfRange(field: field)) }
    }
    checkPercent(setup.minPower, "minPower")
    checkPercent(setup.maxPower, "maxPower")
    checkPercent(setup.fallbackPower, "fallbackPower")
    if setup.minPower > setup.maxPower { codes.append(.minAboveMax) }
    // Before the follower's return below: a follower's own preset power and
    // curve are not used, but they are in the report and written with it.
    checkPercent(controller.presetPower, "presetPower")
    for (point, output) in controller.curve.outputs.enumerated() {
      checkPercent(output, "curve.outputs[\(point)]")
    }

    // A follower runs on its leader's controller: its own is not judged
    // beyond that.
    // Its setup is its own, so whether it can stop is judged with both.
    // A reason the leader has as well is put down to the leader; one the
    // leader's own setup keeps it from is the follower's, whatever else the
    // leader is warned of. Its fallback and its maximum are always its own.
    if case .follow(let leader) = controller.mode {
      if !channels.contains(leader) {
        // No device value; `ConfigBlob.apply` rejects it.
        codes.append(.unknownValue(field: "mode"))
      } else if leader == fan {
        codes.append(.followsItself)
      } else if config.fans.indices.contains(leader) {
        let leading = config.fans[leader].controller
        if case .follow = leading.mode {
          codes.append(.followsAFollower)
        } else {
          let leaderReasons = canStopReasons(config.fans[leader].setup, leading)
          if willNotRun(setup, leading) { codes.append(.willNotRun) }
          var stopsWithLeader = false
          for reason in canStopReasons(setup, leading) {
            if reason != .fallbackZero && leaderReasons.contains(reason) {
              stopsWithLeader = true
            } else {
              codes.append(.canStop(reason))
            }
          }
          if stopsWithLeader { codes.append(.canStop(.leaderCanStop(fan: leader))) }
        }
      }
      return codes
    }

    if controller.mode == .curve {
      let temperatures = controller.curve.temperatures
      if let index = temperatures.indices.dropFirst().first(where: {
        temperatures[$0] < temperatures[$0 - 1]
      }) {
        codes.append(.curveTemperaturesDecrease(index: index))
      }
    }

    if case .unknown = controller.mode { codes.append(.unknownValue(field: "mode")) }

    let usesSource = controller.mode == .targetTemperature || controller.mode == .curve
    if usesSource {
      if case .sensor(let sensor) = controller.source, channels.contains(sensor) {
        if let temperatures, temperatures[sensor] == nil {
          codes.append(.sourceNotConnected(sensor: sensor))
        }
      } else {
        codes.append(.sourceRequired)
        if case .unknown = controller.source { codes.append(.unknownValue(field: "source")) }
      }
    }

    if willNotRun(setup, controller) { codes.append(.willNotRun) }
    codes += canStopReasons(setup, controller).map { .canStop($0) }

    if controller.mode == .curve {
      if !plausibleStartupTemperatures.contains(controller.startupTemperature) {
        codes.append(.outsidePlausibleRange(field: "startupTemperature"))
      }
      if !controller.curve.temperatures.allSatisfy(plausibleTemperatures.contains) {
        codes.append(.outsidePlausibleRange(field: "curve.temperatures"))
      }
    }

    if controller.mode == .targetTemperature {
      if !plausibleTemperatures.contains(controller.targetTemperature) {
        codes.append(.outsidePlausibleRange(field: "targetTemperature"))
      }
      let fields = [
        ("targetTemperature", controller.targetTemperature), ("p", controller.p),
        ("i", controller.i), ("d", controller.d), ("resetTime", controller.resetTime),
        ("hysteresis", controller.hysteresis),
      ]
      for (field, value) in fields where isOutsideUsualRange(value, field) {
        codes.append(.outsideUsualRange(field: field))
      }
    }
    return codes
  }

  /// Whether `controller` scales its output into the fan's power range.
  private static func scalesToRange(_ controller: Controller) -> Bool {
    controller.mode == .targetTemperature || controller.mode == .curve
  }

  /// Whether a fan with this setup has no power to run on under
  /// `controller`. For a follower the controller is its leader's.
  private static func willNotRun(_ setup: FanSetup, _ controller: Controller) -> Bool {
    scalesToRange(controller) && setup.maxPower == 0
  }

  /// Why `controller` can drive a fan with this setup at 0 %, in the order
  /// `CanStopReason` declares them; never `.leaderCanStop`. For a follower
  /// the controller is its leader's.
  ///
  /// The rule is exactly 0 %. An output, a preset, a minimum or a fallback
  /// just above it, 0.01 %, draws no warning: at what power a fan stops
  /// turning is a matter of the fan, and it is not known for any. A
  /// threshold here would be a guess.
  private static func canStopReasons(
    _ setup: FanSetup, _ controller: Controller
  ) -> [CanStopReason] {
    // A held minimum of 0 % holds nothing.
    let holdsAboveZero = setup.holdMinPower && setup.minPower > 0
    var reasons: [CanStopReason] = []
    switch controller.mode {
    case .powerPreset:
      if controller.presetPower == 0 { reasons.append(.presetZero) }
    case .targetTemperature:
      // Without hold-minimum the fan is taken to stop below the target.
      if !holdsAboveZero { reasons.append(.belowTarget) }
    case .curve:
      if !holdsAboveZero && controller.curve.outputs.contains(0) {
        reasons.append(.curveReachesZero)
      }
    case .follow, .unknown:
      break
    }
    if scalesToRange(controller) && setup.fallbackPower == 0 { reasons.append(.fallbackZero) }
    return reasons
  }

  private static func isOutsideUsualRange(_ value: Int, _ key: String) -> Bool {
    guard let range = usualRanges[key] else { return false }
    return !range.contains(value)
  }
}
