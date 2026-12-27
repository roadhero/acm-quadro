import QuadroAppCore
import QuadroKit
import SwiftUI

/// Where the lanes are: one row for each zone on the LED axis. It says what
/// is under a point, and where a run of LEDs is drawn.
struct LaneLayout: Equatable {
  var axis: LEDAxis
  var rowHeight = Double(Metrics.zoneRow)

  /// What a press at a point does.
  enum Hit: Equatable {
    /// A handle or the bar of the selected zone: a drag of that grip.
    case grip(RangeGrip)
    /// Another zone's row: it is selected.
    case row(Int)
  }

  /// Half of the square a handle takes clicks in.
  static let handleReach = Double(Metrics.hitArea) / 2

  /// From the axis's start to the leading edge of `led`, and no farther
  /// than the strip's end: nothing is drawn beyond it.
  func x(ofLeadingEdge led: Int) -> Double {
    min(axis.leadingEdge(of: led), axis.extent)
  }

  /// The ends of `range` that are on the strip, as the leading edges a
  /// handle stands at: an end past the strip's last LED has no handle, and
  /// a zone wholly past it has none. The first end is on the strip when
  /// its LED is, the last when its LED is.
  func handles(of range: ZoneRange) -> [Int] {
    (range.first <= axis.count ? [range.first] : [])
      + (range.last <= axis.count ? [range.last + 1] : [])
  }

  /// The row under `y`; `nil` outside the `count` rows.
  func row(at y: Double, count: Int) -> Int? {
    guard y >= 0, rowHeight > 0 else { return nil }
    let row = Int(y / rowHeight)
    return row < count ? row : nil
  }

  /// What is under `point`. On the selected zone's row a handle comes
  /// before the bar, the nearer of the two when their squares meet; beside
  /// the bar nothing is. `range` is the selected zone's, `nil` when it has
  /// none to move.
  func hit(at point: CGPoint, selected: Int, range: ZoneRange?, count: Int) -> Hit? {
    guard let row = row(at: point.y, count: count) else { return nil }
    guard row == selected else { return .row(row) }
    guard let range else { return nil }
    let leading = x(ofLeadingEdge: range.first)
    let trailing = x(ofLeadingEdge: range.last + 1)
    // Only a handle that is drawn takes a press.
    let drawn = handles(of: range)
    let toFirst = drawn.contains(range.first) ? abs(point.x - leading) : .infinity
    let toLast = drawn.contains(range.last + 1) ? abs(point.x - trailing) : .infinity
    if min(toFirst, toLast) <= Self.handleReach {
      // A zone of one narrow LED: the half of it nearer decides.
      return .grip(toFirst <= toLast ? .first : .last)
    }
    return point.x > leading && point.x < trailing ? .grip(.zone) : nil
  }
}

/// The lanes of the eight zones: each zone's run of LEDs as a bar, the
/// selected one with a handle at either end. The pointer and the arrow
/// keys move the selected zone's range in the draft; nothing is sent.
struct ZoneLanes: View {
  private let device: DeviceModel
  private let model: ZonesModel
  private let axis: LEDAxis
  @Environment(AppRoot.self) private var root
  @Environment(\.accessibilitySettings) private var settings
  @State private var editing = LaneEditing(zone: 0)
  @FocusState private var isFocused: Bool

  init(device: DeviceModel, model: ZonesModel, axis: LEDAxis) {
    self.device = device
    self.model = model
    self.axis = axis
  }

  private var layout: LaneLayout { LaneLayout(axis: axis) }
  private var draft: Draft { device.draft }

  var body: some View {
    ZStack(alignment: .topLeading) {
      ForEach(model.rows) { row in
        bar(of: row)
          .offset(y: CGFloat(row.zone) * Metrics.zoneRow)
      }
      if editing.isDragging, model.rows.indices.contains(model.selected),
        let range = model.rows[model.selected].range
      {
        dragCaption(range)
      }
      if let edge = editing.snappedEdge {
        // The line a drag snapped to, through all lanes.
        Rectangle()
          .fill(Color.accentColor)
          .frame(width: 1, height: CGFloat(model.rows.count) * Metrics.zoneRow)
          .offset(x: layout.x(ofLeadingEdge: edge))
          .accessibilityHidden(true)
      }
    }
    .frame(
      width: axis.width, height: CGFloat(model.rows.count) * Metrics.zoneRow,
      alignment: .topLeading
    )
    .contentShape(Rectangle())
    .overlay {
      ChartPointerCatcher { event in handle(event) }
        .accessibilityHidden(true)
    }
    .focusable()
    .focused($isFocused)
    .onKeyPress(
      keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .space, .home, .end, .escape],
      phases: [.down, .repeat]
    ) { press in
      handle(press)
    }
    .onChange(of: isFocused) { _, focused in
      if !focused { editing.endKeys(in: draft) }
    }
    .onChange(of: model.selected, initial: true) { _, selected in
      // Another zone: what was being moved is done, and the arrows move
      // the new zone whole.
      editing.end(in: draft)
      editing = LaneEditing(zone: selected)
    }
    .onDisappear { editing.end(in: draft) }
    .accessibilityElement()
    .accessibilityLabel(LightingCopy.lanes)
    .accessibilityValue(spoken)
    .modifier(
      LaneAdjust(isOffered: model.canMoveRange) { leds in
        root.window.commitPendingEdit()
        editing.step(by: leds, in: draft)
        editing.endKeys(in: draft)
      })
  }

  /// "Zone 2, LEDs 16 to 40, moving the zone"; a zone without a range
  /// says what its row says.
  private var spoken: String {
    let row = model.rows.indices.contains(model.selected) ? model.rows[model.selected] : nil
    guard let row, let range = row.range else { return row?.spoken ?? "" }
    let grip: LightingCopy.LaneGrip =
      switch editing.grip {
      case .zone: .zone
      case .first: .first
      case .last: .last
      }
    return LightingCopy.lanesSpoken(
      number: row.zone + 1, first: range.first, last: range.last, moving: grip)
  }

  // MARK: - Drawing

  @ViewBuilder private func bar(of row: ZonesModel.Row) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(row.parts, id: \.leds) { part in
        let leading = layout.x(ofLeadingEdge: part.leds.lowerBound)
        let trailing = layout.x(ofLeadingEdge: part.leds.upperBound + 1)
        if trailing > leading {
          ZoneBar(style: part.isCovered ? .covered : .shows, isSelected: row.isSelected)
            .frame(width: trailing - leading)
            .offset(x: leading, y: (Metrics.zoneRow - Metrics.shownBand) / 2)
        }
      }
      if settings.differentiate, let range = row.range {
        // Without colour to tell the bars by, each carries its zone's number.
        let leading = layout.x(ofLeadingEdge: range.first)
        if Self.carriesItsNumber(width: layout.x(ofLeadingEdge: range.last + 1) - leading) {
          Text(verbatim: "\(row.zone + 1)")
            .font(.caption2.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 2)
            .background(Theme.card)
            .frame(height: Metrics.zoneRow)
            .offset(x: leading + Self.numberInset)
            .accessibilityHidden(true)
        }
      }
      if row.reachesPastTheStrip {
        // It goes on past the LEDs set for this strip.
        Text(verbatim: "›")
          .font(Typography.caption)
          .foregroundStyle(.secondary)
          .frame(height: Metrics.zoneRow)
          .offset(x: axis.extent + 2)
          .accessibilityHidden(true)
      }
      if row.isSelected, model.canMoveRange, let range = row.range {
        ForEach(layout.handles(of: range), id: \.self) { edge in
          RangeHandle()
            .offset(
              x: layout.x(ofLeadingEdge: edge) - Metrics.hitArea / 2,
              y: (Metrics.zoneRow - Metrics.hitArea) / 2)
        }
      }
    }
    .frame(width: axis.width, height: Metrics.zoneRow, alignment: .topLeading)
  }

  /// Under the bar while it is dragged: its LEDs, and how many or which
  /// end it is stopped by. It begins with the bar, and ends with
  /// it where it would run past the axis.
  private func dragCaption(_ range: ZoneRange) -> some View {
    let leading = layout.x(ofLeadingEdge: range.first)
    let trailing = layout.x(ofLeadingEdge: range.last + 1)
    let fromTheEnd = leading > axis.extent / 2
    return Text(Self.dragCaption(range, moving: editing.grip, onTheStrip: axis.count))
      .font(.caption2.monospacedDigit())
      .foregroundStyle(.secondary)
      .fixedSize()
      .padding(.horizontal, 2)
      .background(Theme.card)
      .frame(
        width: fromTheEnd ? max(trailing, 0) : max(axis.width - leading, 0),
        alignment: fromTheEnd ? .trailing : .leading
      )
      .offset(
        x: fromTheEnd ? 0 : leading,
        y: CGFloat(model.selected) * Metrics.zoneRow
          + (Metrics.zoneRow + Metrics.shownBand) / 2 + 1
      )
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  /// "LEDs 16–40 · 25 LEDs". A zone that is moved whole and cannot be
  /// moved farther says which end stops it, in place of the count: LED 1,
  /// "LEDs 1–25 · at the first LED", or the last LED a zone can reach,
  /// "LEDs 66–90 · at the last LED". The end of a shorter strip, as "LEDs
  /// on the strip" has it, stops no zone and is not named; the LED that
  /// does stop the zone is then not the strip's last, and is said by its
  /// number: "LEDs 66–90 · at LED 90, the last a zone can reach". A zone
  /// over the whole strip is at both of its ends and says its count. While
  /// a handle is dragged the count is what changes, and is always said.
  nonisolated static func dragCaption(
    _ range: ZoneRange, moving grip: RangeGrip, onTheStrip count: Int
  ) -> String {
    let coversTheStrip = range.first == 1 && range.last >= count
    let end: LightingCopy.LaneEnd? =
      grip != .zone || coversTheStrip
      ? nil
      : range.first == 1
        ? .first
        : range.last != ZoneRange.limit ? nil : count < ZoneRange.limit ? .farthest : .last
    return LightingCopy.lane(first: range.first, last: range.last, at: end)
  }

  /// From the bar's start to its zone's number.
  nonisolated static let numberInset: CGFloat = 2
  /// The least width of a bar that carries its zone's number.
  nonisolated static let leastNumberedBar: CGFloat = 16

  /// Whether a bar `width` wide has room for its zone's number.
  nonisolated static func carriesItsNumber(width: Double) -> Bool {
    width >= Double(leastNumberedBar)
  }

  // MARK: - Pointer

  private func handle(_ event: ChartPointerEvent) {
    switch event {
    case .down(let point):
      isFocused = true
      let selectedRange = model.canMoveRange ? model.rows[model.selected].range : nil
      switch layout.hit(
        at: point, selected: model.selected, range: selectedRange, count: model.rows.count)
      {
      case .row(let zone): ZoneActions.select(zone, of: device, in: root.window)
      case .grip(let grip):
        root.window.commitPendingEdit()
        editing.begin(grip, in: draft)
      case nil: break
      }
    case .dragged(let translation, let fine):
      // A click moves nothing: a press is a drag once it has gone far
      // enough, and stays one.
      guard editing.isDragging, hasMoved || RangeEdit.isDrag(translation.width) else { return }
      editing.drag(by: translation.width, on: axis, snaps: !fine, in: draft)
    case .up, .interrupted:
      editing.end(in: draft)
    case .hover:
      break
    }
  }

  /// Whether the drag in progress has already moved the range.
  private var hasMoved: Bool {
    editing.start != nil && editing.start != LaneEditing.range(of: editing.zone, in: draft)
  }

  // MARK: - Keys

  private func handle(_ press: KeyPress) -> KeyPress.Result {
    switch press.key {
    case .upArrow, .downArrow:
      let next = model.selected + (press.key == .upArrow ? -1 : 1)
      guard model.rows.indices.contains(next) else { return .handled }
      ZoneActions.select(next, of: device, in: root.window)
      return .handled
    case .escape:
      // Of a drag in progress; else the key is not the lanes'.
      guard editing.isDragging else {
        editing.endKeys(in: draft)
        return .ignored
      }
      editing.cancel(in: draft)
      return .handled
    default:
      break
    }
    guard model.canMoveRange else { return .ignored }
    switch press.key {
    case .leftArrow, .rightArrow:
      if press.phase == .down { root.window.commitPendingEdit() }
      let step = press.modifiers.contains(.shift) ? 10 : 1
      editing.step(by: press.key == .leftArrow ? -step : step, in: draft)
    case .space:
      editing.switchGrip(in: draft)
    case .home:
      editing.jump(toStart: true, in: draft)
    case .end:
      editing.jump(toStart: false, in: draft)
    default:
      return .ignored
    }
    return .handled
  }
}

/// The lanes as one adjustable element: a step of one LED either way.
/// Offered only while the range can be moved: an action that does nothing
/// must not be announced.
private struct LaneAdjust: ViewModifier {
  let isOffered: Bool
  let step: (Int) -> Void

  func body(content: Content) -> some View {
    if isOffered {
      content.accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: step(1)
        case .decrement: step(-1)
        @unknown default: break
        }
      }
    } else {
      content
    }
  }
}
