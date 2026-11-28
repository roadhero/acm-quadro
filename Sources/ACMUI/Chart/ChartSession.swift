import CoreGraphics
import QuadroAppCore
import QuadroKit

// MARK: - Session

/// The point a drag or a run of nudges is moving, and the neighbour it is
/// held at.
struct ChartMove: Equatable, Sendable {
  var point: Int
  var stoppedAt: Int?
}

/// One drag or one run of nudges on one point of one fan of one draft: a
/// single undo step, which Escape takes back for as long as the session
/// lasts.
///
/// A session belongs to the fan and the draft it began on and writes to
/// no other. It also ends, writing nothing, once its point no longer holds
/// what the session last stored there: an undo, a revert or a fresh read
/// has taken the move away, and Escape must not put any of it back.
@MainActor struct ChartSession {
  enum Kind: Equatable, Sendable { case drag, nudge }

  private struct Run {
    var kind: Kind
    var fan: Int
    var point: Int
    /// What the point held when the session began: what Escape returns to.
    var start: (temperature: Int, output: Int)
    /// What the session last stored, or found, in the point.
    var last: (temperature: Int, output: Int)
    /// Where the pointer has carried the point, never clamped, so a point
    /// held at a neighbour leaves it only when the pointer is back.
    var free: (temperature: Double, output: Double)
    var range: ClosedRange<Int>
    var stoppedAt: Int?
  }

  private var run: Run?
  /// The draft the session began on. Weak: a session never keeps a
  /// device's draft alive.
  private weak var draft: Draft?

  var isActive: Bool { run != nil }
  var kind: Kind? { run?.kind }
  var point: Int? { run?.point }
  /// The temperatures the plot showed when the session began. The axis
  /// stays on them until the session ends, so the point does not move
  /// under the pointer.
  var frozenRange: ClosedRange<Int>? { run?.range }
  var stoppedAt: Int? { run?.stoppedAt }
  var move: ChartMove? { run.map { ChartMove(point: $0.point, stoppedAt: $0.stoppedAt) } }

  /// Starts a session on `point` of `fan`'s curve in `draft`, as the draft
  /// holds it now. A point the curve does not have starts none.
  mutating func begin(
    point: Int, range: ClosedRange<Int>, kind: Kind, fan: Int, draft: Draft
  ) {
    guard let curve = Self.curve(of: fan, in: draft, holding: point) else { return }
    let start = (temperature: curve.temperatures[point], output: curve.outputs[point])
    run = Run(
      kind: kind, fan: fan, point: point, start: start, last: start,
      free: (Double(start.temperature), Double(start.output)), range: range, stoppedAt: nil)
    self.draft = draft
  }

  /// Whether the session is `fan`'s in `draft` and its point still holds
  /// what the session last stored. `false` without a session.
  func isCurrent(fan: Int, draft: Draft) -> Bool {
    guard let run, run.fan == fan, self.draft === draft,
      let curve = Self.curve(of: fan, in: draft, holding: run.point)
    else { return false }
    return curve.temperatures[run.point] == run.last.temperature
      && curve.outputs[run.point] == run.last.output
  }

  /// Carries the point on by `delta` raw units. `nil` when the session is
  /// not current for `fan` and `draft`, or the draft refused the edit.
  mutating func move(
    by delta: (temperature: Double, output: Double), draft: Draft, fan: Int
  ) -> PointMove? {
    guard isCurrent(fan: fan, draft: draft), var run,
      let curve = Self.curve(of: fan, in: draft, holding: run.point)
    else { return nil }
    run.free.temperature += delta.temperature
    run.free.output += delta.output
    self.run = run
    return store(CurveInteraction.drag(point: run.point, in: curve, free: run.free), draft)
  }

  /// Moves the point by raw steps from what it holds. `nil` when the
  /// session is not current for `fan` and `draft`, or the draft refused
  /// the edit.
  mutating func nudge(temperature: Int, output: Int, draft: Draft, fan: Int) -> PointMove? {
    guard isCurrent(fan: fan, draft: draft), let run,
      let curve = Self.curve(of: fan, in: draft, holding: run.point)
    else { return nil }
    return store(
      CurveInteraction.nudge(
        point: run.point, in: curve, temperature: temperature, output: output), draft)
  }

  /// Ends the session and closes its undo step, in the draft it began on.
  /// Nothing is written.
  mutating func end() {
    guard run != nil else { return }
    run = nil
    draft?.endCoalescing()
    draft = nil
  }

  /// Ends the session and puts the point back where it was when the
  /// session began. `false`, with nothing written, when the point is there
  /// already, or the session is not current for `fan` and `draft`: an
  /// earlier edit, another fan or a move that was already taken back is
  /// never touched.
  mutating func cancel(draft: Draft, fan: Int) -> Bool {
    guard let run else { return false }
    let isCurrent = isCurrent(fan: fan, draft: draft)
    let owner = self.draft
    self.run = nil
    self.draft = nil
    // Closed only after the point is back: the write below belongs to the run.
    defer { owner?.endCoalescing() }
    guard isCurrent,
      run.last.temperature != run.start.temperature || run.last.output != run.start.output
    else { return false }
    do {
      // Still the session's run where the draft has kept it open: the
      // draft then drops the step of a run that ends where it began, and
      // nothing is left to undo or to redo.
      try draft.setCurvePoint(
        fan: fan, point: run.point, temperature: run.start.temperature,
        output: run.start.output, coalescing: true)
    } catch {
      // Locked or without a device: the draft is as it was.
      return false
    }
    return true
  }

  private mutating func store(_ move: PointMove, _ draft: Draft) -> PointMove? {
    guard let run else { return nil }
    do {
      try draft.setCurvePoint(
        fan: run.fan, point: run.point, temperature: move.temperature, output: move.output,
        coalescing: true)
    } catch {
      // Locked or without a device: nothing moved, so nothing is reported.
      return nil
    }
    self.run?.last = (move.temperature, move.output)
    self.run?.stoppedAt = move.stoppedAt
    return move
  }

  private static func curve(of fan: Int, in draft: Draft, holding point: Int) -> Curve? {
    guard let fans = draft.content?.config.fans, fans.indices.contains(fan) else { return nil }
    let curve = fans[fan].controller.curve
    guard curve.temperatures.indices.contains(point), curve.outputs.indices.contains(point)
    else { return nil }
    return curve
  }
}

// MARK: - Reducer

/// What the chart does with a pointer, a key or an accessibility action:
/// which point is selected, hovered and dragged, and what reaches the draft.
/// The view passes every event on and draws the result.
///
/// Every event is first checked against the move in progress: a move that
/// is not the context's (another fan or device is showing, the draft was
/// changed under it, or editing has been locked) is dropped before the
/// event is looked at, and writes nothing.
@MainActor struct ChartReducer {
  /// What an event is judged against.
  struct Context {
    var fan: Int
    var draft: Draft
    var geometry: ChartGeometry
    /// The device is connected and the draft is not locked by a write.
    var isEditable: Bool
  }

  enum Navigation: Equatable, Sendable { case next, previous, first, last }

  private struct Press {
    var point: Int
    /// The point was selected before this press: a click then moves on to
    /// the next point of its pile.
    var wasSelected: Bool
    var translation = CGSize.zero
    var hasMoved = false
  }

  private var session = ChartSession()
  private var press: Press?
  private var pointerIsDown = false
  private var heldKeys: [CurveInteraction.Nudge] = []

  /// The move in progress; `nil` at rest.
  var move: ChartMove? { session.move }
  var frozenRange: ClosedRange<Int>? { session.frozenRange }

  /// Drops a move that is no longer the context's, writing nothing. The
  /// pointer or the keys that were making it make nothing more until they
  /// are pressed again. Called with every event, and by the view whenever
  /// the fan, the device, the curve or the lock changes.
  mutating func reconcile(in context: Context, selection: inout CurveSelection) {
    guard session.isActive else { return }
    guard !context.isEditable || !session.isCurrent(fan: context.fan, draft: context.draft)
    else { return }
    interrupt(selection: &selection)
  }

  /// Ends whatever is in progress, writing nothing: the chart is leaving
  /// the screen or its window the keyboard, and no pointer-up or key-up
  /// will arrive.
  mutating func interrupt(selection: inout CurveSelection) {
    session.end()
    press = nil
    pointerIsDown = false
    heldKeys = []
    selection.dragging = nil
  }

  // MARK: Pointer

  /// The pointer went down at `location`, in the plot's coordinates. A
  /// point under it is selected; nothing is edited.
  mutating func pointerDown(
    at location: CGPoint, in context: Context, selection: inout CurveSelection
  ) {
    endRun(selection: &selection)
    heldKeys = []
    pointerIsDown = true
    guard let point = context.geometry.hit(location, selected: selection.selected) else {
      press = nil
      return
    }
    press = Press(point: point, wasSelected: selection.selected == point)
    selection.selected = point
  }

  /// The pointer is `translation` away from where it went down. Returns
  /// the neighbour the point has just been stopped at, to be announced.
  mutating func pointerMoved(
    by translation: CGSize, fine: Bool, in context: Context, selection: inout CurveSelection
  ) -> Int? {
    reconcile(in: context, selection: &selection)
    guard var press else { return nil }
    let step = CGSize(
      width: translation.width - press.translation.width,
      height: translation.height - press.translation.height)
    // A press that has not moved must not edit.
    guard step != .zero else { return nil }
    press.translation = translation
    press.hasMoved = true
    self.press = press
    guard context.isEditable else { return nil }
    if !session.isActive {
      session.begin(
        point: press.point, range: context.geometry.range,
        kind: .drag, fan: context.fan, draft: context.draft)
      selection.dragging = session.point
    }
    let before = session.stoppedAt
    let delta = CurveInteraction.delta(
      translation: step, plot: context.geometry.size,
      range: session.frozenRange ?? context.geometry.range, fine: fine)
    guard let move = session.move(by: delta, draft: context.draft, fan: context.fan) else {
      return nil
    }
    return move.stoppedAt != before ? move.stoppedAt : nil
  }

  mutating func pointerUp(in context: Context, selection: inout CurveSelection) {
    reconcile(in: context, selection: &selection)
    defer {
      press = nil
      pointerIsDown = false
    }
    guard let press else { return }
    if session.isActive {
      endRun(selection: &selection)
    } else if !press.hasMoved, press.wasSelected {
      selection.selected = context.geometry.nextOverlapping(after: press.point)
    }
  }

  /// The pointer is over `location`, or has left the chart.
  mutating func hover(
    at location: CGPoint?, in context: Context, selection: inout CurveSelection
  ) {
    reconcile(in: context, selection: &selection)
    guard !pointerIsDown else { return }
    selection.hovered = location.flatMap {
      context.geometry.hit($0, selected: selection.selected)
    }
  }

  // MARK: Keys

  /// An arrow key went down or repeats. With no point selected the first
  /// press selects point 1 and moves nothing. Returns the neighbour the
  /// point has just been stopped at.
  mutating func nudgeKey(
    _ key: CurveInteraction.Nudge, shift: Bool, isRepeat: Bool, in context: Context,
    selection: inout CurveSelection
  ) -> Int? {
    reconcile(in: context, selection: &selection)
    // The pointer has the point: the keys leave it alone.
    guard !pointerIsDown else { return nil }
    if !isRepeat, heldKeys.contains(key) {
      // Down again without having come up: its key-up was lost, as when
      // another application took the keyboard. What follows is a new run.
      endRun(selection: &selection)
      heldKeys = []
    }
    if !heldKeys.contains(key) { heldKeys.append(key) }
    // A key held since before its run ended, or since before a point was
    // selected, does not start moving a point by its repeats.
    guard session.isActive || !isRepeat else { return nil }
    guard let point = selection.selected else {
      selection.selected = 0
      return nil
    }
    guard context.isEditable else { return nil }
    if session.point != point || session.kind != .nudge {
      endRun(selection: &selection)
      session.begin(
        point: point, range: context.geometry.range,
        kind: .nudge, fan: context.fan, draft: context.draft)
    }
    let before = session.stoppedAt
    let step = CurveInteraction.step(key, shift: shift)
    guard
      let move = session.nudge(
        temperature: step.temperature, output: step.output, draft: context.draft,
        fan: context.fan)
    else { return nil }
    return move.stoppedAt != before ? move.stoppedAt : nil
  }

  /// An arrow key came up. The run ends with the last of them.
  mutating func nudgeKeyReleased(
    _ key: CurveInteraction.Nudge, in context: Context, selection: inout CurveSelection
  ) {
    reconcile(in: context, selection: &selection)
    heldKeys.removeAll { $0 == key }
    if heldKeys.isEmpty, session.kind == .nudge { endRun(selection: &selection) }
  }

  /// Escape. During a move it undoes that move and keeps the point
  /// selected; otherwise it deselects. `false` when there was neither: the
  /// key is not the chart's.
  mutating func escape(in context: Context, selection: inout CurveSelection) -> Bool {
    reconcile(in: context, selection: &selection)
    if session.isActive {
      let undone = session.cancel(draft: context.draft, fan: context.fan)
      // The pointer may still be down: what it does until it comes up is
      // no longer a drag.
      press = nil
      selection.dragging = nil
      if undone { return true }
    }
    guard selection.selected != nil else { return false }
    selection.selected = nil
    return true
  }

  /// Space, ⇧Space, Home and End, which arrive as menu commands.
  mutating func navigate(
    _ step: Navigation, in context: Context, selection: inout CurveSelection
  ) {
    reconcile(in: context, selection: &selection)
    endRun(selection: &selection)
    selection.selected =
      switch step {
      case .next: CurveInteraction.next(after: selection.selected, backwards: false)
      case .previous: CurveInteraction.next(after: selection.selected, backwards: true)
      case .first: 0
      case .last: CurveInteraction.pointCount - 1
      }
  }

  // MARK: Accessibility and focus

  /// One accessibility action on `point`: a nudge that is an undo step of
  /// its own. Returns the neighbour it was stopped at.
  mutating func adjust(
    point: Int, temperature: Int, output: Int, in context: Context,
    selection: inout CurveSelection
  ) -> Int? {
    reconcile(in: context, selection: &selection)
    guard context.isEditable, !pointerIsDown else { return nil }
    endRun(selection: &selection)
    session.begin(
      point: point, range: context.geometry.range, kind: .nudge,
      fan: context.fan, draft: context.draft)
    let move = session.nudge(
      temperature: temperature, output: output, draft: context.draft, fan: context.fan)
    session.end()
    return move?.stoppedAt
  }

  /// The chart lost the keyboard: no key-up will arrive.
  mutating func focusLost(in context: Context, selection: inout CurveSelection) {
    reconcile(in: context, selection: &selection)
    heldKeys = []
    if session.kind == .nudge { endRun(selection: &selection) }
  }

  private mutating func endRun(selection: inout CurveSelection) {
    session.end()
    selection.dragging = nil
  }
}
