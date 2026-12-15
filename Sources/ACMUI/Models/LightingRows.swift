import Foundation
import LightingPreview
import QuadroAppCore
import QuadroKit

/// One thing the person counts among the changes of the lighting. A
/// changed effect replaces some sixty bytes: listed and counted field by
/// field, a review could not be read and its count would mean nothing.
enum LightingChange: Equatable {
  /// The strip's switch or its brightness.
  case strip(FieldChange)
  /// Two zones exchanged, with their names. The zones are counted from 0.
  case move(Int, Int)
  /// Another effect, with its initial settings; also a zone set up or
  /// removed, and then with its LEDs.
  case effect(zone: Int, FieldChange)
  case name(zone: Int, FieldChange)
  /// The first LED and the number of LEDs, together.
  case leds(zone: Int)
  /// The colours of the effect's list and how many there are, together.
  case colourList(zone: Int)
  /// One colour that is in no list: its three parts together.
  case colour(zone: Int, slot: Int)
  /// One parameter, one option, or one of the two smoothings.
  case setting(zone: Int, FieldChange)
  case source(zone: Int, FieldChange)
  /// One curve: its switch and its four ends, together.
  case curve(zone: Int, second: Bool)

  /// The zone it is about, from 0; `nil` for the strip and for a move.
  var zone: Int? {
    switch self {
    case .strip, .move: nil
    case .effect(let zone, _), .name(let zone, _), .leds(let zone), .colourList(let zone),
      .colour(let zone, _), .setting(let zone, _), .source(let zone, _), .curve(let zone, _):
      zone
    }
  }

  /// One change with the fields that make it up.
  struct Part: Equatable {
    var change: LightingChange
    var fields: [FieldChange]
  }

  /// What `changes` hold of the lighting, as the person counts it, in the
  /// order the review lists it. `target` is what the changes lead to: with
  /// it a move is told from two zones edited alike, and a colour of a list
  /// from one that stands alone. Without it every colour stands alone and
  /// nothing is a move.
  static func all(in changes: [FieldChange], target: DraftContent?) -> [LightingChange] {
    parts(in: changes, target: target).map(\.change)
  }

  /// The same, each with its fields. Every field of `changes` that is the
  /// strip's or a zone's is in one part and in no other.
  static func parts(in changes: [FieldChange], target: DraftContent?) -> [Part] {
    var found: [Part] = []
    var byZone: [Int: [(LightField, FieldChange)]] = [:]
    for change in changes {
      switch change.field {
      case .strip: found.append(Part(change: .strip(change), fields: [change]))
      case .light(let zone, let field): byZone[zone, default: []].append((field, change))
      case .fan, .sensorOffset, .sensorName: break
      }
    }

    var moved: Set<Int> = []
    if let target {
      let old = Dictionary(
        changes.map { ($0.field, $0.old) }, uniquingKeysWith: { first, _ in first })
      func before(_ zone: Int, _ field: LightField) -> FieldValue? {
        old[.light(zone, field)] ?? target.value(of: .light(zone, field))
      }
      func exchanged(_ one: Int, _ other: Int) -> Bool {
        zoneFields.allSatisfy { field in
          before(one, field) == target.value(of: .light(other, field))
            && before(other, field) == target.value(of: .light(one, field))
        }
      }
      let zones = byZone.keys.sorted()
      for (index, one) in zones.enumerated() where !moved.contains(one) {
        if let other = zones[(index + 1)...].first(where: {
          !moved.contains($0) && exchanged(one, $0)
        }) {
          moved.formUnion([one, other])
          found.append(
            Part(
              change: .move(one, other),
              fields: ((byZone[one] ?? []) + (byZone[other] ?? [])).map(\.1)))
        }
      }
    }

    for zone in byZone.keys.sorted() where !moved.contains(zone) {
      found += of(zone: zone, byZone[zone] ?? [], target: target)
    }
    return found
  }

  /// Every field a zone has.
  private static let zoneFields: [LightField] = FieldID.all.compactMap {
    if case .light(0, let field) = $0 { field } else { nil }
  }

  private static func of(
    zone: Int, _ changes: [(LightField, FieldChange)], target: DraftContent?
  ) -> [Part] {
    var parts: [Part] = []
    func add(_ unit: LightingChange, _ change: FieldChange) {
      if let index = parts.firstIndex(where: { $0.change == unit }) {
        parts[index].fields.append(change)
      } else {
        parts.append(Part(change: unit, fields: [change]))
      }
    }
    if let name = changes.first(where: { $0.0 == .name })?.1 { add(.name(zone: zone, name), name) }
    if let effect = changes.first(where: { $0.0 == .effect })?.1 {
      // A zone set up or removed is said with its LEDs; between two
      // effects the LEDs are a change of their own.
      let isSetUpOrRemoved = effect.old == .effect(.none) || effect.new == .effect(.none)
      // The effect before the LEDs, as the editor has them.
      let chosen = LightingChange.effect(zone: zone, effect)
      add(chosen, effect)
      // A curve that is off on both sides is not seen: its ends come with
      // the effect. One that is switched, or is on, is a change of its own.
      func isOffThroughout(second: Bool) -> Bool {
        let follows: LightField = second ? .secondFollows : .firstFollows
        guard !changes.contains(where: { $0.0 == follows }) else { return false }
        // Without what the changes lead to, a switch that stays is taken
        // as off: the ends then come with the effect.
        guard let target else { return true }
        return target.value(of: .light(zone, follows)) == .flag(false)
      }
      // The sensor, the smoothing and the curves are written with the
      // effect and are no setting of it: each is a change of its own, as
      // the LEDs are.
      for (field, change) in changes where field != .name && field != .effect {
        switch field {
        case .firstLED, .ledCount: add(isSetUpOrRemoved ? chosen : .leds(zone: zone), change)
        case .source: add(.source(zone: zone, change), change)
        case .smoothingRising, .smoothingFalling: add(.setting(zone: zone, change), change)
        case .firstFollows, .firstInputLow, .firstInputHigh, .firstOutputLow, .firstOutputHigh:
          add(isOffThroughout(second: false) ? chosen : .curve(zone: zone, second: false), change)
        case .secondFollows, .secondInputLow, .secondInputHigh, .secondOutputLow,
          .secondOutputHigh:
          add(isOffThroughout(second: true) ? chosen : .curve(zone: zone, second: true), change)
        case .name, .effect, .option, .parameter, .hue, .saturation, .value: add(chosen, change)
        }
      }
      return parts
    }
    let spec = target.flatMap { content -> EffectSpec? in
      guard case .effect(let kind) = content.value(of: .light(zone, .effect)) else { return nil }
      return EffectCatalogue.spec(kind)
    }
    let countSlot = spec?.counted.flatMap { counted in
      spec?.parameters.first { $0.parameter == counted.parameter }?.slot
    }
    func isListed(_ slot: Int) -> Bool {
      guard let spec, spec.counted != nil, spec.colours.indices.contains(slot) else { return false }
      switch spec.colours[slot] {
      case .listed, .step, .part: return true
      case .colour, .background, .start, .peak, .fixed: return false
      }
    }
    for (field, change) in changes {
      switch field {
      case .name, .effect: break
      case .firstLED, .ledCount: add(.leds(zone: zone), change)
      case .source: add(.source(zone: zone, change), change)
      case .smoothingRising, .smoothingFalling, .option: add(.setting(zone: zone, change), change)
      case .firstFollows, .firstInputLow, .firstInputHigh, .firstOutputLow, .firstOutputHigh:
        add(.curve(zone: zone, second: false), change)
      case .secondFollows, .secondInputLow, .secondInputHigh, .secondOutputLow, .secondOutputHigh:
        add(.curve(zone: zone, second: true), change)
      case .parameter(let slot):
        add(slot == countSlot ? .colourList(zone: zone) : .setting(zone: zone, change), change)
      case .hue(let slot), .saturation(let slot), .value(let slot):
        add(isListed(slot) ? .colourList(zone: zone) : .colour(zone: zone, slot: slot), change)
      }
    }
    return parts
  }
}

extension Array where Element == FieldChange {
  /// What the person counts, with the lighting counted as the review lists
  /// it (`LightingChange`): an effect with its initial settings is one, a
  /// colour is one, a colour list is one, a move is one. `target` is what
  /// the changes lead to: the draft.
  public func countedChanges(in target: DraftContent?) -> Int {
    let others = filter {
      switch $0.field {
      case .strip, .light: false
      case .fan, .sensorOffset, .sensorName: true
      }
    }
    return others.countedChanges + LightingChange.all(in: self, target: target).count
  }
}

// MARK: - Rows

extension ChangeRows {
  /// A colour as a row shows it beside its text.
  public enum Swatch: Equatable, Sendable {
    case colour(RGB8)
    /// A colour the app cannot show: hatched.
    case unknown
  }

  /// The groups of the lighting: "Lighting — Strip", with the zone order at
  /// its head, then one for each zone that changes.
  static func lightingGroups(
    device: DraftContent, target: DraftContent, changes: [FieldChange], locale: Locale,
    zoneOrderIsConfirmed: Bool = false
  ) -> [Group] {
    let builder = LightingRowBuilder(device: device, target: target, locale: locale)
    let parts = LightingChange.parts(in: changes, target: target)
    var groups: [Group] = []
    let head = parts.filter { $0.change.zone == nil }.flatMap(builder.rows)
    // The zone order comes first.
    let ordered =
      head.filter { if case .zoneOrder = $0.id { true } else { false } }
      + head.filter { if case .zoneOrder = $0.id { false } else { true } }
    if !ordered.isEmpty {
      groups.append(
        Group(
          id: .strip, title: "Lighting — Strip", effect: nil, page: .lighting, rows: ordered))
    }
    let zones = Set(parts.compactMap(\.change.zone)).sorted()
    for zone in zones {
      let rows = parts.filter { $0.change.zone == zone }.flatMap(builder.rows)
      guard !rows.isEmpty else { continue }
      groups.append(
        Group(
          id: .zone(zone), title: builder.title(ofZone: zone),
          effect: builder.place(ofZone: zone, isConfirmed: zoneOrderIsConfirmed),
          page: .lighting, rows: rows))
    }
    return groups
  }
}

/// Builds the rows of the lighting.
struct LightingRowBuilder {
  typealias Row = ChangeRows.Row

  var device: DraftContent
  var target: DraftContent
  var locale: Locale

  private func record(_ zone: Int, in content: DraftContent) -> LEDRecord? {
    guard let records = content.config.lighting?.records, records.indices.contains(zone) else {
      return nil
    }
    return records[zone]
  }

  private func name(_ zone: Int, in content: DraftContent) -> String {
    if case .text(let name) = content.value(of: .light(zone, .name)) { return name }
    return ""
  }

  /// "Zone 2 — Fans": the name the zone will have; the number alone
  /// without one.
  func title(ofZone zone: Int) -> String {
    let name = name(zone, in: target)
    return name.isEmpty ? FieldLabels.zone(zone) : "\(FieldLabels.zone(zone)) — \(name)"
  }

  /// "LEDs 16–40" for a record's run, shown from 1.
  private func leds(_ record: LEDRecord, isSpoken: Bool = false) -> String {
    guard record.ledCount > 0 else { return Self.noLEDs }
    let (first, last) = (record.firstLED + 1, record.firstLED + record.ledCount)
    return isSpoken && first != last
      ? "LEDs \(first) to \(last)" : LightingCopy.range(first: first, last: last)
  }

  /// Right of a zone's title: where the zone will be. While it is not
  /// confirmed which of two zones shows, "LEDs 31–60 · shares LEDs with
  /// Zones 2 and 3"; once it is, "Shows on LEDs 41–45 · covered elsewhere
  /// by Zones 2 and 3" or "Shows on no LED". `nil` for a zone not used.
  func place(ofZone zone: Int, isConfirmed: Bool) -> String? {
    guard let records = target.config.lighting?.records, records.indices.contains(zone),
      records[zone].isInUse, records[zone].ledCount > 0
    else { return nil }
    let own = records[zone]
    let run = own.firstLED..<(own.firstLED + own.ledCount)
    func overlaps(_ other: LEDRecord) -> Bool {
      other.isInUse && other.ledCount > 0 && other.firstLED < run.upperBound
        && other.firstLED + other.ledCount > run.lowerBound
    }
    let sharing = records.indices.filter { $0 != zone && overlaps(records[$0]) }
    func zones(_ indices: [Int]) -> String {
      indices.count == 1
        ? FieldLabels.zone(indices[0])
        : "Zones \(LightingCopy.listed(indices.map { String($0 + 1) }))"
    }
    guard isConfirmed else {
      return sharing.isEmpty ? leds(own) : "\(leds(own)) · shares LEDs with \(zones(sharing))"
    }
    let above = sharing.filter { $0 < zone }
    let shown = run.filter { led in
      !above.contains {
        records[$0].firstLED <= led && led < records[$0].firstLED + records[$0].ledCount
      }
    }
    guard let first = shown.first, let last = shown.last else { return "Shows on no LED" }
    // Its runs, each as its ends.
    var runs: [(Int, Int)] = []
    for led in shown {
      if let lastRun = runs.last, lastRun.1 == led - 1 {
        runs[runs.count - 1].1 = led
      } else {
        runs.append((led, led))
      }
    }
    let where_ =
      runs.count == 1
      ? LightingCopy.range(first: first + 1, last: last + 1)
      : "LEDs "
        + LightingCopy.listed(runs.map { $0.0 == $0.1 ? "\($0.0 + 1)" : "\($0.0 + 1)–\($0.1 + 1)" })
    return above.isEmpty
      ? "Shows on \(where_)" : "Shows on \(where_) · covered elsewhere by \(zones(above))"
  }

  // MARK: Rows

  private func row(
    _ id: Row.ID, _ label: String, _ old: String, _ new: String,
    oldSwatches: [ChangeRows.Swatch] = [],
    newSwatches: [ChangeRows.Swatch] = [], notes: [ChangeRows.Note] = [], detail: [Row] = [],
    detailTitle: String? = nil, isCounted: Bool = true, said: (old: String, new: String)? = nil
  ) -> Row {
    // "Setting, on device, new"; a row with nothing on the device's side
    // says the setting and the new value.
    let saidOld = said?.old ?? old
    let hasOld = !saidOld.isEmpty && saidOld != Self.nothing
    var row = Row(
      id: id, label: label, old: old, new: new, isCounted: isCounted, notes: notes,
      spoken: hasOld
        ? "\(label), \(saidOld), \(said?.new ?? new)" : "\(label), \(said?.new ?? new)")
    row.oldSwatches = oldSwatches
    row.newSwatches = newSwatches
    row.detail = detail
    row.detailTitle = detailTitle
    if case .field(let field) = id { row.fields = [field] }
    return row
  }

  /// Under a changed effect, for what is written and not listed: the
  /// values of the new effect that are as choosing it leaves them.
  static func restIsUsual(_ kind: EffectKind) -> String {
    "The rest starts from \(EffectLabels.name(kind))’s usual settings."
  }

  /// A run that has no LED.
  static let noLEDs = "no LEDs"

  /// The "On device" side of a setting the device's effect does not have.
  static let nothing = "—"

  /// `value` as `field` shows it in what the changes lead to, or with
  /// `onDevice` in what the device has: what a number of a zone means
  /// depends on the zone's effect there.
  private func text(
    _ value: FieldValue, of field: FieldID, isSpoken: Bool = false, isExact: Bool = false,
    onDevice: Bool = false
  ) -> String {
    let content = onDevice ? device : target
    return switch value {
    case .number(let raw):
      isExact
        ? ChangeRows.exact(raw, of: field, locale: locale, isSpoken: isSpoken, in: content)
        : Wording(locale: locale, isSpoken: isSpoken, content: content).value(raw, of: field)
    case .flag(let isOn): isOn ? "On" : "Off"
    case .mode(let mode): FieldLabels.mode(mode)
    case .source(let source): FieldLabels.source(source)
    case .text(let name): name.isEmpty ? "(empty)" : name
    case .effect(let kind): FieldLabels.effect(kind)
    case .lightSource(let source): FieldLabels.lightSource(source)
    }
  }

  /// One field as one row. Two numbers the field shows alike are given
  /// with every digit, so that no row has the same text on both sides.
  private func fieldRow(_ change: FieldChange, label: String) -> Row {
    let field = change.field
    // The device's side as the device's effect means it: a share of a
    // gradient is a percentage there, whatever the zone becomes.
    let isExact = text(change.old, of: field, onDevice: true) == text(change.new, of: field)
    return row(
      .field(field), label, text(change.old, of: field, isExact: isExact, onDevice: true),
      text(change.new, of: field, isExact: isExact),
      said: (
        text(change.old, of: field, isSpoken: true, isExact: isExact, onDevice: true),
        text(change.new, of: field, isSpoken: true, isExact: isExact)
      ))
  }

  func stripRow(_ change: FieldChange) -> Row {
    fieldRow(change, label: FieldLabels.label(change.field))
  }

  /// "Zone order — Zone 2 and Zone 3 exchanged". The two zones are not
  /// listed setting by setting.
  func moveRow(_ one: Int, _ other: Int) -> Row {
    row(
      .zoneOrder(one, other), "Zone order", "",
      "\(FieldLabels.zone(one)) and \(FieldLabels.zone(other)) exchanged")
  }

  /// The rows of one change: one row, and the fields it stands for.
  ///
  /// Nothing is written that the review does not list. So a row that
  /// would read the same on both sides gives way to a row for each of its
  /// fields, the first of them counted. And a field that changes where its
  /// row does not show it has a row of its own after it, not counted: a
  /// colour past the end of its list, a colour that is drawn as before,
  /// the ends of a curve that is switched off, a value that shows as
  /// before beside one that does not.
  func rows(_ part: LightingChange.Part) -> [Row] {
    let fields = part.fields.map(\.field)
    func whole(_ row: Row?, hidden: [FieldChange] = []) -> [Row] {
      guard var row, row.old != row.new || row.oldSwatches != row.newSwatches else {
        return each(part.fields, firstIsCounted: true)
      }
      row.fields = fields.filter { field in !hidden.contains { $0.field == field } }
      return [row] + each(hidden, firstIsCounted: false)
    }
    switch part.change {
    case .strip(let change): return whole(stripRow(change))
    case .move(let one, let other):
      var row = moveRow(one, other)
      row.fields = fields
      return [row]
    case .name(_, let change): return whole(fieldRow(change, label: "Name"))
    case .source(_, let change): return whole(fieldRow(change, label: LightingCopy.sensor))
    case .setting(_, let change): return each([change], firstIsCounted: true)
    case .leds(let zone):
      guard let old = record(zone, in: device), let new = record(zone, in: target) else {
        return each(part.fields, firstIsCounted: true)
      }
      return whole(
        row(
          .leds(zone: zone), LightingCopy.ledsColumn, ends(old), ends(new),
          said: (ends(old, isSpoken: true), ends(new, isSpoken: true))))
    case .effect(let zone, _):
      guard let (row, hidden) = effectRow(zone, part.fields) else {
        return each(part.fields, firstIsCounted: true)
      }
      return whole(row, hidden: hidden)
    case .colour(let zone, let slot): return whole(colourRow(zone, slot))
    case .colourList(let zone):
      guard let old = record(zone, in: device), let new = record(zone, in: target) else {
        return each(part.fields, firstIsCounted: true)
      }
      // A colour's new value is seen in the row where it is in the list the
      // zone will have, and is not drawn there as it was before. One that
      // changes as it leaves the list is written and not in the row.
      let listed = Set(listSlots(of: new))
      func isSeen(_ slot: Int) -> Bool {
        listed.contains(slot) && old.colours.indices.contains(slot)
          && new.colours.indices.contains(slot) && hex(old.colours[slot]) != hex(new.colours[slot])
      }
      // The list's length is seen as the number of its colours. A count
      // outside the list's range is written as it is and shows as a length
      // inside it: the number is then in no colour, and has its own row.
      let countIsSeen = self.countIsSeen(of: new)
      let hidden = part.fields.filter { change in
        switch change.field {
        case .light(_, .hue(let slot)), .light(_, .saturation(let slot)),
          .light(_, .value(let slot)):
          !isSeen(slot)
        case .light(_, .parameter): !countIsSeen
        default: false
        }
      }
      return whole(listRow(zone), hidden: hidden)
    case .curve(let zone, let second):
      guard let new = record(zone, in: target) else {
        return each(part.fields, firstIsCounted: true)
      }
      // The sentence of a curve that is on has its four ends; "Off" has
      // none of them.
      let isOn = new.flags & SourceSwitch.mask(second: second) != 0
      let hidden = part.fields.filter { change in
        switch change.field {
        case .light(_, .firstFollows), .light(_, .secondFollows): false
        default: !isOn || showsAlike(change)
        }
      }
      return whole(curveRow(zone, second: second), hidden: hidden)
    }
  }

  /// Whether a number reads the same on both sides as its field shows it.
  private func showsAlike(_ change: FieldChange) -> Bool {
    text(change.old, of: change.field, onDevice: true) == text(change.new, of: change.field)
  }

  /// Each field as a row of its own, called what the zone's effect calls it.
  private func each(_ changes: [FieldChange], firstIsCounted: Bool) -> [Row] {
    changes.enumerated().map { index, change in
      let label: String
      if case .light(let zone, let field) = change.field {
        // A list's length in a row of its own stands beside the list's
        // row, which has the list's word.
        if case .parameter(let slot) = field, let record = record(zone, in: target),
          countSlot(of: record) == slot,
          let counted = EffectCatalogue.spec(record.kind)?.counted,
          let own = EffectLabels.countLabel(counted.parameter)
        {
          label = own
        } else {
          label = FieldLabels.setting(field, of: record(zone, in: target)?.kind ?? .none)
        }
      } else {
        label = FieldLabels.label(change.field)
      }
      var row = fieldRow(change, label: label)
      row.isCounted = firstIsCounted && index == 0
      return row
    }
  }

  /// "16–40": a run without the word.
  private func ends(_ record: LEDRecord, isSpoken: Bool = false) -> String {
    guard record.ledCount > 0 else { return Self.noLEDs }
    let first = record.firstLED + 1
    let last = record.firstLED + record.ledCount
    return first == last ? "\(first)" : "\(first)\(isSpoken ? " to " : "–")\(last)"
  }

  /// A record's effect as a zone set up or removed says it: "Wave on LEDs
  /// 31–60", "Not used".
  private func described(_ record: LEDRecord, withLEDs: Bool, isSpoken: Bool = false) -> String {
    guard record.isInUse else { return EffectLabels.notUsed }
    let name = EffectLabels.name(record.kind)
    return withLEDs ? "\(name) on \(leds(record, isSpoken: isSpoken))" : name
  }

  /// The row of a changed effect, and those of `changes` that neither it
  /// nor a line under it shows and that are not as choosing the effect
  /// leaves them. Where some are as choosing it leaves them, the row says
  /// so in a note: the bytes the old effect used and the new one does not.
  private func effectRow(_ zone: Int, _ changes: [FieldChange]) -> (Row, [FieldChange])? {
    guard let old = record(zone, in: device), let new = record(zone, in: target) else { return nil }
    let withLEDs = !old.isInUse || !new.isInUse
    let detail = new.isInUse ? settings(of: new, zone: zone) : []

    var shown: Set<FieldID> = [.light(zone, .effect)]
    // "Wave on LEDs 31–60" says the run of a zone that is set up. "Not
    // used" says none: there the run is compared with the first LED alone,
    // as everything else a zone that becomes not used brings.
    if withLEDs, new.isInUse {
      shown.formUnion([.light(zone, .firstLED), .light(zone, .ledCount)])
    }
    for line in detail {
      switch line.id {
      case .detail(let field): shown.insert(field)
      case .colour(_, let slot): shown.formUnion(colourFields(zone, slot))
      case .colours:
        for slot in listSlots(of: new) { shown.formUnion(colourFields(zone, slot)) }
        if let slot = countSlot(of: new), countIsSeen(of: new) {
          shown.insert(.light(zone, .parameter(slot: slot)))
        }
      default: break
      }
    }
    // What the zone would have with the effect just chosen. For a zone
    // that becomes not used: the device's record as removing it leaves
    // it, so that what else the new record brings is listed.
    var usual = target
    usual.config.lighting?.records[zone] =
      EffectCatalogue.spec(new.kind)?.initialRecord(keeping: new)
      ?? (new.isInUse ? new : old.notUsed())
    let isKnown = EffectCatalogue.spec(new.kind) != nil || !new.isInUse
    let unseen = changes.filter { !shown.contains($0.field) }
    let asChosen = unseen.filter { isKnown && usual.value(of: $0.field) == $0.new }
    let hidden = unseen.filter { change in !asChosen.contains { $0.field == change.field } }

    let notes =
      asChosen.isEmpty
      ? [] : [ChangeRows.Note(text: new.isInUse ? Self.restIsUsual(new.kind) : Self.restIsNotUsed)]
    let row = row(
      .field(.light(zone, .effect)), LightingCopy.effectColumn,
      described(old, withLEDs: withLEDs), described(new, withLEDs: withLEDs), notes: notes,
      detail: detail,
      detailTitle: detail.isEmpty
        ? nil
        : "\(EffectLabels.name(new.kind)) — \(detail.count)"
          + " \(detail.count == 1 ? "setting" : "settings")",
      said: (
        described(old, withLEDs: withLEDs, isSpoken: true),
        described(new, withLEDs: withLEDs, isSpoken: true)
      ))
    return (row, hidden)
  }

  /// Under a zone that is removed, for what is written and not listed.
  static let restIsNotUsed = "The rest is as in a zone that is not used."

  private func colourFields(_ zone: Int, _ slot: Int) -> [FieldID] {
    [.hue(slot: slot), .saturation(slot: slot), .value(slot: slot)].map { .light(zone, $0) }
  }

  /// Whether the record's list shows as many colours as its count says:
  /// not when the count lies outside the list's range, where the list
  /// shows the nearest length it has. True of a list without a count.
  private func countIsSeen(of record: LEDRecord) -> Bool {
    guard let view = EffectView(record), let length = view.listLength else { return true }
    return view.listSlots.count == length
  }

  /// The parameter slot that has the length of the record's list.
  private func countSlot(of record: LEDRecord) -> Int? {
    guard let spec = EffectCatalogue.spec(record.kind), let counted = spec.counted else {
      return nil
    }
    return spec.parameters.first { $0.parameter == counted.parameter }?.slot
  }

  /// The settings and colours of a newly chosen effect, as the rows its
  /// disclosure opens: nothing on the device's side, and none counted.
  private func settings(of record: LEDRecord, zone: Int) -> [Row] {
    guard let spec = EffectCatalogue.spec(record.kind), let view = EffectView(record) else {
      return []
    }
    var rows: [Row] = []
    let listSlots = self.listSlots(of: record)
    if !listSlots.isEmpty {
      let colours = listSlots.map { record.colours[$0] }
      rows.append(
        row(
          .colours(zone: zone), LightingCopy.colourGroup(count: 2), Self.nothing, hexes(colours),
          newSwatches: colours.map(swatch), isCounted: false, said: ("", said(colours))))
    }
    for (slot, role) in spec.colours.enumerated() where record.colours.indices.contains(slot) {
      switch role {
      case .listed, .step, .part, .fixed: continue
      case .colour, .background, .start, .peak:
        rows.append(
          row(
            .colour(zone: zone, slot: slot), EffectLabels.label(role) ?? "Colour", Self.nothing,
            hex(record.colours[slot]), newSwatches: [swatch(record.colours[slot])],
            isCounted: false, said: ("", said(record.colours[slot]))))
      }
    }
    for parameter in spec.parameters where parameter.parameter != .fixed {
      guard parameter.parameter != spec.counted?.parameter,
        let label = EffectLabels.label(parameter.parameter, of: record.kind),
        let value = view[parameter.parameter]
      else { continue }
      let field = FieldID.light(zone, .parameter(slot: parameter.slot))
      rows.append(
        row(
          .detail(field), label, Self.nothing, text(.number(value), of: field), isCounted: false,
          said: ("", text(.number(value), of: field, isSpoken: true))))
    }
    for option in spec.options where option.option != .fixed {
      guard let label = EffectLabels.label(option.option, of: record.kind),
        let isOn = view.isOn(option.option)
      else { continue }
      rows.append(
        row(
          .detail(.light(zone, .option(bit: option.mask.trailingZeroBitCount))), label,
          Self.nothing, isOn ? "On" : "Off", isCounted: false))
    }
    return rows
  }

  // MARK: Colours

  private func swatch(_ colour: HSV) -> ChangeRows.Swatch {
    colour.rgb.map(ChangeRows.Swatch.colour) ?? .unknown
  }

  /// "#00B4FF"; "hue 2000" for a colour the app cannot show.
  private func hex(_ colour: HSV) -> String {
    ColourValue(colour).hex ?? "hue \(colour.hue)"
  }

  private func hexes(_ colours: [HSV]) -> String {
    colours.map(hex).joined(separator: ", ")
  }

  /// A colour as it is spoken: its three numbers as the page shows them,
  /// not a hex read digit by digit.
  private func said(_ colour: HSV) -> String {
    guard colour.rgb != nil else { return "kept as stored, hue \(colour.hue)" }
    func percent(_ byte: Int) -> Int { ColourDisplay.percent(byte: min(max(byte, 0), 255)) }
    let degrees = ColourDisplay.degrees(hue: colour.hue)
    return "hue \(degrees) \(degrees == 1 ? "degree" : "degrees"), saturation"
      + " \(percent(colour.saturation)) percent, brightness \(percent(colour.value)) percent"
  }

  /// A list as it is spoken: "2 colours: hue …; hue …".
  private func said(_ colours: [HSV]) -> String {
    "\(colours.count == 1 ? "1 colour" : "\(colours.count) colours"): "
      + colours.map(said).joined(separator: "; ")
  }

  /// The colour slots of the record's list that are in use, in order.
  private func listSlots(of record: LEDRecord) -> [Int] {
    EffectView(record)?.listSlots ?? []
  }

  private func colourRow(_ zone: Int, _ slot: Int) -> Row? {
    guard let old = record(zone, in: device), let new = record(zone, in: target),
      old.colours.indices.contains(slot), new.colours.indices.contains(slot)
    else { return nil }
    let role = EffectCatalogue.spec(new.kind).flatMap {
      $0.colours.indices.contains(slot) ? $0.colours[slot] : nil
    }
    return row(
      .colour(zone: zone, slot: slot), role.flatMap(EffectLabels.label) ?? "Colour \(slot + 1)",
      hex(old.colours[slot]), hex(new.colours[slot]), oldSwatches: [swatch(old.colours[slot])],
      newSwatches: [swatch(new.colours[slot])],
      said: (said(old.colours[slot]), said(new.colours[slot])))
  }

  /// One row "Colours" with the colours of each side, and how many there
  /// will be when that changes.
  private func listRow(_ zone: Int) -> Row? {
    guard let old = record(zone, in: device), let new = record(zone, in: target) else { return nil }
    let before = listSlots(of: old).map { old.colours[$0] }
    let after = listSlots(of: new).map { new.colours[$0] }
    let notes =
      before.count == after.count
      ? []
      : [ChangeRows.Note(text: after.count == 1 ? "1 colour" : "\(after.count) colours")]
    return row(
      .colours(zone: zone), LightingCopy.colourGroup(count: 2), hexes(before), hexes(after),
      oldSwatches: before.map(swatch), newSwatches: after.map(swatch), notes: notes,
      said: (said(before), said(after)))
  }

  // MARK: A curve

  /// "Speed follows Sensor 1: 10 at 20 °C to 100 at 70 °C", or "Off".
  private func curveText(
    _ record: LEDRecord, zone: Int, second: Bool, word: String, isSpoken: Bool = false
  ) -> String {
    let isOn = record.flags & SourceSwitch.mask(second: second) != 0
    guard isOn else { return "Off" }
    let curve = second ? record.secondCurve : record.firstCurve
    // Each output as its own field shows it: the second curve's is a byte.
    func output(_ raw: Int, _ field: LightField) -> String {
      text(.number(raw), of: .light(zone, field), isSpoken: isSpoken)
    }
    let low = output(curve.outputLow, second ? .secondOutputLow : .firstOutputLow)
    let high = output(curve.outputHigh, second ? .secondOutputHigh : .firstOutputHigh)
    let unit: String =
      switch LightSource(raw: record.source.raw) {
      case .sensor: isSpoken ? " degrees Celsius" : ShownNumber.unitSpace + "°C"
      case .flow: isSpoken ? " litres per hour" : ShownNumber.unitSpace + "l/h"
      case .none, .unknown: ""
      }
    return "\(word) follows \(FieldLabels.lightSource(record.source)): \(low) at"
      + " \(curve.inputLow)\(unit) to \(high) at \(curve.inputHigh)\(unit)"
  }

  private func curveRow(_ zone: Int, second: Bool) -> Row? {
    guard let old = record(zone, in: device), let new = record(zone, in: target) else { return nil }
    let uses = EffectCatalogue.spec(new.kind)?.curves
    let word =
      uses.flatMap { EffectLabels.word(second ? $0.1 : $0.0) }
      ?? (second ? "Second value" : "First value")
    return row(
      .followsSensor(zone: zone, second: second), word,
      curveText(old, zone: zone, second: second, word: word),
      curveText(new, zone: zone, second: second, word: word),
      said: (
        curveText(old, zone: zone, second: second, word: word, isSpoken: true),
        curveText(new, zone: zone, second: second, word: word, isSpoken: true)
      ))
  }
}

/// The two switches of a record's flags that say a curve follows the source.
enum SourceSwitch {
  static func mask(second: Bool) -> Int { second ? 0x8000 : 0x4000 }
}
