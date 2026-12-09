import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

/// One cell of the curve table: a point's temperature or its controller
/// output. Points are 0-based.
struct CurveCell: Hashable, Sendable {
  /// The points of a curve, as the device has them.
  static let points = 0...15

  var point: Int
  var isOutput: Bool

  init(point: Int, isOutput: Bool) {
    self.point = point
    self.isOutput = isOutput
  }

  /// The cell that shows `field`; `nil` for a field that is no curve point
  /// of `fan`.
  init?(_ field: FieldID, fan: Int) {
    switch field {
    case .fan(fan, .curveTemperature(let point)): self.init(point: point, isOutput: false)
    case .fan(fan, .curveOutput(let point)): self.init(point: point, isOutput: true)
    default: return nil
    }
  }

  func field(fan: Int) -> FieldID {
    .fan(fan, isOutput ? .curveOutput(point: point) : .curveTemperature(point: point))
  }
}

/// What the curve table of one fan shows, as values.
struct CurveTableModel: Equatable, Sendable {
  struct Cell: Equatable, Sendable {
    /// What the cell shows at rest: `Draft.text(for:locale:)` of its field
    /// with the minus sign of shown text, U+2212. The field that takes the
    /// cell's place holds the draft's own text.
    var text: String
    /// An issue that blocks writing stands at the cell.
    var isInvalid: Bool
    /// "Point 8 temperature", "Point 8 controller output".
    var spokenLabel: String
    /// "38.9 degrees Celsius", with "changed, not yet written" after it.
    var spokenValue: String
  }

  struct Row: Equatable, Sendable, Identifiable {
    /// 0-based.
    var point: Int
    /// "8" for point 7.
    var number: String
    /// Either value differs from the device's.
    var isChanged: Bool
    /// The point the chart has selected: the row carries the accent bar.
    var isSelected: Bool
    /// Selected, or under the pointer or being dragged in the chart: the
    /// row is filled.
    var isHighlighted: Bool
    var temperature: Cell
    var output: Cell

    var id: Int { point }
  }

  /// The marker on the header: which points are not yet confirmed, and why.
  struct Marker: Equatable, Sendable {
    /// "Points 2–15".
    var text: String
    /// The first field of those points, which the marker's popover is
    /// routed by.
    var field: FieldID
    /// "Points 2–15. Its place in the settings is confirmed, but its value
    /// is not yet confirmed on the device."
    var detail: String
  }

  static let indexHeader = "#"
  /// "Controller" for the curve's output: "fan power" is the result.
  static let temperatureHeader = "Temp (°C)"
  static let controllerHeader = "Controller (%)"
  static let spokenLabel = "Curve points"
  /// The action of a cell that is text: it takes the table's field.
  static let editAction = "Edit"

  var rows: [Row]
  var marker: Marker?

  /// The table of `fan` in `content`. Empty for a fan the content does not
  /// have.
  ///
  /// A row is changed when either of its values differs from the device's.
  /// A cell is invalid when a block names its field, as the rules do for
  /// the first temperature below the one before it. On a channel whose settings are mostly
  /// unconfirmed the header carries no marker, as its rows carry none.
  static func make(
    fan: Int, content: DraftContent?, changes: [FieldChange], issues: [DraftIssue],
    selection: CurveSelection, registry: ProvenRegistry, locale: Locale
  ) -> CurveTableModel {
    guard let content, content.config.fans.indices.contains(fan) else {
      return CurveTableModel(rows: [], marker: nil)
    }
    let curve = content.config.fans[fan].controller.curve
    let changed = Set(changes.map(\.field))
    let blocked = Set(issues.filter { $0.severity == .block }.flatMap(\.fields))

    func cell(_ cell: CurveCell, raw: Int) -> Cell {
      let field = cell.field(fan: fan)
      var spokenValue = Spoken.value(of: field, in: content, locale: locale)
      if changed.contains(field) { spokenValue += ", \(Spoken.changed)" }
      return Cell(
        text: CurveChartCopy.shown(field.format?.string(raw, locale: locale) ?? ""),
        isInvalid: blocked.contains(field), spokenLabel: Spoken.label(field),
        spokenValue: spokenValue)
    }

    let rows = (0..<min(curve.temperatures.count, curve.outputs.count)).map { point in
      let temperature = CurveCell(point: point, isOutput: false)
      let output = CurveCell(point: point, isOutput: true)
      let isSelected = selection.selected == point
      return Row(
        point: point, number: String(point + 1),
        isChanged: changed.contains(temperature.field(fan: fan))
          || changed.contains(output.field(fan: fan)),
        isSelected: isSelected,
        isHighlighted: isSelected || selection.hovered == point || selection.dragging == point,
        temperature: cell(temperature, raw: curve.temperatures[point]),
        output: cell(output, raw: curve.outputs[point]))
    }
    return CurveTableModel(rows: rows, marker: marker(fan: fan, registry: registry))
  }

  private static func marker(fan: Int, registry: ProvenRegistry) -> Marker? {
    let fields = CurveCell.points.flatMap { point in
      [FieldID.fan(fan, .curveTemperature(point: point)), .fan(fan, .curveOutput(point: point))]
    }
    guard let text = ProvenSummary.curveMarker(fan: fan, registry: registry),
      let field = fields.first(where: { !registry.isProven($0) }),
      !FieldPresentation.suppressesMarkers(for: field, proven: registry)
    else { return nil }
    return Marker(
      text: text, field: field,
      detail: "\(text). \(ProvenSummary.detail(for: field, registry: registry))")
  }
}

/// Which cell of the curve table holds the one live text field, and where
/// a key takes it.
enum CurveTableNavigation {
  /// Where `move` takes the editing from `cell`.
  ///
  /// ↑, ↓ and Return go to the row above or below in the same column, and
  /// stay at the first and the last row: the same cell is returned, so the
  /// key is the table's and the text is committed without moving. ← and →
  /// change column; `nil` where there is no column on that side, which
  /// leaves the key to the text field.
  static func destination(from cell: CurveCell, move: CellMove) -> CurveCell? {
    let points = CurveCell.points
    switch move {
    case .up:
      return CurveCell(point: max(cell.point - 1, points.lowerBound), isOutput: cell.isOutput)
    case .down, .submit:
      return CurveCell(point: min(cell.point + 1, points.upperBound), isOutput: cell.isOutput)
    case .left:
      return cell.isOutput ? CurveCell(point: cell.point, isOutput: false) : nil
    case .right:
      return cell.isOutput ? nil : CurveCell(point: cell.point, isOutput: true)
    }
  }

  /// The cell of `fan` a request to move the keyboard names: a cell of the
  /// table, or a curve point's field. `nil` for any other request, and for
  /// a point the curve does not have.
  static func requested(_ target: FocusTarget?, fan: Int) -> CurveCell? {
    let cell: CurveCell?
    switch target {
    case .tableCell(let point, let isOutput): cell = CurveCell(point: point, isOutput: isOutput)
    case .field(let field): cell = CurveCell(field, fan: fan)
    case .chart, .mode, .backups, .label, nil: cell = nil
    }
    guard let cell, CurveCell.points.contains(cell.point) else { return nil }
    return cell
  }

  /// The cell that holds the live text field: the one a request names, as
  /// soon as it is made, so that the field is there to take the keyboard;
  /// else the one that held it last.
  static func live(active: CurveCell, pending: FocusTarget?, fan: Int) -> CurveCell {
    requested(pending, fan: fan) ?? active
  }

  /// Where the live field stands once the chart has selected `selected`:
  /// in that point's row, in the column it was in, so that Tab reaches the
  /// table at the selected point. A field that has the keyboard stays
  /// where the person is typing.
  static func following(selected: Int?, active: CurveCell, isFocused: Bool) -> CurveCell {
    guard !isFocused, let selected, CurveCell.points.contains(selected) else { return active }
    return CurveCell(point: selected, isOutput: active.isOutput)
  }

  /// The selection with the pointer over the row of `point`, or gone from
  /// it: the row is the chart's hovered point, so both mark it. Leaving
  /// clears only the row the pointer was in: the next row's enter can
  /// come first.
  static func hovering(
    _ point: Int, isInside: Bool, in selection: CurveSelection
  ) -> CurveSelection {
    var selection = selection
    if isInside {
      selection.hovered = point
    } else if selection.hovered == point {
      selection.hovered = nil
    }
    return selection
  }

  /// Whether a click on a cell that is text takes the live field there.
  /// Not while nothing edits. What is typed in the field that has the
  /// keyboard is stored first; when that text is refused the field stays,
  /// so the person reads the refusal where it happened.
  @MainActor static func takesClick(isEditable: Bool, window: WindowState) -> Bool {
    guard isEditable else { return false }
    let noticeBefore = window.notice
    window.commitPendingEdit()
    if case .refused = window.notice, window.notice != noticeBefore { return false }
    return true
  }
}

/// Where the table's one text field stands, and which cell is waiting for
/// the keyboard.
///
/// The field of a cell is asked to take the keyboard only when no other
/// cell's field has it. Asked in the pass in which the field that had the
/// keyboard is removed, the new one was seen to lose it again: after
/// Return on macOS 27, and after the arrow keys on the macOS 26 of CI. So
/// a move from a cell that has the keyboard waits until that field has
/// let go.
struct CurveTableKeyboard: Equatable, Sendable {
  /// What a move asks of the window.
  enum Request: Equatable, Sendable {
    /// Nothing yet: the keyboard is asked for when the field that has it
    /// is gone (`focusChanged`).
    case whenReleased
    /// No cell has the keyboard: ask for it in the next turn of the run
    /// loop, when the click or the action that moved the field is dealt
    /// with. Asked inside an accessibility action, the field does not
    /// keep the keyboard.
    case nextTurn(CurveCell)
  }

  /// The cell that holds the field.
  var active = CurveCell(point: 0, isOutput: false)
  /// The cell whose field is to take the keyboard once the field that has
  /// it now is gone.
  var awaited: CurveCell?

  /// Takes the field to `cell`. `focused` is the cell whose field has the
  /// keyboard now.
  mutating func show(_ cell: CurveCell, focused: CurveCell?) -> Request {
    active = cell
    guard focused != nil else {
      awaited = nil
      return .nextTurn(cell)
    }
    awaited = cell
    return .whenReleased
  }

  /// The keyboard went to the field of `focused`, or with `nil` left the
  /// table. Returns the cell whose field is to be asked to take it now.
  /// Without one, a field the keyboard has left goes to the point the
  /// chart has selected.
  mutating func focusChanged(to focused: CurveCell?, selected: Int?) -> CurveCell? {
    let waiting = awaited
    awaited = nil
    guard focused == nil else { return nil }
    if let waiting { return waiting }
    follow(selected: selected, isFocused: false)
    return nil
  }

  mutating func follow(selected: Int?, isFocused: Bool) {
    active = CurveTableNavigation.following(
      selected: selected, active: active, isFocused: isFocused)
  }
}

enum CurveTableMetrics {
  static let rowPadding: CGFloat = 4
  /// The temperature column. The controller column is wider by what its
  /// header needs: "Controller (%)" is longer than the "Output %" the
  /// table's width was drawn for.
  static let temperatureColumn: CGFloat = 60
  static let controllerColumn: CGFloat =
    Metrics.curveTable - 2 * rowPadding - Metrics.curveTableIndexColumn
    - 2 * Metrics.curveTableGap - temperatureColumn
  /// From a cell's edge to its text, as the cell that holds the field
  /// insets its own.
  static let textInset = DraftField.cellInset
  static let height = Metrics.row * CGFloat(CurveCell.points.count + 1)
  /// At a cell's leading edge, the room of the mark an invalid cell
  /// carries with Differentiate Without Colour: the number ends at the
  /// trailing edge and leaves it free.
  static let markRoom: CGFloat = 12

  static func width(of cell: CurveCell) -> CGFloat {
    cell.isOutput ? controllerColumn : temperatureColumn
  }
}

/// The sixteen points of a curve as rows.
///
/// One cell holds a text field, the others are text: the table is one Tab
/// stop, and the arrow keys and Return move the field from cell to cell
/// (`CurveTableNavigation`). The cell that has the keyboard is the point
/// the chart has selected, and the other way round.
struct CurveTable: View {
  private let fan: Int
  private let device: DeviceModel
  @Binding private var selection: CurveSelection

  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings
  @State private var keyboard = CurveTableKeyboard()
  /// The cell whose field has the keyboard; `nil` while none has. The
  /// field's own focus state is the field's, so the table reads what the
  /// focused cell publishes instead of binding a second one to it.
  @FocusedValue(\.curveTableCell) private var focused

  init(fan: Int, device: DeviceModel, selection: Binding<CurveSelection>) {
    self.fan = fan
    self.device = device
    _selection = selection
  }

  private var isEditable: Bool {
    CurveCardModel.isEditable(isAttached: device.isAttached, isLocked: device.draft.isLocked)
  }

  var body: some View {
    let model = CurveTableModel.make(
      fan: fan, content: device.draft.content, changes: device.draft.changes,
      issues: device.draft.issues, selection: selection, registry: root.model.proven,
      locale: locale)
    let live = CurveTableNavigation.live(
      active: keyboard.active, pending: root.window.pendingFocus, fan: fan)
    VStack(spacing: 0) {
      header(model.marker)
      ForEach(model.rows) { row in
        self.row(row, live: live)
      }
    }
    .font(Typography.secondary)
    .frame(width: Metrics.curveTable, height: CurveTableMetrics.height, alignment: .top)
    .environment(\.cellNavigation, CellNavigation { move in self.move(move, from: live) })
    .accessibilityElement(children: .contain)
    .accessibilityLabel(CurveTableModel.spokenLabel)
    .onChange(of: root.window.pendingFocus, initial: true) { _, target in
      take(target)
    }
    .onChange(of: focused) { _, focused in
      if let focused { select(focused.point) }
      if let cell = keyboard.focusChanged(to: focused, selected: selection.selected) {
        // Its field answers to the request for its own field.
        root.window.pendingFocus = .field(cell.field(fan: fan))
      }
    }
    // Also for a point that was selected before the table appeared.
    .onChange(of: selection.selected, initial: true) { _, selected in
      keyboard.follow(selected: selected, isFocused: focused != nil)
    }
  }

  // MARK: Rows

  private func header(_ marker: CurveTableModel.Marker?) -> some View {
    HStack(spacing: Metrics.curveTableGap) {
      HStack(spacing: 0) {
        Text(CurveTableModel.indexHeader)
          .accessibilityHidden(true)
        if let marker {
          CurveTableMarker(marker: marker)
        }
      }
      .fixedSize()
      .frame(width: Metrics.curveTableIndexColumn, alignment: .leading)
      title(CurveTableModel.temperatureHeader, width: CurveTableMetrics.temperatureColumn)
      title(CurveTableModel.controllerHeader, width: CurveTableMetrics.controllerColumn)
    }
    .font(Typography.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .padding(.horizontal, CurveTableMetrics.rowPadding)
    .frame(height: Metrics.row)
    .overlay(alignment: .bottom) { Divider() }
  }

  /// A column's title, ending where the column's numbers end. It is never
  /// cut short: one wider than its column reaches into the gap before it.
  private func title(_ text: String, width: CGFloat) -> some View {
    Text(text)
      .lineLimit(1)
      .fixedSize()
      .padding(.trailing, CurveTableMetrics.textInset)
      .frame(width: width, alignment: .trailing)
      .accessibilityAddTraits(.isHeader)
  }

  private func row(_ row: CurveTableModel.Row, live: CurveCell) -> some View {
    HStack(spacing: Metrics.curveTableGap) {
      HStack(spacing: 4) {
        ChangedDot(isChanged: row.isChanged)
        Text(row.number)
          .foregroundStyle(.secondary)
          // The cells say which point they are of.
          .accessibilityHidden(true)
      }
      .frame(width: Metrics.curveTableIndexColumn, alignment: .leading)
      cell(CurveCell(point: row.point, isOutput: false), row.temperature, live: live)
      cell(CurveCell(point: row.point, isOutput: true), row.output, live: live)
    }
    .padding(.horizontal, CurveTableMetrics.rowPadding)
    .frame(height: Metrics.row)
    .contentShape(Rectangle())
    .onHover { isInside in
      let hovered = CurveTableNavigation.hovering(row.point, isInside: isInside, in: selection)
      if hovered != selection { selection = hovered }
    }
    .background {
      if row.isHighlighted, let fill = Theme.fill(for: .neutral, settings) {
        fill
      }
    }
    .overlay(alignment: .leading) {
      if row.isSelected {
        Rectangle()
          .fill(Color.accentColor)
          .frame(width: 2)
      }
    }
  }

  private func cell(
    _ cell: CurveCell, _ shown: CurveTableModel.Cell, live: CurveCell
  ) -> some View {
    content(of: cell, shown, live: live)
      // An invalid cell is red. Where colour is not to be the only sign
      // (Differentiate Without Colour) it carries the mark of a block too,
      // inside its own width, at rest and while it holds the field.
      .overlay(alignment: .leading) {
        if shown.isInvalid, settings.differentiate {
          Image(symbol: Symbols.blocked)
            .font(.system(size: 9))
            .foregroundStyle(Theme.blocked(settings))
            .frame(width: CurveTableMetrics.markRoom)
            .allowsHitTesting(false)
            // The cell's spoken value says what is wrong.
            .accessibilityHidden(true)
        }
      }
  }

  @ViewBuilder private func content(
    of cell: CurveCell, _ shown: CurveTableModel.Cell, live: CurveCell
  ) -> some View {
    if cell == live {
      DraftField(
        cell.field(fan: fan), device: device, label: shown.spokenLabel,
        width: CurveTableMetrics.width(of: cell), style: .cell
      )
      .focusedValue(\.curveTableCell, cell)
    } else {
      Text(verbatim: shown.text)
        // While nothing edits, in the colour of the disabled fields
        // around the table: the number is no field to click then.
        .foregroundStyle(
          shown.isInvalid
            ? AnyShapeStyle(Theme.blocked(settings))
            : isEditable
              ? AnyShapeStyle(.primary)
              : AnyShapeStyle(Color(nsColor: .disabledControlTextColor))
        )
        .lineLimit(1)
        .padding(.horizontal, CurveTableMetrics.textInset)
        .frame(
          width: CurveTableMetrics.width(of: cell), height: Metrics.row, alignment: .trailing
        )
        .contentShape(Rectangle())
        .onTapGesture { activate(cell) }
        .accessibilityRepresentation {
          TextField(shown.spokenLabel, text: .constant(shown.text))
            .accessibilityLabel(shown.spokenLabel)
            .accessibilityValue(shown.spokenValue)
            .accessibilityAction(named: Text(verbatim: CurveTableModel.editAction)) {
              activate(cell)
            }
            .disabled(!isEditable)
        }
    }
  }

  // MARK: Moves

  /// A key of the live field, whose text is committed and was not refused.
  private func move(_ move: CellMove, from cell: CurveCell) -> Bool {
    guard let next = CurveTableNavigation.destination(from: cell, move: move) else { return false }
    if next != cell { show(next) }
    return true
  }

  /// A click on a cell that is text.
  private func activate(_ cell: CurveCell) {
    guard CurveTableNavigation.takesClick(isEditable: isEditable, window: root.window) else {
      return
    }
    show(cell)
  }

  /// Takes the live field to `cell` and gives it the keyboard, when
  /// `CurveTableKeyboard` says it can have it.
  private func show(_ cell: CurveCell) {
    // A request for the cell the field is leaving, answered and not yet
    // cleared, would hold the field there.
    if CurveTableNavigation.requested(root.window.pendingFocus, fan: fan) != nil {
      root.window.pendingFocus = nil
    }
    guard case .nextTurn(let cell) = keyboard.show(cell, focused: focused) else { return }
    let target = FocusTarget.field(cell.field(fan: fan))
    let window = root.window
    let route = window.route
    RunLoop.main.perform {
      MainActor.assumeIsolated {
        // Still the page the cell is on: a request left behind would be
        // answered by whatever page shows next.
        if window.route == route { window.pendingFocus = target }
      }
    }
  }

  /// A request to move the keyboard to a cell of this table. Asked for as
  /// a cell, it is asked again as the cell's field, which the text field
  /// answers to. The request is cleared after the pass in which the field
  /// has seen it.
  private func take(_ target: FocusTarget?) {
    guard let cell = CurveTableNavigation.requested(target, fan: fan) else { return }
    if keyboard.active != cell { keyboard.active = cell }
    select(cell.point)
    let field = FocusTarget.field(cell.field(fan: fan))
    guard target == field else {
      root.window.pendingFocus = field
      return
    }
    Task { @MainActor in
      if root.window.pendingFocus == target { root.window.pendingFocus = nil }
    }
  }

  private func select(_ point: Int) {
    if selection.selected != point { selection.selected = point }
  }
}

extension FocusedValues {
  /// The cell of a curve table whose text field has the keyboard.
  @Entry fileprivate var curveTableCell: CurveCell?
}

/// The marker on the table's header and the popover that says which points
/// it is about.
private struct CurveTableMarker: View {
  let marker: CurveTableModel.Marker
  @Environment(AppRoot.self) private var root

  var body: some View {
    UnprovenMarker(setting: marker.text) {
      root.window.popover = isShown ? nil : .unproven(marker.field)
    }
    .rootedPopover(isPresented: shown, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        Text(ProvenSummary.markerTitle)
          .fontWeight(.semibold)
        Text(marker.detail)
      }
      .font(Typography.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(12)
      .frame(width: Metrics.unprovenPopover, alignment: .leading)
      .accessibilityElement(children: .combine)
    }
  }

  private var isShown: Bool { root.window.popover == .unproven(marker.field) }

  /// Closing the popover clears the route only while it is still this one.
  private var shown: Binding<Bool> {
    Binding(
      get: { isShown },
      set: { show in
        if show {
          root.window.popover = .unproven(marker.field)
        } else if isShown {
          root.window.popover = nil
        }
      })
  }
}
