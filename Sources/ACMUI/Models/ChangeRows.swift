import Foundation
import QuadroAppCore
import QuadroKit

/// The rows of a list of changes, grouped as the review sheet and the
/// changes popover show them.
///
/// What counts as one change is `countedChanges`: a curve is one row, a
/// mode with its leader is one row, and a value a follower takes from its
/// leader is a line under the leader's row, not a row.
public enum ChangeRows {
  /// A line under a row.
  public struct Note: Equatable, Sendable {
    public var text: String
    /// The line states something not yet observed on the device, and is
    /// shown with the unproven marker.
    public var isUnproven: Bool

    public init(text: String, isUnproven: Bool = false) {
      self.text = text
      self.isUnproven = isUnproven
    }
  }

  /// Both curves of a changed curve, for the thumbnail, and its changed
  /// points, for the rows the disclosure opens.
  public struct CurveChange: Equatable, Sendable {
    public var old: Curve
    public var new: Curve
    public var points: [Row]

    public init(old: Curve, new: Curve, points: [Row]) {
      self.old = old
      self.new = new
      self.points = points
    }
  }

  public struct Row: Equatable, Sendable, Identifiable {
    public enum ID: Hashable, Sendable {
      case field(FieldID)
      case curve(fan: Int)
      case point(fan: Int, point: Int)
      /// Two zones exchanged.
      case zoneOrder(Int, Int)
      /// A zone's first LED and its number of LEDs, as one row.
      case leds(zone: Int)
      /// The colours of a zone's list, as one row.
      case colours(zone: Int)
      case colour(zone: Int, slot: Int)
      /// One of a zone's two curves, as one row.
      case followsSensor(zone: Int, second: Bool)
      /// A setting of a newly chosen effect, under the effect's row.
      case detail(FieldID)
    }

    public var id: ID
    /// "Maximum power", "Curve — 2 points changed", "Point 6".
    public var label: String
    /// What the device holds; empty for a curve row.
    public var old: String
    /// What is to be written; for a curve row "2 points".
    public var new: String
    /// `false` for a value a follower takes from its leader: listed, since
    /// it is written, but not one of the changes the title counts.
    public var isCounted: Bool
    public var notes: [Note]
    public var curve: CurveChange?
    /// The colours of either side, drawn before its text; empty for a row
    /// that is not about a colour.
    public var oldSwatches: [Swatch] = []
    public var newSwatches: [Swatch] = []
    /// The rows a disclosure under this one opens: the settings of a newly
    /// chosen effect. None of them is counted.
    public var detail: [Row] = []
    /// What the disclosure is called: "Breathing — 5 settings".
    public var detailTitle: String?
    /// The fields a row of the lighting stands for: the two of a run of
    /// LEDs, the three of a colour, every field of a zone whose effect
    /// changes. Empty for a row of a fan or a sensor.
    public var fields: [FieldID] = []
    /// "Maximum power, 100 percent, 90 percent": setting, on device, new.
    public var spoken: String

    public init(
      id: ID, label: String, old: String, new: String, isCounted: Bool = true,
      notes: [Note] = [], curve: CurveChange? = nil, spoken: String
    ) {
      self.id = id
      self.label = label
      self.old = old
      self.new = new
      self.isCounted = isCounted
      self.notes = notes
      self.curve = curve
      self.spoken = spoken
    }
  }

  public struct Group: Equatable, Sendable, Identifiable {
    public enum ID: Hashable, Sendable {
      case fan(Int)
      /// The fan's changed settings that its mode does not use.
      case unused(fan: Int)
      case sensors
      /// The strip's own settings, and the order of the zones.
      case strip
      /// One zone that changes, counted from 0.
      case zone(Int)
    }

    public var id: ID
    /// "Fan 1 — Front intake", "Fan 1 — settings not used in the current
    /// mode", "Sensors".
    public var title: String
    /// Right of the title: the predicted effect, or "Stored, but not
    /// expected to be used in Curve".
    public var effect: String?
    public var page: Page
    public var rows: [Row]

    public init(id: ID, title: String, effect: String?, page: Page, rows: [Row]) {
      self.id = id
      self.title = title
      self.effect = effect
      self.page = page
      self.rows = rows
    }
  }

  /// "2 points", "1 point": a changed curve in the changes popover.
  public static func pointsChanged(_ count: Int) -> String {
    count == 1 ? "1 point" : "\(count) points"
  }

  /// The groups of `changes`, which are the differences from `device` to
  /// `target` (`DraftDiff.changes`): per fan its used settings, then those
  /// its mode does not use, then the sensors. `live` gives the predicted
  /// effects; without it there are none.
  public static func groups(
    device: DraftContent, target: DraftContent, changes: [FieldChange], live: StatusReport?,
    locale: Locale
  ) -> [Group] {
    let builder = Builder(
      device: device, target: target, changes: changes, live: live, locale: locale)
    var groups: [Group] = []
    for fan in target.config.fans.indices {
      let (used, unused) = builder.rows(ofFan: fan)
      if !used.isEmpty {
        groups.append(
          Group(
            id: .fan(fan), title: builder.title(ofFan: fan),
            // Nothing is "predicted now" without a report of now.
            effect: live == nil
              ? nil
              : Prediction.effect(
                fan: fan, in: target, device: device, live: live, locale: locale),
            page: .fan(fan), rows: used))
      }
      if !unused.isEmpty {
        groups.append(
          Group(
            id: .unused(fan: fan),
            title: "\(FieldLabels.fan(fan)) — settings not used in the current mode",
            effect: builder.unusedEffect(ofFan: fan), page: .fan(fan), rows: unused))
      }
    }
    let sensors = builder.sensorRows()
    if !sensors.isEmpty {
      groups.append(
        Group(id: .sensors, title: "Sensors", effect: nil, page: .sensors, rows: sensors))
    }
    // The lighting after fans and sensors: the strip, then each zone that
    // changes, each change as the person counts it.
    groups += lightingGroups(device: device, target: target, changes: changes, locale: locale)
    return groups
  }

  /// A number with every digit its field stores, where the field's own
  /// text would round it away: "19.89 %", "−5.50 °C". Spoken, the unit is
  /// named. A field without a number format gives its plain number.
  /// `content` is what the field is of, for a number whose format is its
  /// effect's.
  static func exact(
    _ raw: Int, of field: FieldID, locale: Locale, isSpoken: Bool = false,
    in content: DraftContent? = nil
  ) -> String {
    let wording = Wording(locale: locale, isSpoken: isSpoken, content: content)
    guard let format = content.map({ $0.format(of: field) }) ?? field.format else {
      return wording.value(raw, of: field)
    }
    // A number shown on another scale than it is stored on has no digits
    // to add: the stored number itself tells two such values apart.
    guard format.scale == .decimal else { return "value \(raw)" }
    var digits = 0
    var scale = 1
    while scale < format.rawPerUnit {
      scale *= 10
      digits += 1
    }
    var text = String(raw.magnitude / UInt(scale))
    if digits > 0 {
      let fraction = String(raw.magnitude % UInt(scale))
      text +=
        (locale.decimalSeparator ?? ".") + String(repeating: "0", count: digits - fraction.count)
        + fraction
    }
    if raw < 0 { text = (isSpoken ? "minus " : "\u{2212}") + text }
    let unit =
      isSpoken
      ? Wording.spokenUnit(of: field, in: content) : FieldLabels.unit(field, in: content)
    return unit.map { isSpoken ? "\(text) \($0)" : ShownNumber.with(text, $0) } ?? text
  }

  /// Whether the mode a fan is in uses `field`. A setting that is not used
  /// is stored all the same.
  ///
  /// Of the fan's setup, minimum power, maximum power and hold minimum
  /// power are not used in Power preset, which applies its value as it
  /// is; start boost, chart speed, fallback power and the name are used
  /// in every mode. A controller's own values are used in its mode only.
  /// A mode this app does not know is taken to use everything.
  static func isUsed(_ field: FanField, in mode: FanMode) -> Bool {
    let mode = mode.normalized
    if case .unknown = mode { return true }
    switch field {
    case .name, .mode, .fallbackPower, .startBoost, .chartMaxRPM:
      return true
    case .minPower, .maxPower, .holdMinPower:
      return mode != .powerPreset
    case .presetPower:
      return mode == .powerPreset
    case .source:
      return mode == .curve || mode == .targetTemperature
    case .targetTemperature, .p, .i, .d, .resetTime, .hysteresis:
      return mode == .targetTemperature
    case .startupTemperature, .curveTemperature, .curveOutput:
      return mode == .curve
    }
  }
}

/// Builds the rows of one list of changes.
private struct Builder {
  typealias Row = ChangeRows.Row
  typealias Note = ChangeRows.Note

  var device: DraftContent
  var target: DraftContent
  var changes: [FieldChange]
  var live: StatusReport?
  var locale: Locale

  private var shown: Wording { Wording(locale: locale, content: target) }
  private var said: Wording { Wording(locale: locale, isSpoken: true, content: target) }

  /// "Fan 1 — Front intake": the name the fan will have. A fan without a
  /// name, or named as its page is, is "Fan 4".
  func title(ofFan fan: Int) -> String {
    let page = FieldLabels.fan(fan)
    guard case .text(let name) = target.value(of: .fan(fan, .name)), !name.isEmpty, name != page
    else { return page }
    return "\(page) — \(name)"
  }

  func unusedEffect(ofFan fan: Int) -> String? {
    guard target.config.fans.indices.contains(fan) else { return nil }
    switch target.config.fans[fan].controller.mode.normalized {
    // What a mode does with a setting it does not show is not observed
    // for every mode and field: an expectation, not "ignores".
    case .follow(let leader):
      return "Saved, but not expected to be used while this fan follows"
        + " \(FieldLabels.fan(leader))"
    case let mode:
      return "Saved, but not expected to be used in \(FieldLabels.mode(mode))"
    }
  }

  /// The rows of one fan: those its mode uses, and those it does not.
  func rows(ofFan fan: Int) -> (used: [Row], unused: [Row]) {
    guard target.config.fans.indices.contains(fan) else { return ([], []) }
    let mode = target.config.fans[fan].controller.mode
    var used: [Row] = []
    var unused: [Row] = []
    func place(_ row: Row, of field: FanField) {
      if ChangeRows.isUsed(field, in: mode) { used.append(row) } else { unused.append(row) }
    }

    for field in Self.rowOrder {
      guard let change = changes.first(where: { $0.field == .fan(fan, field) }) else { continue }
      if !change.isDerived {
        place(fieldRow(change, notes: followerNotes(ofFan: fan, field: field)), of: field)
      } else if let copied = copiedRow(change, fan: fan, field: field) {
        place(copied, of: field)
      }
    }
    // One row for the whole curve, after the fan's other settings.
    if let curve = curveRow(ofFan: fan) { place(curve, of: .curveOutput(point: 0)) }
    return (used, unused)
  }

  /// The order of a fan's rows, as the review draws them; the curve follows.
  private static let rowOrder: [FanField] = [
    .name, .mode, .presetPower, .source, .targetTemperature, .startupTemperature, .minPower,
    .maxPower, .holdMinPower, .startBoost, .fallbackPower, .chartMaxRPM, .p, .i, .d, .resetTime,
    .hysteresis,
  ]

  /// Per sensor its name, then its offset with what the fans that read the
  /// sensor would then read.
  func sensorRows() -> [Row] {
    var rows: [Row] = []
    for sensor in target.config.sensorOffsets.indices {
      if let name = changes.first(where: { $0.field == .sensorName(sensor) }) {
        rows.append(fieldRow(name, notes: []))
      }
      if let offset = changes.first(where: { $0.field == .sensorOffset(sensor) }) {
        rows.append(fieldRow(offset, notes: offsetNotes(sensor: sensor)))
      }
    }
    return rows
  }

  // MARK: - Private

  private func fieldRow(_ change: FieldChange, notes: [Note], isCounted: Bool = true) -> Row {
    let label = FieldLabels.label(change.field)
    // Two numbers the field shows alike are given with every digit.
    let isExact =
      text(change.old, of: change.field, isSpoken: false, isExact: false)
      == text(change.new, of: change.field, isSpoken: false, isExact: false)
    func side(_ value: FieldValue, isSpoken: Bool) -> String {
      text(value, of: change.field, isSpoken: isSpoken, isExact: isExact)
    }
    return Row(
      id: .field(change.field), label: label, old: side(change.old, isSpoken: false),
      new: side(change.new, isSpoken: false), isCounted: isCounted, notes: notes,
      spoken: "\(label), \(side(change.old, isSpoken: true)),"
        + " \(side(change.new, isSpoken: true))")
  }

  private func text(
    _ value: FieldValue, of field: FieldID, isSpoken: Bool, isExact: Bool
  ) -> String {
    switch value {
    case .number(let raw): number(raw, of: field, isSpoken: isSpoken, isExact: isExact)
    case .flag(let isOn): isOn ? "On" : "Off"
    case .mode(let mode): FieldLabels.mode(mode)
    case .source(let source): FieldLabels.source(source)
    case .text(let name): name.isEmpty ? "(empty)" : name
    case .effect(let kind): FieldLabels.effect(kind)
    case .lightSource(let source): FieldLabels.lightSource(source)
    }
  }

  private func number(_ raw: Int, of field: FieldID, isSpoken: Bool, isExact: Bool) -> String {
    isExact
      ? ChangeRows.exact(raw, of: field, locale: locale, isSpoken: isSpoken, in: target)
      : (isSpoken ? said : shown).value(raw, of: field)
  }

  /// "Curve — 2 points changed", with a row for each point that differs.
  private func curveRow(ofFan fan: Int) -> Row? {
    guard device.config.fans.indices.contains(fan), target.config.fans.indices.contains(fan)
    else { return nil }
    let old = device.config.fans[fan].controller.curve
    let new = target.config.fans[fan].controller.curve
    let count = min(
      old.temperatures.count, old.outputs.count, new.temperatures.count, new.outputs.count)
    let points = (0..<count).compactMap { point -> Row? in
      guard
        old.temperatures[point] != new.temperatures[point]
          || old.outputs[point] != new.outputs[point]
      else { return nil }
      func value(_ curve: Curve, isSpoken: Bool, isExact: Bool) -> String {
        number(
          curve.temperatures[point], of: .fan(fan, .curveTemperature(point: point)),
          isSpoken: isSpoken, isExact: isExact)
          + (isSpoken ? ", " : " · ")
          + number(
            curve.outputs[point], of: .fan(fan, .curveOutput(point: point)),
            isSpoken: isSpoken, isExact: isExact)
      }
      // A point whose two sides are shown alike is given with every digit.
      let isExact =
        value(old, isSpoken: false, isExact: false) == value(new, isSpoken: false, isExact: false)
      let label = "Point \(point + 1)"
      // The curve's row is the one change; its points are its detail.
      return Row(
        id: .point(fan: fan, point: point), label: label,
        old: value(old, isSpoken: false, isExact: isExact),
        new: value(new, isSpoken: false, isExact: isExact), isCounted: false,
        spoken: "\(label), \(value(old, isSpoken: true, isExact: isExact)),"
          + " \(value(new, isSpoken: true, isExact: isExact))")
    }
    guard !points.isEmpty else { return nil }
    let changed = ChangeRows.pointsChanged(points.count)
    return Row(
      id: .curve(fan: fan), label: "Curve — \(changed) changed", old: "", new: changed,
      curve: ChangeRows.CurveChange(old: old, new: new, points: points),
      spoken: "Curve, \(changed) changed")
  }

  /// The fans that follow `fan` in `target`.
  private func followers(of fan: Int) -> [Int] {
    target.config.fans.indices.filter { follower in
      guard follower != fan,
        case .follow(fan) = target.config.fans[follower].controller.mode.normalized
      else { return false }
      return true
    }
  }

  private func leader(of fan: Int) -> Int? {
    guard case .follow(let leader) = target.config.fans[fan].controller.mode.normalized,
      leader != fan, target.config.fans.indices.contains(leader)
    else { return nil }
    return leader
  }

  /// Whether `changes` has `field` of `fan` as a change of its own.
  private func hasOwnChange(fan: Int, field: FanField) -> Bool {
    changes.contains { $0.field == .fan(fan, field) && !$0.isDerived }
  }

  /// "Also applied to Fan 3, which follows Fan 2": the followers whose
  /// value changes with this one.
  private func followerNotes(ofFan fan: Int, field: FanField) -> [Note] {
    let copied = followers(of: fan).filter { follower in
      changes.contains { $0.field == .fan(follower, field) && $0.isDerived }
    }
    guard !copied.isEmpty else { return [] }
    let names = copied.map(FieldLabels.fan)
    let list =
      names.count == 1
      ? names[0] : names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    let verb = names.count == 1 ? "follows" : "follow"
    return [Note(text: "Also applied to \(list), which \(verb) \(FieldLabels.fan(fan))")]
  }

  /// A value a follower takes from its leader while the leader's own does
  /// not change: by its mode, or because the device held another. It is
  /// written, so it is listed, and it is not counted.
  private func copiedRow(_ change: FieldChange, fan: Int, field: FanField) -> Row? {
    guard let leader = leader(of: fan) else { return fieldRow(change, notes: []) }
    guard !hasOwnChange(fan: leader, field: field) else { return nil }
    return fieldRow(
      change,
      notes: [Note(text: "Copied from \(FieldLabels.fan(leader)), which this fan follows")],
      isCounted: false)
  }

  /// "Predicted now: Fan 1 reads 32.9 °C": each fan whose controller reads
  /// the sensor, and each fan that follows one. Not observed at an offset
  /// other than 0, so the lines carry the unproven marker.
  private func offsetNotes(sensor: Int) -> [Note] {
    let predicted = live.flatMap {
      Prediction.sensor(
        sensor, live: $0, deviceOffsets: device.config.sensorOffsets,
        draftOffsets: target.config.sensorOffsets)
    }
    let reads =
      predicted.map { "reads \(shown.value($0, of: .fan(0, .startupTemperature)))" }
      ?? "reads this sensor"
    let fans = target.config.fans
    var notes: [Note] = []
    for fan in fans.indices {
      let controller = fans[fan].controller
      let mode = controller.mode.normalized
      guard mode == .curve || mode == .targetTemperature,
        controller.source.normalized == .sensor(sensor)
      else { continue }
      for reader in [fan] + followers(of: fan) {
        let via = reader == fan ? "" : " via \(FieldLabels.fan(fan))"
        notes.append(
          Note(
            text: "\(predicted == nil ? "" : "Predicted now: ")\(FieldLabels.fan(reader))"
              + " \(reads)\(via)",
            isUnproven: predicted != nil))
      }
    }
    return notes
  }
}
