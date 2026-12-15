import QuadroKit

/// A finding about the draft, attached to the fields it is about.
public struct DraftIssue: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case rule(Finding.Code)
    /// A number outside what its field can hold; `value` is that number.
    /// For a mode or a source it is the fan to follow or the sensor to
    /// read, which the device does not have.
    case doesNotFit(value: Int)
  }

  public var kind: Kind
  public var severity: Finding.Severity
  /// The fan the issue is about, 0-based; `nil` for a sensor field.
  public var fan: Int?
  /// The lighting zone the issue is about, 0-based; `nil` for any other.
  public var zone: Int?
  /// Where to show the issue: the fields to edit to be rid of it. Empty: the
  /// issue is about the fan as a whole.
  ///
  /// A field can belong to another fan than `fan`. A follower takes its
  /// hold-minimum, its minimum and maximum power and its curve from its
  /// leader and cannot edit them itself, so an issue of a follower names
  /// the leader's field, and the follower's own mode, which ends the
  /// following. `fan` stays the follower: at the leader's field the issue
  /// says that the follower has it, not the leader.
  ///
  /// A follower can hold another value than its leader in such a field:
  /// other software wrote it so, or the device was left so. The leader's
  /// field is named all the same, also a switch that the leader has as it
  /// should be: an edit of it gives the follower its leader's settings
  /// again, and the follower's mode is the other way out.
  public var fields: [FieldID]

  public init(
    kind: Kind, severity: Finding.Severity, fan: Int?, zone: Int? = nil, fields: [FieldID]
  ) {
    self.kind = kind
    self.severity = severity
    self.fan = fan
    self.zone = zone
    self.fields = fields
  }
}

public enum DraftIssues {
  /// What `Rules.check` finds, in its order, then every value that does not
  /// fit its field, in the order of `FieldID.all`: the values
  /// `ConfigBlob.apply` would refuse to encode.
  ///
  /// `device` is what the device holds. A lighting record that `content`
  /// has as the device has it is not changed by a write and never blocks
  /// one, so a device that stores a zone the rules would refuse can still
  /// be written. With `nil`, for a content that is judged with no device
  /// to compare with, every lighting record counts as changed: the
  /// stricter of the two, so that nothing is passed here that a write
  /// would then refuse.
  public static func check(
    _ content: DraftContent, status: StatusReport?, device: DraftContent?
  ) -> [DraftIssue] {
    let context = RuleContext(status: status, device: device?.config)
    var issues = Rules.check(content.config, context: context).map { finding in
      DraftIssue(
        kind: .rule(finding.code), severity: finding.severity, fan: finding.fan,
        zone: finding.zone, fields: fields(of: finding, in: content.config))
    }
    for field in FieldID.all {
      guard let value = misfit(of: field, in: content) else { continue }
      issues.append(
        DraftIssue(
          kind: .doesNotFit(value: value), severity: .block, fan: fan(of: field), fields: [field]))
    }
    return issues
  }

  /// The fields a finding is about, each one that can be edited: a field a
  /// follower mirrors from its leader is given as the leader's, with the
  /// follower's mode after it. A field name or an index `Rules` does not
  /// use yields no field.
  static func fields(of finding: Finding, in config: QuadroConfig) -> [FieldID] {
    let fields = ownFields(of: finding, in: config)
    guard let fan = finding.fan, let leader = leader(of: fan, in: config) else { return fields }
    var editable = fields.map { field in
      if case .fan(fan, let fanField) = field, FanField.mirrored.contains(fanField) {
        FieldID.fan(leader, fanField)
      } else {
        field
      }
    }
    let namesTheLeader = editable.contains { field in
      if case .fan(leader, _) = field { true } else { false }
    }
    if namesTheLeader && !editable.contains(.fan(fan, .mode)) { editable.append(.fan(fan, .mode)) }
    return editable
  }

  // MARK: - Private

  /// The fields a finding is about, a follower's mirrored ones as its own.
  private static func ownFields(of finding: Finding, in config: QuadroConfig) -> [FieldID] {
    func onFan(_ fanFields: FanField...) -> [FieldID] {
      guard let fan = finding.fan else { return [] }
      return fanFields.map { .fan(fan, $0) }
    }
    switch finding.code {
    case .percentOutOfRange(let name), .outsideUsualRange(let name), .unknownValue(let name):
      if let sensor = index(in: name, after: "sensorOffsets"), FieldID.channels.contains(sensor) {
        return [.sensorOffset(sensor)]
      }
      guard let fanField = fanField(named: name) else { return [] }
      return onFan(fanField)
    case .minAboveMax:
      return onFan(.minPower, .maxPower)
    case .curveTemperaturesDecrease(let index):
      guard FanField.curvePoints.contains(index) else { return [] }
      return onFan(.curveTemperature(point: index))
    case .followsItself, .followsAFollower:
      return onFan(.mode)
    case .sourceRequired, .sourceNotConnected:
      return onFan(.source)
    case .willNotRun:
      return onFan(.maxPower)
    case .canStop(.presetZero):
      return onFan(.presetPower)
    case .canStop(.belowTarget):
      return onFan(minimumToHold(byFan: finding.fan, in: config))
    case .canStop(.curveReachesZero):
      // Either is rid of it: an output above 0 %, or a minimum that the
      // fan holds across the zeros. For a follower that is the only way it
      // can stop on a curve its leader does not stop on: what the two hold
      // differs.
      let outputs = zeroCurveOutputs(drivingFan: finding.fan, in: config)
      guard let fan = finding.fan, config.fans.indices.contains(fan) else { return outputs }
      return outputs + onFan(minimumToHold(byFan: fan, in: config))
    case .canStop(.fallbackZero):
      return onFan(.fallbackPower)
    case .canStop(.leaderCanStop):
      return onFan(.mode)
    case .outsidePlausibleRange(let name):
      switch name {
      case "startupTemperature": return onFan(.startupTemperature)
      case "targetTemperature": return onFan(.targetTemperature)
      case "curve.temperatures": return implausibleCurveTemperatures(ofFan: finding.fan, in: config)
      default: return []
      }
    case .ledRangeOutsideLimit, .ledRangeOutsideLimitHeld, .zoneCovered:
      return onZone(.firstLED, .ledCount)
    case .lightLimitsNotRising:
      return limitsInUse(ofZone: finding.zone, in: config)
    case .lightNotEditable(.effect):
      return onZone(.effect)
    case .lightNotEditable(.source), .lightSourceMissing, .lightSourceNotConnected:
      return onZone(.source)
    }

    func onZone(_ lightFields: LightField...) -> [FieldID] {
      guard let zone = finding.zone else { return [] }
      return lightFields.map { .light(zone, $0) }
    }
  }

  /// The limits a zone's effect has in use, as fields: one between each two
  /// of its steps, parts or colours.
  private static func limitsInUse(ofZone zone: Int?, in config: QuadroConfig) -> [FieldID] {
    guard let zone, let records = config.lighting?.records, records.indices.contains(zone),
      let view = EffectView(records[zone]), let counted = view.spec.counted,
      let length = view.listLength
    else { return [] }
    let limits = view.spec.parameters.filter {
      if case .limit = $0.parameter { true } else { false }
    }
    return limits.prefix(max(0, min(length, counted.range.upperBound) - 1)).map {
      .light(zone, .parameter(slot: $0.slot))
    }
  }

  /// The fan `fan` follows, as `Rules` reads its mode: another fan of
  /// `config`. `nil` for a fan that does not follow one.
  private static func leader(of fan: Int, in config: QuadroConfig) -> Int? {
    guard config.fans.indices.contains(fan),
      case .follow(let leader) = config.fans[fan].controller.mode.normalized,
      leader != fan, config.fans.indices.contains(leader)
    else { return nil }
    return leader
  }

  /// The field that keeps `fan` from holding a minimum above 0 %: the
  /// switch while it is off, the minimum once it is on and holds 0 %.
  private static func minimumToHold(byFan fan: Int?, in config: QuadroConfig) -> FanField {
    guard let fan, config.fans.indices.contains(fan) else { return .holdMinPower }
    return config.fans[fan].setup.holdMinPower ? .minPower : .holdMinPower
  }

  /// The outputs of 0 % of the curve `fan` runs on. A follower runs on its
  /// leader's curve, so the fields are the leader's.
  private static func zeroCurveOutputs(drivingFan fan: Int?, in config: QuadroConfig) -> [FieldID] {
    guard let fan, config.fans.indices.contains(fan) else { return [] }
    let owner = leader(of: fan, in: config) ?? fan
    return config.fans[owner].controller.curve.outputs.enumerated().compactMap { point, output in
      output == 0 && FanField.curvePoints.contains(point)
        ? .fan(owner, .curveOutput(point: point)) : nil
    }
  }

  /// The points of `fan`'s curve whose temperature is not a plausible one.
  private static func implausibleCurveTemperatures(
    ofFan fan: Int?, in config: QuadroConfig
  ) -> [FieldID] {
    guard let fan, config.fans.indices.contains(fan) else { return [] }
    return config.fans[fan].controller.curve.temperatures.enumerated().compactMap {
      point, temperature in
      !Rules.plausibleTemperatures.contains(temperature) && FanField.curvePoints.contains(point)
        ? .fan(fan, .curveTemperature(point: point)) : nil
    }
  }

  /// The number that keeps `field` from being encoded: one outside the
  /// field's raw range, a fan to follow or a sensor to read that no device
  /// has. The last two count whatever the fan's mode: the source of a fan
  /// that reads none is written all the same.
  private static func misfit(of field: FieldID, in content: DraftContent) -> Int? {
    switch content.value(of: field) {
    case .number(let value):
      guard let range = field.format?.rawRange, !range.contains(value) else { return nil }
      return value
    case .mode(.follow(let leader)):
      return FieldID.channels.contains(leader) ? nil : leader
    case .source(.sensor(let sensor)):
      return FieldID.channels.contains(sensor) ? nil : sensor
    case .lightSource(.sensor(let sensor)):
      return FieldID.channels.contains(sensor) ? nil : sensor
    case .mode, .source, .flag, .text, .effect, .lightSource, nil:
      return nil
    }
  }

  private static func fan(of field: FieldID) -> Int? {
    if case .fan(let fan, _) = field { fan } else { nil }
  }

  /// The fan field `Rules` means by `name`; `nil` for a name it does not use.
  private static func fanField(named name: String) -> FanField? {
    switch name {
    case "minPower": return .minPower
    case "maxPower": return .maxPower
    case "fallbackPower": return .fallbackPower
    case "presetPower": return .presetPower
    case "targetTemperature": return .targetTemperature
    case "p": return .p
    case "i": return .i
    case "d": return .d
    case "resetTime": return .resetTime
    case "hysteresis": return .hysteresis
    case "mode": return .mode
    case "source": return .source
    default:
      guard let point = index(in: name, after: "curve.outputs"),
        FanField.curvePoints.contains(point)
      else { return nil }
      return .curveOutput(point: point)
    }
  }

  /// The `3` of `"<prefix>[3]"`; `nil` for any other text.
  private static func index(in name: String, after prefix: String) -> Int? {
    guard name.hasPrefix(prefix + "["), name.hasSuffix("]") else { return nil }
    return Int(name.dropFirst(prefix.count + 1).dropLast())
  }
}
