import QuadroAppCore
import QuadroKit

/// The eight rows of the Zones card and what its buttons can do, from the
/// draft. Zone n is record n; a zone above shows where two overlap.
struct ZonesModel: Equatable {
  struct Row: Equatable, Identifiable {
    /// The zone, counted from 0.
    var zone: Int
    var id: Int { zone }
    var isInUse: Bool
    /// The effect's name, "Not used" without one.
    var effect: String
    /// The zone's name; empty for a zone that is not used.
    var name: String
    /// "16–40", as stored; empty for a zone that is not used.
    var leds: String
    /// The zone's LEDs inside what a zone can reach; `nil` for a zone that
    /// is not used or has no LED.
    var range: ZoneRange?
    /// Its bar, part by part: what shows and what an upper zone covers.
    var parts: [ZoneCover.Part]
    /// It goes on past the LEDs said to be on the strip.
    var reachesPastTheStrip: Bool
    var isSelected: Bool
    var spoken: String
  }

  /// A button: whether it can be pressed.
  var rows: [Row]
  /// The selected zone, counted from 0.
  var selected: Int
  var canSetUp: Bool
  var canRemove: Bool
  var canMoveUp: Bool
  var canMoveDown: Bool
  /// Whether the selected zone's range can be moved: it is in use, has an
  /// effect the app can edit, and the draft takes edits.
  var canMoveRange: Bool
  /// Whether the draft takes an edit now.
  var takesEdits: Bool

  /// `content` is the draft's; `selected` the window's zone; `onTheStrip`
  /// how many LEDs the person says the strip has; `isEditable` whether
  /// the draft takes an edit now.
  static func make(
    content: DraftContent, selected: Int, onTheStrip: Int, isEditable: Bool
  ) -> ZonesModel {
    let records = content.config.lighting?.records ?? []
    let ranges: [ZoneRange?] = records.map { record in
      record.isInUse ? ZoneRange(of: record)?.clamped : nil
    }
    let selected = min(max(selected, 0), max(records.count - 1, 0))
    let rows = records.enumerated().map { zone, record -> Row in
      let name = content.names.name(slot: NameTable.zoneSlot(zone))
      let first = record.firstLED + 1
      let last = record.firstLED + record.ledCount
      let parts = ZoneCover.parts(of: zone, in: ranges)
      return Row(
        zone: zone, isInUse: record.isInUse, effect: EffectLabels.listed(record.kind),
        name: record.isInUse ? name : "",
        leds: record.isInUse ? LightingCopy.ledsOfARow(first: first, last: last) : "",
        range: ranges[zone], parts: parts,
        reachesPastTheStrip: record.isInUse && last > onTheStrip,
        isSelected: zone == selected,
        spoken: LightingCopy.zoneRowSpoken(
          number: zone + 1, name: name, effect: EffectLabels.listed(record.kind), first: first,
          last: last, isInUse: record.isInUse,
          shows: parts.filter { !$0.isCovered }.map { ($0.leds.lowerBound, $0.leds.upperBound) },
          coveredBy: Self.covering(zone, in: ranges).map { $0 + 1 }))
    }
    let record = records.indices.contains(selected) ? records[selected] : nil
    let inUse = record?.isInUse ?? false
    return ZonesModel(
      rows: rows, selected: selected,
      canSetUp: isEditable && record != nil && !inUse,
      canRemove: isEditable && inUse,
      canMoveUp: isEditable && record != nil && selected > 0,
      canMoveDown: isEditable && record != nil && selected < records.count - 1,
      canMoveRange: isEditable && inUse && (record?.kind.isEditable ?? false)
        && ranges[selected] != nil,
      takesEdits: isEditable)
  }

  /// The zones above `zone` that have LEDs it has too, counted from 0.
  static func covering(_ zone: Int, in ranges: [ZoneRange?]) -> [Int] {
    guard ranges.indices.contains(zone), let range = ranges[zone] else { return [] }
    return ranges[..<zone].enumerated().compactMap { index, upper in
      guard let upper, upper.first <= range.last, range.first <= upper.last else { return nil }
      return index
    }
  }
}

/// What the buttons of the Zones card do, and the menu's items after them:
/// each is one step of the draft, after what was typed and not entered.
/// Nothing is sent.
///
/// What was done is said once to assistive technology, through `announce`
/// (`UIEnvironment.announce`), and only when the draft took it.
@MainActor enum ZoneActions {
  enum Direction { case up, down }
  typealias Announce = @MainActor (String) -> Void

  static func select(_ zone: Int, of device: DeviceModel, in window: WindowState) {
    var selection = window.lightingSelection(of: device.id)
    guard selection.zone != zone else { return }
    window.commitPendingEdit()
    selection.zone = zone
    window.setLightingSelection(selection, of: device.id)
  }

  static func setUp(_ device: DeviceModel, in window: WindowState, saying announce: Announce) {
    let zone = window.lightingSelection(of: device.id).zone
    let done = edit(device, in: window) { draft, zone throws(EditRejection) in
      try draft.setUpZone(zone)
    }
    guard done == true, let record = device.draft.content?.config.lighting?.records[zone]
    else { return }
    announce(
      LightingCopy.zoneSetUpSpoken(number: zone + 1, effect: EffectLabels.name(record.kind)))
  }

  static func remove(_ device: DeviceModel, in window: WindowState, saying announce: Announce) {
    let zone = window.lightingSelection(of: device.id).zone
    let done = edit(device, in: window) { draft, zone throws(EditRejection) in
      try draft.removeZone(zone)
    }
    if done == true { announce(LightingCopy.zoneRemovedSpoken(number: zone + 1)) }
  }

  /// Exchanges the selected zone with the one above or below. The
  /// selection goes with the zone.
  static func move(
    _ direction: Direction, _ device: DeviceModel, in window: WindowState,
    saying announce: Announce
  ) {
    let zone = window.lightingSelection(of: device.id).zone
    let other = direction == .up ? zone - 1 : zone + 1
    guard (0..<Lighting.recordCount).contains(other) else { return }
    let moved = edit(device, in: window) { draft, zone throws(EditRejection) in
      try draft.moveZone(zone, to: other)
    }
    // The selection goes with the zone whenever the move was taken, also
    // of two zones that are alike; it is said only when the draft changed.
    guard let changed = moved else { return }
    select(other, of: device, in: window)
    if changed { announce(LightingCopy.zoneMovedSpoken(from: zone + 1, to: other + 1)) }
  }

  /// Where the zone at `zone` of `before` stands in `after`, when the two
  /// differ by two zones that changed places with their names: the other
  /// place. `zone` for every other difference.
  nonisolated static func place(
    of zone: Int, from before: DraftContent?, to after: DraftContent?
  ) -> Int {
    guard let before, let after, let old = before.config.lighting?.records,
      let new = after.config.lighting?.records, old.count == new.count
    else { return zone }
    func name(_ content: DraftContent, _ index: Int) -> String {
      content.names.name(slot: NameTable.zoneSlot(index))
    }
    let changed = old.indices.filter {
      old[$0] != new[$0] || name(before, $0) != name(after, $0)
    }
    guard changed.count == 2, changed.contains(zone) else { return zone }
    let other = changed[0] == zone ? changed[1] : changed[0]
    guard old[zone] == new[other], old[other] == new[zone],
      name(before, zone) == name(after, other), name(before, other) == name(after, zone)
    else { return zone }
    return other
  }

  /// Revert to Device: the draft is the device's again, and the selection
  /// goes back with a zone the draft had moved.
  static func revert(_ device: DeviceModel, in window: WindowState) {
    let before = device.draft.content
    device.revert()
    follow(from: before, to: device.draft.content, device, in: window)
  }

  /// After Undo or Redo: the selection goes with its zone when the step
  /// exchanged it with another, as it does when the zone is moved.
  static func follow(
    from before: DraftContent?, to after: DraftContent?, _ device: DeviceModel,
    in window: WindowState
  ) {
    var selection = window.lightingSelection(of: device.id)
    let place = place(of: selection.zone, from: before, to: after)
    guard place != selection.zone else { return }
    selection.zone = place
    window.setLightingSelection(selection, of: device.id)
  }

  /// Whether the edit changed the draft; `nil` when it was refused. A
  /// refusal with a sentence is said in the page's row.
  @discardableResult private static func edit(
    _ device: DeviceModel, in window: WindowState,
    _ body: (Draft, Int) throws(EditRejection) -> Void
  ) -> Bool? {
    window.commitPendingEdit()
    let zone = window.lightingSelection(of: device.id).zone
    let before = device.draft.content
    do {
      try body(device.draft, zone)
      return device.draft.content != before
    } catch .carriedWhole(let carried) {
      window.notice = .refused(EditCopy.notMoved(zone: carried))
    } catch {
      // A draft that takes no edit now: its buttons are disabled, and a
      // press that still arrives changes nothing.
    }
    return nil
  }
}

/// A zone's range under the pointer or the arrow keys: every move goes
/// into the draft as it is made, and one drag or one run of keys is one
/// step to undo. Nothing is sent.
@MainActor struct LaneEditing {
  private(set) var zone: Int
  private(set) var grip: RangeGrip
  /// The range the drag began with.
  private(set) var start: ZoneRange?
  /// What the draft held when the drag began: a record can hold a range
  /// no edit would store, and Escape gives that record back as it was.
  private var before: DraftContent?
  /// The line the last move snapped to, for the lanes to draw.
  private(set) var snappedEdge: Int?
  /// The drag has changed the draft since the press: it has a step.
  private var hasMoved = false

  init(zone: Int, grip: RangeGrip = .zone) {
    self.zone = zone
    self.grip = grip
  }

  var isDragging: Bool { start != nil }

  /// The zone's range in the draft, inside what a zone can reach.
  static func range(of zone: Int, in draft: Draft) -> ZoneRange? {
    guard let records = draft.content?.config.lighting?.records, records.indices.contains(zone),
      records[zone].isInUse
    else { return nil }
    return ZoneRange(of: records[zone])?.clamped
  }

  /// The ranges of the other zones in use, for snapping.
  static func others(than zone: Int, in draft: Draft) -> [ZoneRange] {
    (draft.content?.config.lighting?.records ?? []).enumerated().compactMap { index, record in
      index != zone && record.isInUse ? ZoneRange(of: record)?.clamped : nil
    }
  }

  /// Space: what the arrow keys move next. It ends the run of keys.
  mutating func switchGrip(in draft: Draft) {
    draft.endCoalescing()
    grip = grip.next
  }

  // MARK: Keys

  /// ← and →: by one LED, by ten with Shift.
  func step(by leds: Int, in draft: Draft) {
    guard let range = Self.range(of: zone, in: draft) else { return }
    store(RangeEdit.moved(range, grip, by: leds), in: draft)
  }

  /// Home and End.
  func jump(toStart: Bool, in draft: Draft) {
    guard let range = Self.range(of: zone, in: draft) else { return }
    store(toStart ? RangeEdit.atStart(range, grip) : RangeEdit.atEnd(range, grip), in: draft)
  }

  /// The keys were let go of, or the lanes lost the keyboard: the run is
  /// one step.
  func endKeys(in draft: Draft) {
    draft.endCoalescing()
  }

  // MARK: Pointer

  /// A press on the bar or a handle of the selected zone. Nothing moves
  /// until the pointer has gone far enough to be a drag.
  mutating func begin(_ grip: RangeGrip, in draft: Draft) {
    draft.endCoalescing()
    self.grip = grip
    start = Self.range(of: zone, in: draft)
    before = draft.content
    snappedEdge = nil
    hasMoved = false
  }

  /// The pointer is `points` from where it was pressed. `snaps` is off
  /// while Option is held.
  mutating func drag(by points: Double, on axis: LEDAxis, snaps: Bool, in draft: Draft) {
    guard let start else { return }
    let moved = RangeEdit.dragged(
      start, grip, by: points, on: axis, others: Self.others(than: zone, in: draft), snaps: snaps)
    snappedEdge = moved.snappedEdge
    let held = draft.content
    store(moved.range, in: draft)
    if draft.content != held { hasMoved = true }
  }

  /// The pointer was let go of: the drag is one step.
  mutating func end(in draft: Draft) {
    draft.endCoalescing()
    start = nil
    before = nil
    snappedEdge = nil
    hasMoved = false
  }

  /// Escape during a drag: the record is what it was, its own first LED
  /// and count, and the drag leaves no step to undo or to redo. The drag's
  /// moves are one step, and that step is taken back and forgotten.
  ///
  /// Only the drag's own step: Undo or Redo while the pointer is held
  /// makes another step the newest, and Escape then takes nothing back. A
  /// press that never moved has no step, whatever was redone under it.
  mutating func cancel(in draft: Draft) {
    draft.endCoalescing()
    if start != nil, hasMoved, let before, draft.content != before,
      Self.newestStepIsTheDrags(zone, in: draft)
    {
      draft.discardLastStep()
    }
    end(in: draft)
  }

  /// Whether the draft's newest step is the move of `zone` that a drag
  /// made: it is a step of that zone's LEDs, and nothing was undone since,
  /// for a move leaves nothing to redo.
  static func newestStepIsTheDrags(_ zone: Int, in draft: Draft) -> Bool {
    draft.undoLabel == .ledRange(zone: zone) && !draft.canRedo
  }

  private func store(_ range: ZoneRange, in draft: Draft) {
    // A draft that takes no edit now leaves the range as it is.
    try? draft.setRange(
      zone: zone, first: range.stored.firstLED, count: range.stored.ledCount, coalescing: true)
  }
}
