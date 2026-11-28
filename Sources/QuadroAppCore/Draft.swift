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
    case .number(let raw): field.format?.string(raw, locale: locale)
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
      case .fan: false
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
  /// to the stored one is not an edit and adds no undo step.
  public func set(
    _ value: FieldValue, for field: FieldID, coalescing: Bool = false
  ) throws(EditRejection) {
    var edited = try editable()
    if let leader = Self.leaderMirrored(into: field, in: edited) {
      throw .followsLeader(fan: leader)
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
    guard let format = field.format else {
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
    self.device = device
    openRun = nil
    if discardingEdits || isAnotherRead {
      undoSteps = []
      redoSteps = []
    }
    if !keepsContent { content = intended ?? device }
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

  /// Whether `config` has a device's four fans, four sensor offsets and
  /// sixteen points in every curve.
  private static func hasDeviceShape(_ config: QuadroConfig) -> Bool {
    let channels = FieldID.channels.count
    let points = FanField.curvePoints.count
    return config.fans.count == channels && config.sensorOffsets.count == channels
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
    issues = DraftIssues.check(content, status: status)
  }
}
