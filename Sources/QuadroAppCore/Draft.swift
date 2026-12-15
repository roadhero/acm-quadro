import Foundation
import Observation
import QuadroKit

/// Why an edit was refused. The draft is as it was before the call.
public enum EditRejection: Error, Equatable, Sendable {
  /// Nothing has been read from a device yet.
  case noDevice
  /// A write is running.
  case locked
  /// The value is not of the field's kind, or the device has no such field.
  case wrongKind
  /// A mirrored setup field of a follower: it is edited on the leader, `fan`.
  case followsLeader(fan: Int)
  /// A whole-config edit left the config with other counts of fans, sensor
  /// offsets or curve points than a device has.
  case wrongShape
  /// A zone whose effect has no name here, or needs a computer: it is kept
  /// as stored, and only its name, its place and its replacement are
  /// edits. Also an effect or a source that cannot be chosen.
  case notEditable
  /// A zone the app cannot name is carried whole, and it was to be moved
  /// to a place where the device holds another output or other flag bits
  /// without a field: the move would change them with nothing to show it.
  /// `zone` is where the record is.
  case carriedWhole(zone: Int)
  case name(NameError)
  case parse(ParseRejection)
}

/// What an undo step did, for the Edit menu.
public enum EditLabel: Equatable, Sendable {
  case field(FieldID)
  case autoSetup(fan: Int)
  case applyPreset(fan: Int, name: String)
  case speed(fan: Int)
  case revert
  /// Both values of one curve point, set together (`Draft.setCurvePoint`).
  case curvePoint(fan: Int, point: Int)
  /// The three parts of one colour of a zone, set together (`Draft.setColour`).
  case colour(zone: Int, slot: Int)
  /// A zone's first LED and its count, set together (`Draft.setRange`).
  case ledRange(zone: Int)
  /// A zone given another effect, with that effect's initial settings.
  case chooseEffect(zone: Int)
  case setUpZone(zone: Int)
  case removeZone(zone: Int)
  /// Two zones exchanged, with their names.
  case moveZone(zone: Int)
  /// The whole lighting and the zone names taken from a lighting preset.
  case applyLightPreset(name: String)
}

/// The editable copy of one device's settings: what the device held at the
/// last read, what the person has made of it, and the way back.
///
/// `changes` and `issues` are recomputed in the same call as every change of
/// `content`, so an observer never sees one without the others.
@MainActor @Observable public final class Draft {
  /// One step of the undo or redo stack: the content to go back to.
  private struct Step {
    var label: EditLabel
    var content: DraftContent
  }

  /// What a run of coalescing edits is of. A point run never shares a key
  /// with a run of one of the point's two fields.
  private enum Run: Equatable {
    case field(FieldID)
    case curvePoint(fan: Int, point: Int)
    case colour(zone: Int, slot: Int)
    case ledRange(zone: Int)
  }

  /// Well above the edits of a session; a step is about 1 kB.
  private static let undoDepth = 1000

  /// What the device held at the last read.
  public private(set) var device: DraftContent?
  public private(set) var content: DraftContent?
  /// The fields of `content` that differ from `device`, in `FieldID.all` order.
  public private(set) var changes: [FieldChange] = []
  public private(set) var issues: [DraftIssue] = []
  /// While set, the draft refuses every edit, undo, redo and revert.
  public internal(set) var isLocked = false

  private var undoSteps: [Step] = []
  private var redoSteps: [Step] = []
  /// The run of coalescing edits that made the top undo step, while that
  /// run can still grow. A lock does not end it: an edit refused as
  /// `.locked` leaves it open, and so does any other refused edit.
  private var openRun: Run?
  private var status: StatusReport?

  public init() {}

  public var isDirty: Bool {
    guard let device, let content else { return false }
    return content != device
  }

  public var hasBlocks: Bool { issues.contains { $0.severity == .block } }
  public var canUndo: Bool { !undoSteps.isEmpty }
  public var canRedo: Bool { !redoSteps.isEmpty }
  public var undoLabel: EditLabel? { undoSteps.last?.label }
  public var redoLabel: EditLabel? { redoSteps.last?.label }

  // MARK: - Reading

  /// `nil` before the first read, and for a field the device does not have.
  public func value(of field: FieldID) -> FieldValue? {
    content?.value(of: field)
  }

  /// What a text field shows: a number in its format, or a name. `nil` for a
  /// mode, a source and a flag.
  public func text(for field: FieldID, locale: Locale) -> String? {
    switch value(of: field) {
    case .number(let raw): content?.format(of: field)?.string(raw, locale: locale)
    case .text(let name): name
    default: nil
    }
  }

  /// The issues to show at `field`. One of them can be about another fan
  /// than the field's: a follower's issue is shown at its leader's field
  /// (`DraftIssue.fields`), and its `fan` is the follower.
  public func issues(for field: FieldID) -> [DraftIssue] {
    issues.filter { $0.fields.contains(field) }
  }

  public func issues(forFan fan: Int) -> [DraftIssue] {
    issues.filter { $0.fan == fan }
  }

  /// The changed fields of one fan, its name included.
  public func changeCount(fan: Int) -> Int {
    changes.count { change in
      if case .fan(fan, _) = change.field { true } else { false }
    }
  }

  /// The changed sensor offsets and sensor names.
  public var sensorChangeCount: Int {
    changes.count { change in
      switch change.field {
      case .sensorOffset, .sensorName: true
      case .fan, .strip, .light: false
      }
    }
  }

  /// The changed settings of the strip and of the zones, their names included.
  public var lightingChangeCount: Int {
    changes.count { change in
      switch change.field {
      case .strip, .light: true
      case .fan, .sensorOffset, .sensorName: false
      }
    }
  }

  /// Whether the field is a follower's mirrored setup field, which `set` refuses.
  public func isReadOnly(_ field: FieldID) -> Bool {
    guard let content else { return false }
    return Self.leaderMirrored(into: field, in: content) != nil
  }

  /// The fans whose own controller reads the sensor: target temperature or
  /// curve mode with that source. Their followers are not listed.
  public func fansUsing(sensor: Int) -> [Int] {
    guard let config = content?.config else { return [] }
    return config.fans.indices.filter { fan in
      let controller = config.fans[fan].controller
      let usesSource = controller.mode == .targetTemperature || controller.mode == .curve
      return usesSource && controller.source == .sensor(sensor)
    }
  }

  // MARK: - Editing

  /// Stores a value. With `coalescing`, consecutive calls for one field are
  /// a single undo step: a drag, or a run of arrow-key nudges. A value equal
  /// to the stored one is not an edit and adds no undo step. An effect is
  /// never stored alone: setting one is `chooseEffect`, and setting none is
  /// `removeZone`.
  public func set(
    _ value: FieldValue, for field: FieldID, coalescing: Bool = false
  ) throws(EditRejection) {
    var edited = try editable()
    if let leader = Self.leaderMirrored(into: field, in: edited) {
      throw .followsLeader(fan: leader)
    }
    try Self.checkEditable(field, value, in: edited)
    if case .light(let zone, .effect) = field, case .effect(let kind) = value {
      guard edited.value(of: field) != value else { return }
      if kind == .none { try removeZone(zone) } else { try chooseEffect(zone: zone, kind) }
      return
    }
    try edited.store(value, in: field)
    record(edited, label: .field(field), run: coalescing ? .field(field) : nil)
  }

  /// Stores both values of one curve point as one edit. With `coalescing`,
  /// consecutive calls for the same fan and point are a single undo step,
  /// whichever of the two values changes: a drag, or a run of arrow-key
  /// nudges in both directions. A run of edits of one of the point's fields
  /// (`set`) is not part of it. A value outside its field's raw range, or a
  /// fan or point the device does not have, throws and changes neither value.
  public func setCurvePoint(
    fan: Int, point: Int, temperature: Int, output: Int, coalescing: Bool = false
  ) throws(EditRejection) {
    var edited = try editable()
    try edited.store(.number(temperature), in: .fan(fan, .curveTemperature(point: point)))
    try edited.store(.number(output), in: .fan(fan, .curveOutput(point: point)))
    record(
      edited, label: .curvePoint(fan: fan, point: point),
      run: coalescing ? .curvePoint(fan: fan, point: point) : nil)
  }

  /// Stores the three parts of one colour of a zone as one edit. With
  /// `coalescing`, consecutive calls for the same zone and slot are a single
  /// undo step: a drag. A part equal to the stored one is left as it is, so
  /// changing the saturation alone keeps the stored hue. A part outside its
  /// range, or a zone or slot the device does not have, throws and changes
  /// nothing.
  public func setColour(
    zone: Int, slot: Int, _ colour: HSV, coalescing: Bool = false
  ) throws(EditRejection) {
    var edited = try editable()
    try Self.checkEditable(.light(zone, .hue(slot: slot)), nil, in: edited)
    // A part that is not changed is not stored again: a stored hue outside
    // the turn stays while the saturation beside it is edited.
    let parts: [(FieldID, Int)] = [
      (.light(zone, .hue(slot: slot)), colour.hue),
      (.light(zone, .saturation(slot: slot)), colour.saturation),
      (.light(zone, .value(slot: slot)), colour.value),
    ]
    for (field, number) in parts {
      guard let stored = edited.value(of: field) else { throw .wrongKind }
      if stored != .number(number) { try edited.store(.number(number), in: field) }
    }
    record(
      edited, label: .colour(zone: zone, slot: slot),
      run: coalescing ? .colour(zone: zone, slot: slot) : nil)
  }

  /// Stores a zone's first LED, counted from 0, and its number of LEDs as
  /// one edit. With `coalescing`, consecutive calls for the same zone are a
  /// single undo step: a drag, or a run of arrow keys. A run that starts
  /// before the first LED, has no LED or ends past the last one throws and
  /// changes nothing.
  public func setRange(
    zone: Int, first: Int, count: Int, coalescing: Bool = false
  ) throws(EditRejection) {
    var edited = try editable()
    try Self.checkEditable(.light(zone, .firstLED), nil, in: edited)
    try edited.store(.number(first), in: .light(zone, .firstLED))
    try edited.store(.number(count), in: .light(zone, .ledCount))
    let most = Lighting.ledLimit - first
    guard count <= most else { throw .parse(.aboveField(maximum: most)) }
    record(edited, label: .ledRange(zone: zone), run: coalescing ? .ledRange(zone: zone) : nil)
  }

  /// Stores what was typed into a field: a number in the field's format, or
  /// a name. Text that, trimmed, is exactly what the field shows
  /// (`text(for:locale:)`) is not an edit: nothing changes, nothing is
  /// refused. So a value the display rounds is never rewritten by leaving
  /// its field, and retyping the shown text does not round it either: 19.89
  /// is shown as "20", and "20" typed over it leaves 19.89, since that
  /// cannot be told from a field left alone. Any other text is parsed and
  /// stored, also when it is shown the same afterwards.
  public func commit(text: String, for field: FieldID, locale: Locale) throws(EditRejection) {
    let current = try editable()
    guard let shown = self.text(for: field, locale: locale) else { throw .wrongKind }
    guard text.trimmingCharacters(in: .whitespacesAndNewlines) != shown else { return }
    guard let format = current.format(of: field) else {
      try set(.text(text), for: field)
      return
    }
    if let leader = Self.leaderMirrored(into: field, in: current) {
      throw .followsLeader(fan: leader)
    }
    let parsed: Int
    do {
      parsed = try format.parse(text, locale: locale)
    } catch {
      throw .parse(error)
    }
    try set(.number(parsed), for: field)
  }

  /// Changes the config as a whole, as one undo step: auto setup, a fan
  /// preset, a controller speed. A `body` that changes nothing adds no step.
  /// The mirrored setup of every fan that follows another once `body` has
  /// run is its leader's, whatever `body` made of it; a fan that `body`
  /// took out of following keeps what `body` gave it. A `body` that leaves
  /// the config with another count of fans, sensor offsets or curve points
  /// than a device has is refused: such a config has fields no `FieldID`
  /// names, or lacks some, and cannot be encoded.
  public func edit(
    _ label: EditLabel, _ body: (inout QuadroConfig) -> Void
  ) throws(EditRejection) {
    let current = try editable()
    var edited = current
    body(&edited.config)
    guard Self.hasDeviceShape(edited.config) else { throw .wrongShape }
    if edited != current { edited.config.syncFollowers() }
    record(edited, label: label, run: nil)
  }

  /// Changes the lighting as a whole, with the eight zone names, as one
  /// undo step: an effect chosen, a zone set up, removed or moved, a
  /// lighting preset. A `body` that changes nothing adds no step. One that
  /// leaves another count of zones, parameters, colours or names than a
  /// device has is refused, and so is a changed name the table cannot hold;
  /// a name `body` leaves alone is not set again, so its stored bytes stay.
  /// What no field shows of a record, its output and its flag bits without
  /// a field, belongs to the record's place: it is the device's as last
  /// read, whatever `body` puts there (`holdingWhatHasNoField`).
  public func editLighting(
    _ label: EditLabel, _ body: (inout Lighting, inout [String]) -> Void
  ) throws(EditRejection) {
    var edited = try editable()
    guard var lighting = edited.config.lighting else { throw .wrongShape }
    let stored = FieldID.zones.map { edited.names.name(slot: NameTable.zoneSlot($0)) }
    var names = stored
    body(&lighting, &names)
    guard names.count == FieldID.zones.count else { throw .wrongShape }
    edited.config.lighting = lighting
    guard Self.hasDeviceShape(edited.config) else { throw .wrongShape }
    if let device { edited = edited.holdingWhatHasNoField(of: device) }
    for (zone, name) in names.enumerated() where name != stored[zone] {
      do {
        try edited.names.setName(name, slot: NameTable.zoneSlot(zone))
      } catch {
        throw .name(error)
      }
    }
    record(edited, label: label, run: nil)
  }

  /// Gives a zone another effect with that effect's initial settings. The
  /// zone keeps its name and its LEDs and nothing else: a record is never
  /// part one effect and part another. Only an effect that runs with no
  /// computer can be chosen.
  public func chooseEffect(zone: Int, _ kind: EffectKind) throws(EditRejection) {
    guard FieldID.zones.contains(zone) else { throw .wrongKind }
    guard let spec = EffectCatalogue.spec(kind) else { throw .notEditable }
    try editLighting(.chooseEffect(zone: zone)) { lighting, _ in
      lighting.records[zone] = spec.initialRecord(keeping: lighting.records[zone])
    }
  }

  /// Gives a zone that is not used a rotating rainbow on the first run of
  /// up to 15 LEDs that no zone covers, or on LEDs 1 to 15 when every LED
  /// is covered. A zone in use is left alone.
  public func setUpZone(_ zone: Int) throws(EditRejection) {
    guard FieldID.zones.contains(zone) else { throw .wrongKind }
    guard let rainbow = EffectCatalogue.spec(.rotatingRainbow) else { throw .notEditable }
    try editLighting(.setUpZone(zone: zone)) { lighting, _ in
      guard !lighting.records[zone].isInUse else { return }
      let run = Self.firstFreeRun(in: lighting)
      var record = lighting.records[zone]
      record.firstLED = run.lowerBound
      record.ledCount = run.count
      lighting.records[zone] = rainbow.initialRecord(keeping: record)
    }
  }

  /// Makes a zone "not used": first LED 0, one LED, no effect, no source,
  /// smoothing 10 and 15, both curves from 0 to 100. Whatever else the
  /// record holds stays.
  public func removeZone(_ zone: Int) throws(EditRejection) {
    guard FieldID.zones.contains(zone) else { throw .wrongKind }
    try editLighting(.removeZone(zone: zone)) { lighting, _ in
      lighting.records[zone] = lighting.records[zone].notUsed()
    }
  }

  /// Exchanges two zones: their records and their names. A record the app
  /// cannot name is carried whole, so it is not moved to a place where the
  /// device holds other bytes where no field shows; it can be removed or
  /// given an effect there.
  public func moveZone(_ zone: Int, to other: Int) throws(EditRejection) {
    guard FieldID.zones.contains(zone), FieldID.zones.contains(other) else { throw .wrongKind }
    let current = try editable()
    if let records = current.config.lighting?.records, let held = device?.config.lighting?.records,
      records.count == held.count, records.indices.contains(max(zone, other))
    {
      for (from, to) in [(zone, other), (other, zone)] where from != to {
        if !records[from].isNamed, !records[from].holdsWhatHasNoField(of: held[to]) {
          throw .carriedWhole(zone: from)
        }
      }
    }
    try editLighting(.moveZone(zone: zone)) { lighting, names in
      lighting.records.swapAt(zone, other)
      names.swapAt(zone, other)
    }
  }

  /// Gives the draft the lighting and the zone names of `preset`, as one
  /// undo step. What no field shows stays the device's, as in every edit of
  /// the lighting. A preset whose bytes are not a lighting's, or that has
  /// not eight names, is refused, and so is a name the table cannot hold.
  public func applyLightPreset(_ preset: LightPreset) throws(EditRejection) {
    guard let lighting = preset.lighting, preset.zoneNames.count == FieldID.zones.count else {
      throw .wrongShape
    }
    try editLighting(.applyLightPreset(name: preset.name)) { current, names in
      current = lighting
      names = preset.zoneNames
    }
  }

  /// Ends the current run of coalescing edits, so the next one starts a new
  /// undo step: called when a drag ends or an arrow key is released.
  public func endCoalescing() {
    openRun = nil
  }

  public func undo() {
    guard !isLocked, let current = content, let step = undoSteps.popLast() else { return }
    redoSteps.append(Step(label: step.label, content: current))
    openRun = nil
    content = step.content
    refresh()
  }

  /// Takes back the newest step and forgets it: Redo does not bring it
  /// back. For an edit in progress that is given up, a drag that Escape
  /// cancels.
  public func discardLastStep() {
    guard !isLocked, content != nil, let step = undoSteps.popLast() else { return }
    openRun = nil
    content = step.content
    refresh()
  }

  public func redo() {
    guard !isLocked, let current = content, let step = redoSteps.popLast() else { return }
    undoSteps.append(Step(label: step.label, content: current))
    openRun = nil
    content = step.content
    refresh()
  }

  /// Back to what the device holds, as one undoable step.
  public func revert() {
    guard !isLocked, let device, let current = content, current != device else { return }
    pushUndo(Step(label: .revert, content: current))
    redoSteps = []
    openRun = nil
    content = device
    refresh()
  }

  // MARK: - For DeviceModel

  /// Takes a fresh read of the device. Discarding (after a write or a
  /// restore) empties both stacks, and so does a read that differs from
  /// the one before it: a step holds the whole content of its time, and
  /// going back to it would make every setting the device has changed
  /// since an edit that writes the old value back. A read equal to the one
  /// before keeps them. A draft with edits that is not discarded
  /// keeps its content whole, so `changes` lists every difference from the
  /// new read. Any other draft follows the device, unless `intended` is
  /// given: what the device was sent while a save of it is unconfirmed.
  /// The draft then shows that, so settings the device has lost with its
  /// power are still a change to write. Followers are not synced: the
  /// device is shown as read.
  func rebase(
    onto device: DraftContent, discardingEdits: Bool, intended: DraftContent? = nil
  ) {
    let keepsContent = !discardingEdits && isDirty
    let isAnotherRead = self.device != nil && self.device != device
    // A kept draft holds its own lighting edits; lighting nobody edited
    // follows the device, so that a write cannot put older lighting back.
    if keepsContent, let read = self.device, let kept = content {
      content = kept.followingUneditedLighting(readAs: read, of: device)
    }
    self.device = device
    openRun = nil
    if discardingEdits || isAnotherRead {
      undoSteps = []
      redoSteps = []
    }
    if !keepsContent { content = intended ?? device }
    // Whatever the draft now holds, a kept edit or a content it was given,
    // what no field shows of a zone is the device's as just read.
    content = content?.holdingWhatHasNoField(of: device)
    refresh()
  }

  /// The latest status report, which decides whether a source is connected.
  func setStatus(_ status: StatusReport?) {
    guard status != self.status else { return }
    self.status = status
    refresh()
  }

  // MARK: - Private

  private func editable() throws(EditRejection) -> DraftContent {
    guard !isLocked else { throw .locked }
    guard let content else { throw .noDevice }
    return content
  }

  /// Refuses an edit of a field of a zone whose effect has no name here or
  /// needs a computer, but its name; and a value that cannot be chosen: such
  /// an effect, or a source without a name. `value` is `nil` for an edit
  /// that stores only numbers.
  private static func checkEditable(
    _ field: FieldID, _ value: FieldValue?, in content: DraftContent
  ) throws(EditRejection) {
    guard case .light(let zone, let lightField) = field, lightField != .name,
      let records = content.config.lighting?.records, records.indices.contains(zone)
    else { return }
    let kind = records[zone].kind
    guard kind == .none || kind.isEditable else { throw .notEditable }
    switch value {
    case .effect(let chosen):
      guard chosen == .none || chosen.isEditable else { throw .notEditable }
    case .lightSource(let source):
      if case .unknown = LightSource(raw: source.raw) { throw .notEditable }
    case .number, .flag, .mode, .source, .text, nil:
      break
    }
  }

  /// The first run of up to 15 LEDs that no zone in use covers; LEDs 0 to
  /// 14 when every LED is covered.
  private static func firstFreeRun(in lighting: Lighting) -> Range<Int> {
    let length = 15
    var covered = [Bool](repeating: false, count: Lighting.ledLimit)
    for record in lighting.records where record.isInUse && record.ledCount > 0 {
      let first = max(0, record.firstLED)
      let end = min(Lighting.ledLimit, record.firstLED + record.ledCount)
      if first < end { for led in first..<end { covered[led] = true } }
    }
    guard let first = covered.firstIndex(of: false) else { return 0..<length }
    var end = first
    while end < covered.count, end - first < length, !covered[end] { end += 1 }
    return first..<end
  }

  /// Whether `config` has a device's four fans, four sensor offsets and
  /// sixteen points in every curve.
  private static func hasDeviceShape(_ config: QuadroConfig) -> Bool {
    let channels = FieldID.channels.count
    let points = FanField.curvePoints.count
    let hasLightingShape =
      config.lighting.map { lighting in
        lighting.records.count == Lighting.recordCount
          && lighting.records.allSatisfy {
            $0.parameters.count == LEDRecord.parameterCount
              && $0.colours.count == LEDRecord.colourCount
          }
      } ?? true
    return hasLightingShape && config.fans.count == channels
      && config.sensorOffsets.count == channels
      && config.fans.allSatisfy { fan in
        fan.controller.curve.temperatures.count == points
          && fan.controller.curve.outputs.count == points
      }
  }

  /// The leader whose value `field` mirrors; `nil` when `field` can be edited.
  private static func leaderMirrored(into field: FieldID, in content: DraftContent) -> Int? {
    guard case .fan(let fan, let fanField) = field, FanField.mirrored.contains(fanField) else {
      return nil
    }
    return content.leader(of: fan)
  }

  /// Whether going from `old` to `new` calls for a follower sync: a fan
  /// changed mode, or a fan that has followers changed a mirrored field.
  private static func needsFollowerSync(from old: DraftContent, to new: DraftContent) -> Bool {
    let fans = new.config.fans
    guard old.config.fans.count == fans.count else { return true }
    for fan in fans.indices {
      let before = old.config.fans[fan]
      if before.controller.mode != fans[fan].controller.mode { return true }
      var mirrored = before.setup
      mirrored.fallbackPower = fans[fan].setup.fallbackPower
      if mirrored != fans[fan].setup, fans.indices.contains(where: { new.leader(of: $0) == fan }) {
        return true
      }
    }
    return false
  }

  /// Makes `edited` the content, as a new undo step or as part of the open
  /// run `run`. Content equal to the current one changes nothing.
  private func record(_ edited: DraftContent, label: EditLabel, run: Run?) {
    guard let current = content else { return }
    var edited = edited
    if Self.needsFollowerSync(from: current, to: edited) { edited.config.syncFollowers() }

    let continuesRun = run != nil && run == openRun
    if !continuesRun { openRun = nil }
    guard edited != current else { return }

    if continuesRun {
      // Back where the run began: the run has changed nothing, so its step goes.
      if edited == undoSteps.last?.content {
        undoSteps.removeLast()
        openRun = nil
      }
    } else {
      pushUndo(Step(label: label, content: current))
      openRun = run
    }
    redoSteps = []
    content = edited
    refresh()
  }

  private func pushUndo(_ step: Step) {
    undoSteps.append(step)
    if undoSteps.count > Self.undoDepth { undoSteps.removeFirst() }
  }

  private func refresh() {
    guard let device, let content else {
      changes = []
      issues = []
      return
    }
    changes = DraftDiff.changes(from: device, to: content)
    issues = DraftIssues.check(content, status: status, device: device)
  }
}
