import Foundation
import QuadroAppCore
import QuadroKit

/// The head, caption and anchor of each issue of a draft.
///
/// The head is the sentence of the status row and of the issue lists. The
/// caption stands under a field, begins with "Blocked: " or "Warning: " and is
/// a whole sentence. The wording: "will not run" has one form, a stop that was
/// only observed is "can stop", and a range is always given, in the field's own
/// decimals.
///
/// Every switch over `DraftIssue.Kind`, `Finding.Code` and `CanStopReason`
/// is without a `default`, so a new case does not compile until it has copy.
public enum IssueCopy {
  /// The sentence of the status row: about "this fan", or with `namesFan`
  /// about "Fan 2", for a list that is not on the fan's own page.
  public static func head(
    _ issue: DraftIssue, in content: DraftContent, locale: Locale, namesFan: Bool = false
  ) -> String {
    head(
      issue, Subject(issue, in: content), Wording(locale: locale, content: content),
      named: namesFan)
  }

  /// The caption under `field`, or under any field of the issue's own page
  /// when `field` is `nil`.
  ///
  /// A follower's issue is also shown at the fields of its leader that it
  /// takes its values from (`DraftIssue.fields`). There the caption names
  /// the follower, since "the fan" would be the leader.
  public static func caption(
    _ issue: DraftIssue, in content: DraftContent, locale: Locale, at field: FieldID? = nil
  ) -> String {
    caption(issue, in: content, wording: Wording(locale: locale, content: content), at: field)
  }

  /// Where "Show" goes: a control on the issue's own page. `nil` only for
  /// an issue with neither a fan nor a field.
  ///
  /// A source sensor that is not connected is shown on the Sensors page, at
  /// that sensor's row: that is where its reading says there is no probe.
  public static func anchor(_ issue: DraftIssue, in content: DraftContent) -> FieldID? {
    if case .rule(.sourceNotConnected(let sensor)) = issue.kind { return .sensorName(sensor) }
    let page = page(of: issue)
    let onPage = issue.fields.filter { FieldLabels.page(of: $0) == page }
    // The curve's points of 0 % come first among the fields; "Show" goes to
    // the setting that prevents the stop, the switch or, once it is on, the
    // minimum.
    if case .rule(.canStop(.curveReachesZero)) = issue.kind,
      let setting = onPage.first(where: { field in
        switch field {
        case .fan(_, .holdMinPower), .fan(_, .minPower): true
        case .fan, .sensorOffset, .sensorName, .strip, .light: false
        }
      })
    {
      return setting
    }
    if let first = onPage.first { return first }
    return issue.fan.map { .fan($0, .mode) } ?? issue.fields.first
  }

  /// The anchor as the control to move the keyboard focus to.
  public static func target(_ issue: DraftIssue, in content: DraftContent) -> FocusTarget? {
    focusTarget(anchor(issue, in: content))
  }

  /// The page an issue is listed on: its fan's; Lighting for one about a
  /// zone or the strip; Sensors for a sensor field.
  public static func page(of issue: DraftIssue) -> Page {
    if let fan = issue.fan { return .fan(fan) }
    let isLighting =
      issue.zone != nil
      || issue.fields.contains { FieldLabels.page(of: $0) == .lighting }
    return isLighting ? .lighting : .sensors
  }

  /// The order of the status row and the issue lists: blocks; will not run;
  /// stops in normal operation, with the reason inherited from a leader;
  /// stops only on sensor failure; plausibility and the rest. Issues of one
  /// rank keep their order.
  public static func ranked(_ issues: [DraftIssue]) -> [DraftIssue] {
    (0...4).flatMap { rank in issues.filter { self.rank(of: $0) == rank } }
  }

  /// The blocks of `issues` as the person counts them, in their order. A
  /// follower takes settings from its leader, so one mistake on the leader
  /// is raised for the follower too: a follower's block on its leader's
  /// fields, of a kind the leader also has among `issues`, is the same
  /// problem and is not counted again. A block the follower has on its own
  /// is counted.
  public static func countedBlocks(
    _ issues: [DraftIssue], in content: DraftContent
  ) -> [DraftIssue] {
    let blocks = issues.filter { $0.severity == .block }
    return blocks.filter { issue in
      guard let fan = issue.fan,
        case .mode(.follow(let leader)) = content.value(of: .fan(fan, .mode)), leader != fan,
        issue.fields.contains(where: { field in
          if case .fan(leader, _) = field { true } else { false }
        })
      else { return true }
      return !blocks.contains { $0.fan == leader && $0.kind == issue.kind }
    }
  }

  /// Whether an issue is shown on `page`: its fan's page, and every page
  /// one of its fields is on. A follower's issue is so on its leader's page
  /// too, where a caption about it stands.
  public static func belongs(_ issue: DraftIssue, to page: Page) -> Bool {
    guard page != .device else { return false }
    return self.page(of: issue) == page
      || issue.fields.contains { FieldLabels.page(of: $0) == page }
  }

  /// Where "Show" goes on `page`: the anchor on the issue's own page, the
  /// first of its fields that is on any other. `nil` for a page the issue
  /// does not belong to. The anchor can be on another page than `page`
  /// (`anchor(_:in:)`): "Show" goes to that page then.
  public static func anchor(
    _ issue: DraftIssue, in content: DraftContent, on page: Page
  ) -> FieldID? {
    guard belongs(issue, to: page) else { return nil }
    if self.page(of: issue) == page { return anchor(issue, in: content) }
    return issue.fields.first { FieldLabels.page(of: $0) == page }
  }

  public static func target(
    _ issue: DraftIssue, in content: DraftContent, on page: Page
  ) -> FocusTarget? {
    focusTarget(anchor(issue, in: content, on: page))
  }

  // MARK: - Internal

  /// The setup a follower takes from its leader, as `Draft` copies it.
  /// Fallback power is not among it.
  static let mirroredFromLeader: [FanField] = [
    .holdMinPower, .startBoost, .minPower, .maxPower, .chartMaxRPM,
  ]

  /// The head in `wording`: shown, or spoken in an announcement.
  static func head(
    _ issue: DraftIssue, in content: DraftContent, wording: Wording, namesFan: Bool
  ) -> String {
    head(issue, Subject(issue, in: content), wording, named: namesFan)
  }

  /// The caption in `wording`: shown, or spoken as an accessibility hint.
  static func caption(
    _ issue: DraftIssue, in content: DraftContent, wording: Wording, at field: FieldID?
  ) -> String {
    let subject = Subject(issue, in: content)
    let prefix = issue.severity == .block ? "Blocked: " : "Warning: "
    if let fan = issue.fan, case .fan(let fieldFan, let fanField) = field, fieldFan != fan {
      var sentence = captionAtLeader(issue, subject, wording)
      // Editing a mirrored setting here is what gives the follower its
      // leader's settings again.
      if mirroredFromLeader.contains(fanField), subject.differsFromLeader(fanField),
        let follower = subject.fanName
      {
        sentence +=
          " Changing this setting copies \(FieldLabels.fan(fieldFan))’s settings"
          + " to \(follower) again."
      }
      return prefix + sentence
    }
    var sentence = captionOnOwnPage(issue, subject, wording, at: field)
    if let note = subject.setOnLeader(issue.fields) { sentence += " " + note }
    return prefix + sentence
  }

  // MARK: - Private

  private static func focusTarget(_ field: FieldID?) -> FocusTarget? {
    switch field {
    case .fan(_, .mode): .mode
    case .fan(_, .curveTemperature(let point)): .tableCell(point: point, isOutput: false)
    case .fan(_, .curveOutput(let point)): .tableCell(point: point, isOutput: true)
    case .some(let field): .field(field)
    case nil: nil
    }
  }

  private static func rank(of issue: DraftIssue) -> Int {
    guard issue.severity == .warning else { return 0 }
    switch issue.kind {
    case .rule(.willNotRun): return 1
    case .rule(.canStop(.fallbackZero)): return 3
    case .rule(.canStop): return 2
    case .rule, .doesNotFit: return 4
    }
  }

  private static func head(
    _ issue: DraftIssue, _ subject: Subject, _ w: Wording, named: Bool
  ) -> String {
    let fan = named ? subject.fanName : nil
    let who = fan ?? "This fan"
    /// "Minimum power", or "Fan 2’s minimum power".
    func its(_ field: FieldID?, or fallback: String) -> String {
      guard let field else {
        return capitalized(fallback) + (fan.map { " of \($0)" } ?? "")
      }
      return fan.map { "\($0)’s \(FieldLabels.inSentence(field))" } ?? FieldLabels.label(field)
    }

    switch issue.kind {
    case .doesNotFit(let value):
      switch misfit(issue) {
      case .leader:
        let missing = FieldLabels.fan(value)
        return fan.map { "\($0) is set to follow \(missing), which the device does not have." }
          ?? "The device has no \(missing) to follow."
      case .sensor:
        let missing = FieldLabels.sensor(value)
        return fan.map { "\($0) is set to read \(missing), which the device does not have." }
          ?? "The device has no \(missing) to read."
      case .number(let field):
        return "\(its(field, or: "a setting")) cannot be \(w.value(value, of: field))."
      case .unknown:
        return "\(its(nil, or: "a setting")) cannot be \(value)."
      }

    case .rule(let code):
      switch code {
      case .percentOutOfRange:
        return "\(its(issue.fields.first, or: "a power")) is outside \(w.percentRange)."
      case .minAboveMax:
        return fan.map { "\($0)’s minimum power is above its maximum power." }
          ?? "Minimum power is above maximum power."
      case .curveTemperaturesDecrease:
        return fan.map { "\($0)’s curve temperatures decrease." } ?? "Curve temperatures decrease."
      case .followsItself:
        return fan.map { "\($0) cannot follow itself." } ?? "A fan cannot follow itself."
      case .followsAFollower:
        guard let (leader, itsLeader) = subject.leaderChain else {
          return "\(who) follows a fan that itself follows another."
        }
        return fan.map { "\($0) follows \(leader), which itself follows \(itsLeader)." }
          ?? "\(leader) is itself following \(itsLeader)."
      case .sourceRequired:
        return fan.map { "\($0) has no source sensor chosen." } ?? "No source sensor is chosen."
      case .willNotRun:
        return "\(who) will not run: maximum power is \(w.zeroPercent)."
      case .canStop(let reason):
        switch reason {
        case .presetZero:
          return "\(who) can stop at its \(w.zeroPercent) preset."
        case .belowTarget:
          return subject.holdsMinimum
            ? "\(who) can stop at its \(w.zeroPercent) minimum."
            : "\(who) can stop while the sensor is below target."
        case .curveReachesZero:
          return subject.holdsMinimum
            ? "\(who) can stop at its \(w.zeroPercent) minimum."
            : "\(who) can stop where the curve reaches \(w.zeroPercent)."
        case .fallbackZero:
          return "\(who) can stop on its fallback power."
        case .leaderCanStop(let leader):
          return "\(who) can stop because \(FieldLabels.fan(leader)) can."
        }
      case .sourceNotConnected:
        return fan.map { "\($0)’s source sensor is not connected." }
          ?? "The source sensor is not connected."
      case .outsideUsualRange(let name):
        return "\(its(issue.fields.first, or: "a value")) is outside the usual range"
          + "\(usualRange(name, issue.fields.first, w))."
      case .outsidePlausibleRange(let name):
        let unusual = "unusual \(temperatureName(name))\(w.aside("outside \(plausible(name, w))"))"
        if let fan {
          let owner = name == "curve.temperatures" ? "\(fan)’s curve" : fan
          return "\(owner) has an \(unusual)."
        }
        return "\(capitalized(unusual))."
      case .unknownValue:
        return "\(its(issue.fields.first, or: "a setting")) has a value this app does not know."
          + " It is left as it is."
      case .ledRangeOutsideLimit, .lightLimitsNotRising, .lightNotEditable,
        .ledRangeOutsideLimitHeld, .zoneCovered, .lightSourceMissing, .lightSourceNotConnected:
        return lighting(code, zone: issue.zone, in: subject.content)
      }
    }
  }

  /// The caption's sentence on the issue's own page, where "the fan" is the
  /// issue's.
  private static func captionOnOwnPage(
    _ issue: DraftIssue, _ subject: Subject, _ w: Wording, at field: FieldID?
  ) -> String {
    func label(_ field: FieldID?, or fallback: String) -> String {
      field.map(FieldLabels.inSentence) ?? fallback
    }
    let zero = w.zeroPercent

    switch issue.kind {
    case .doesNotFit(let value):
      switch misfit(issue) {
      case .leader:
        return "the device has no \(FieldLabels.fan(value)) to follow. Choose another fan."
      case .sensor:
        return "the device has no \(FieldLabels.sensor(value)) to read. Choose another sensor."
      case .number(let field):
        return "\(FieldLabels.inSentence(field)) cannot be \(w.value(value, of: field))."
      case .unknown:
        return "a setting cannot be \(value)."
      }

    case .rule(let code):
      switch code {
      case .percentOutOfRange:
        return "\(label(issue.fields.first, or: "a power")) must be from "
          + (w.isSpoken ? "0 to 100 percent" : "0 to 100\u{00A0}%") + "."
      case .minAboveMax:
        let minimum = subject.value(of: .minPower, w)
        let maximum = subject.value(of: .maxPower, w)
        // A follower cannot change either: both values are given, and
        // `setOnLeader` adds where they are set.
        if subject.leader != nil {
          return "minimum power\(w.inset(minimum)) is above maximum power\(w.aside(maximum))."
        }
        if case .fan(_, .maxPower) = field {
          return "maximum power is below minimum power\(w.aside(minimum))."
            + " Raise it or lower the minimum."
        }
        return "minimum power is above maximum power\(w.aside(maximum))."
          + " Lower it or raise the maximum."
      case .curveTemperaturesDecrease(let index):
        guard let fan = issue.fan, let temperatures = subject.controller?.curve.temperatures,
          index > 0, temperatures.indices.contains(index)
        else { return "a curve point is below the one before it. Temperatures must not decrease." }
        let fields = (
          point: FieldID.fan(fan, .curveTemperature(point: index)),
          before: FieldID.fan(fan, .curveTemperature(point: index - 1))
        )
        var point = w.value(temperatures[index], of: fields.point)
        var before = w.value(temperatures[index - 1], of: fields.before)
        // Two values a hundredth apart can read the same in the field's one
        // decimal, and "50.0 is below 50.0" says nothing: they are then
        // given with every digit the device stores.
        if point == before {
          point = ChangeRows.exact(
            temperatures[index], of: fields.point, locale: w.locale, isSpoken: w.isSpoken)
          before = ChangeRows.exact(
            temperatures[index - 1], of: fields.before, locale: w.locale, isSpoken: w.isSpoken)
        }
        return "point \(index + 1)\(w.inset(point)) is below point \(index)\(w.aside(before))."
          + " Temperatures must not decrease."
      case .followsItself:
        return "a fan cannot follow itself. Choose another fan."
      case .followsAFollower:
        guard let (leader, itsLeader) = subject.leaderChain else {
          return "the fan it follows itself follows another. Choose another fan."
        }
        return "\(leader) itself follows \(itsLeader). Choose another fan."
      case .sourceRequired:
        let mode = subject.controller.map { FieldLabels.mode($0.mode) } ?? "This"
        return "\(mode) mode needs a source sensor."
      case .willNotRun:
        return "with maximum power at \(zero), the fan will not run."
      case .canStop(let reason):
        switch reason {
        case .presetZero:
          return "an output power of \(zero) can stop the fan."
        case .belowTarget:
          return subject.holdsMinimum
            ? "Hold minimum power is on, but minimum power is \(zero):"
              + " the fan can stop while the sensor is below target."
            : "with Hold minimum power off, the fan can stop while the sensor is below target."
        case .curveReachesZero:
          return subject.holdsMinimum
            ? "Hold minimum power is on, but minimum power is \(zero):"
              + " the fan can stop where the curve reaches \(zero)."
            : "with Hold minimum power off, the fan can stop where the curve reaches \(zero)."
        case .fallbackZero:
          return "with fallback power at \(zero),"
            + " the fan can stop when the source sensor is unavailable."
        case .leaderCanStop(let leader):
          return "\(FieldLabels.fan(leader)) can stop, and this fan follows it."
        }
      case .sourceNotConnected(let sensor):
        // The use of the fallback is not established: "expected".
        let fallback = subject.value(of: .fallbackPower, w)
        return "\(FieldLabels.sensor(sensor)) is not connected. After writing, the fan is expected"
          + (subject.setup?.fallbackPower == 0
            ? " to stop: its fallback is \(zero)." : " to run at its fallback, \(fallback).")
      case .outsideUsualRange(let name):
        return "\(label(issue.fields.first, or: "a value")) is outside the usual range"
          + "\(usualRange(name, issue.fields.first, w))."
      case .outsidePlausibleRange(let name):
        return "unusual \(temperatureName(name))\(w.aside("outside \(plausible(name, w))"))."
      case .unknownValue:
        return "\(label(issue.fields.first, or: "a setting")) has a value this app does not know."
          + " It is left as it is."
      case .ledRangeOutsideLimit, .lightLimitsNotRising, .lightNotEditable,
        .ledRangeOutsideLimitHeld, .zoneCovered, .lightSourceMissing, .lightSourceNotConnected:
        return lighting(code, zone: issue.zone, in: subject.content)
      }
    }
  }

  private static func rangeFault(_ fault: LEDRangeFault, of who: String) -> String {
    switch fault {
    case .noLEDs: "\(who) has no LEDs."
    case .pastLastLED: "\(who) reaches past LED 90."
    }
  }

  /// The sentence of a lighting finding, the same wherever it stands.
  private static func lighting(
    _ code: Finding.Code, zone: Int?, in content: DraftContent
  ) -> String {
    let who = zone.map { "Zone \($0 + 1)" } ?? "A zone"
    switch code {
    case .ledRangeOutsideLimit(let fault):
      return "\(rangeFault(fault, of: who)) Change its LEDs before writing."
    case .ledRangeOutsideLimitHeld(let fault):
      return rangeFault(fault, of: who)
    case .lightLimitsNotRising:
      return "\(who): Limits must rise from step to step."
    case .lightNotEditable(.effect):
      return "\(who) has an effect this app cannot write."
        + " Choose another effect or remove the zone."
    case .lightNotEditable(.source):
      return "\(who) follows a source this app does not know."
        + " Choose a sensor or remove the zone."
    case .zoneCovered(let zones):
      let names = zones.map { String($0 + 1) }
      let covering =
        names.count > 1
        ? "Zones \(names.dropLast().joined(separator: ", ")) and \(names.last ?? "")"
        : "Zone \(names.first ?? "")"
      // Which of two zones shows is not yet confirmed: "may".
      return "\(who) may show on no LED: \(covering) \(names.count > 1 ? "cover" : "covers") it."
    case .lightSourceMissing:
      // An effect that shows a sensor's value says so by its name.
      if let zone, case .effect(let kind)? = content.value(of: .light(zone, .effect)),
        kind.needsSource
      {
        return "\(who): \(EffectLabels.name(kind)) has no sensor to follow."
      }
      return "\(who) follows the sensor, and no sensor is chosen."
    case .lightSourceNotConnected(let sensor):
      return "\(who) follows \(FieldLabels.sensor(sensor)), which is not connected."
    case .percentOutOfRange, .minAboveMax, .curveTemperaturesDecrease, .followsItself,
      .followsAFollower, .sourceRequired, .willNotRun, .canStop, .sourceNotConnected,
      .outsideUsualRange, .outsidePlausibleRange, .unknownValue:
      // Not a lighting finding: worded where its fan is known.
      return "\(who) has a setting to check."
    }
  }

  /// The caption's sentence at a field of the leader: "the fan" there is the
  /// leader, so the follower that has the issue is named, with its own values.
  private static func captionAtLeader(
    _ issue: DraftIssue, _ subject: Subject, _ w: Wording
  ) -> String {
    let who = "\(subject.fanName ?? "A fan"), which follows this fan,"
    let zero = w.zeroPercent
    /// What the follower holds that lets it stop.
    let holding =
      subject.holdsMinimum ? "has a minimum power of \(zero)" : "has Hold minimum power off"

    switch issue.kind {
    case .doesNotFit:
      // Raised for the field itself, never for a follower of its fan.
      return "\(who) has a value that is out of range."
    case .rule(let code):
      switch code {
      case .percentOutOfRange:
        let label = issue.fields.first.map(FieldLabels.inSentence) ?? "power"
        return "\(who) has a \(label) outside \(w.percentRange)."
      case .minAboveMax:
        return "\(who) has a minimum power\(w.inset(subject.value(of: .minPower, w)))"
          + " above its maximum power\(w.aside(subject.value(of: .maxPower, w)))."
      case .willNotRun:
        return "\(who) has a maximum power of \(zero) and will not run."
      case .canStop(let reason):
        switch reason {
        case .belowTarget:
          return "\(who) \(holding) and can stop while the sensor is below target."
        case .curveReachesZero:
          return "\(who) \(holding) and can stop where the curve reaches \(zero)."
        case .presetZero, .fallbackZero, .leaderCanStop:
          return "\(who) can stop."
        }
      // None of these is raised at a leader's field: a follower's controller
      // is not judged, and its mode, source and fallback are its own.
      case .curveTemperaturesDecrease, .followsItself, .followsAFollower, .sourceRequired,
        .sourceNotConnected, .outsideUsualRange, .outsidePlausibleRange, .unknownValue,
        .ledRangeOutsideLimit, .lightLimitsNotRising, .lightNotEditable,
        .ledRangeOutsideLimitHeld, .zoneCovered, .lightSourceMissing, .lightSourceNotConnected:
        return "\(who) has a setting to check on its own page."
      }
    }
  }

  private enum Misfit {
    /// A fan to follow, or a sensor to read, that no device has.
    case leader, sensor
    case number(FieldID)
    case unknown
  }

  private static func misfit(_ issue: DraftIssue) -> Misfit {
    switch issue.fields.first {
    case .fan(_, .mode): .leader
    case .fan(_, .source): .sensor
    case .some(let field): .number(field)
    case nil: .unknown
    }
  }

  /// " (35.0–41.0 °C)" from `Rules.usualRanges`; empty for a field the
  /// rules have no range for, which they then do not raise either.
  private static func usualRange(_ name: String, _ field: FieldID?, _ w: Wording) -> String {
    let key = name.hasPrefix("sensorOffsets[") ? "sensorOffset" : name
    guard let field, let range = Rules.usualRanges[key] else { return "" }
    return w.aside(w.range(range, of: field))
  }

  private static func plausible(_ name: String, _ w: Wording) -> String {
    w.wholeDegrees(
      name == "startupTemperature"
        ? Rules.plausibleStartupTemperatures : Rules.plausibleTemperatures)
  }

  private static func temperatureName(_ name: String) -> String {
    switch name {
    case "startupTemperature": "startup temperature"
    case "targetTemperature": "target temperature"
    default: "temperature"
    }
  }

  private static func capitalized(_ text: String) -> String {
    text.prefix(1).uppercased() + text.dropFirst()
  }
}

/// The fan an issue is about, as far as the content has it: nothing here
/// reads an index the content may lack.
private struct Subject {
  var fan: Int?
  var setup: FanSetup?
  var controller: Controller?
  /// The fan this one takes its mirrored setup from, as `Draft` reads it.
  var leader: Int?
  /// The leader, and the fan the leader follows in turn.
  var leaderChain: (String, String)?
  let content: DraftContent

  init(_ issue: DraftIssue, in content: DraftContent) {
    let fans = content.config.fans
    self.content = content
    fan = issue.fan
    guard let fan, fans.indices.contains(fan) else { return }
    setup = fans[fan].setup
    controller = fans[fan].controller
    guard case .follow(let leader) = fans[fan].controller.mode.normalized,
      leader != fan, fans.indices.contains(leader)
    else { return }
    self.leader = leader
    if case .follow(let next) = fans[leader].controller.mode.normalized {
      leaderChain = (FieldLabels.fan(leader), FieldLabels.fan(next))
    }
  }

  var fanName: String? { fan.map(FieldLabels.fan) }
  var leaderName: String { leader.map(FieldLabels.fan) ?? "its leader" }

  /// Hold minimum is on. A can-stop issue is then raised only for a
  /// minimum of 0 %, which holds nothing.
  var holdsMinimum: Bool { setup?.holdMinPower ?? false }

  /// One of the fan's own powers, as its field shows it.
  func value(of field: FanField, _ w: Wording) -> String {
    guard let fan, case .number(let raw) = content.value(of: .fan(fan, field)) else {
      return "its value"
    }
    return w.value(raw, of: .fan(fan, field))
  }

  /// The settings among `fields` that the follower takes from its leader
  /// and cannot edit itself; empty for a fan that follows none.
  func mirrored(in fields: [FieldID]) -> [FanField] {
    guard let leader else { return [] }
    return fields.compactMap { field in
      if case .fan(leader, let fanField) = field, IssueCopy.mirroredFromLeader.contains(fanField) {
        fanField
      } else {
        nil
      }
    }
  }

  /// Whether the follower's own value of a mirrored setting is not its
  /// leader's: a device can be read that way, and the draft copies again
  /// only when an edit asks for it.
  func differsFromLeader(_ field: FanField) -> Bool {
    guard let fan, let leader else { return false }
    return content.value(of: .fan(fan, field)) != content.value(of: .fan(leader, field))
  }

  /// "Hold minimum power is set on Fan 1.": where the follower's mirrored
  /// settings of the issue are edited. When its copy differs from the
  /// leader's, also what brings it back: the draft gives a follower all of
  /// its leader's mirrored settings again when one of them is edited on the
  /// leader. `nil` for an issue that names no such setting.
  func setOnLeader(_ fields: [FieldID]) -> String? {
    let settings = mirrored(in: fields)
    guard let leader, let first = settings.first else { return nil }
    // Two of them are the minimum and the maximum the sentence has just named.
    let label = FieldLabels.label(.fan(leader, first))
    let isOne = settings.count == 1
    let set = "\(isOne ? "\(label) is" : "Both are") set on \(leaderName)"
    guard settings.contains(where: differsFromLeader) else { return set + "." }
    return "\(set), and this fan’s \(isOne ? "copy differs" : "copies differ")."
      + " Changing \(isOne ? "it" : "either") on \(leaderName) copies \(leaderName)’s settings"
      + " to this fan again."
  }
}
