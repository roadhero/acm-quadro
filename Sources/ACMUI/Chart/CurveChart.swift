import AppKit
import QuadroAppCore
import QuadroKit
import SwiftUI

extension EnvironmentValues {
  /// The curve Auto Setup would fill in, for the chart to preview; `nil`
  /// when none is being set up.
  @Entry public var curvePreview: Curve?
}

/// The curve of one fan, with its points to drag.
///
/// The chart is 408 pt high and as wide as it is given. What it shares
/// with the card that hosts it:
///
/// - The two caption lines under the chart and the table follow the
///   chart's moves, so the chart works them out and publishes them as
///   `CurveChartCaptionsKey`. The card leaves `CurveChartCaptionLines.height`
///   free below and shows them there, across its own width:
///   `.overlayPreferenceValue(CurveChartCaptionsKey.self, alignment:
///   .bottomLeading) { CurveChartCaptionLines($0) }`.
/// - The curve Auto Setup previews reaches the chart as the `curvePreview`
///   environment value.
/// - While the chart has the keyboard it publishes the point commands of
///   the menu as the `curveNavigator` focused value. Wrapping the chart in
///   `.focused(_:equals:)` moves the keyboard to it.
public struct CurveChart: View {
  /// Legend row, its gap, the plot and the temperature axis.
  public static let height = legendHeight + legendGap + Metrics.plotHeight + ChartDrawing.axisHeight

  private static let legendHeight: CGFloat = 16
  private static let legendGap: CGFloat = 10

  private let fan: Int
  private let device: DeviceModel
  @Binding private var selection: CurveSelection

  @State private var reducer = ChartReducer()
  @FocusState private var isFocused: Bool
  @Namespace private var rotors

  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings
  @Environment(\.curvePreview) private var curvePreview

  public init(fan: Int, device: DeviceModel, selection: Binding<CurveSelection>) {
    self.fan = fan
    self.device = device
    _selection = selection
  }

  /// How strongly the plot is drawn while the curve takes no edit: as
  /// `SmallButton` draws itself when it is disabled.
  nonisolated static let pausedOpacity = 0.4

  public var body: some View {
    GeometryReader { proxy in
      let inputs = CurveChartInputs(
        fan: fan, device: device, selection: selection, move: reducer.move, locale: locale,
        timeZone: root.environment.timeZone, today: root.today)
      let plot = CGSize(
        width: max(proxy.size.width - 2 * ChartDrawing.sideInset, 1), height: Metrics.plotHeight)
      if let geometry = inputs.geometry(size: plot, frozenRange: reducer.frozenRange) {
        chart(inputs, geometry: geometry)
      }
    }
    .frame(minWidth: 240, minHeight: Self.height, maxHeight: Self.height)
  }

  // MARK: Layout

  private func chart(_ inputs: CurveChartInputs, geometry: ChartGeometry) -> some View {
    let presentation = CurveChartPresentation.make(inputs, geometry: geometry)
    let context = ChartReducer.Context(
      fan: fan, draft: device.draft, geometry: geometry, isEditable: inputs.isEditable)
    // The plot's origin in this view: pointer locations are taken from it.
    let origin = CGPoint(x: ChartDrawing.sideInset, y: Self.legendHeight + Self.legendGap)
    // Made here, on the main actor: the canvas only draws it.
    let drawing = ChartDrawing(
      geometry: geometry, presentation: presentation,
      preview: ChartDrawing.previewLine(of: curvePreview, on: geometry),
      style: CurveChartStyle.make(settings), palette: ChartPalette(settings), locale: locale)
    return VStack(spacing: 0) {
      ChartLegend(
        legend: presentation.legend, readingIsStale: presentation.readingIsStale,
        palette: drawing.palette
      )
      .frame(height: Self.legendHeight)
      .padding(.bottom, Self.legendGap)
      .accessibilityHidden(true)
      ZStack(alignment: .topLeading) {
        Canvas { canvas, _ in drawing.draw(in: &canvas) }
          .padding(.top, -ChartDrawing.topOverhang)
          .accessibilityHidden(true)
        ZStack(alignment: .topLeading) {
          ChartMarks(
            geometry: geometry, presentation: presentation, selection: selection,
            style: drawing.style, palette: drawing.palette
          )
          .accessibilityHidden(true)
          elements(geometry, context: context)
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        .offset(x: ChartDrawing.sideInset)
      }
      .frame(height: Metrics.plotHeight + ChartDrawing.axisHeight, alignment: .top)
      // Drawn by the app, the plot has no disabled look of the system's.
      // While nothing edits it is as faint as a button that cannot be
      // pressed, so it does not look as if a point could be moved.
      .opacity(inputs.isEditable ? 1 : Self.pausedOpacity)
    }
    .overlay {
      ChartPointerCatcher { event in handle(event, origin: origin, in: context) }
        .accessibilityHidden(true)
    }
    .focusable()
    .focused($isFocused)
    .focusedValue(\.curveNavigator, navigator(context))
    // Arrows and Escape only. Space, Home and End are menu commands, which
    // reach the chart through the navigator: handled here as well, they
    // would act twice or starve the menu.
    .onKeyPress(
      keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .escape], phases: .all
    ) { press in
      handle(press, in: context)
    }
    .onChange(of: isFocused) { _, focused in
      if !focused { update { $0.focusLost(in: context, selection: &$1) } }
    }
    // Another fan or device in this place, a curve changed from elsewhere
    // or a lock: a move in progress that is no longer this chart's ends.
    .onChange(
      of: ChartRunWatch(
        fan: fan, device: ObjectIdentifier(device), curve: geometry.curve,
        isEditable: inputs.isEditable)
    ) {
      update { $0.reconcile(in: context, selection: &$1) }
    }
    .onDisappear { update { $0.interrupt(selection: &$1) } }
    .preference(key: CurveChartCaptionsKey.self, value: presentation.captions)
  }

  /// The points as assistive technology meets them: the drawing is hidden
  /// from it. An element has no role of its own: none of the system's
  /// describes a point with two values, and the adjustable action already
  /// says how it is changed.
  private func elements(_ geometry: ChartGeometry, context: ChartReducer.Context) -> some View {
    let elements = CurveChartAccessibility.elements(
      geometry: geometry, curve: geometry.curve,
      deviceCurve: device.draft.device.flatMap { content in
        content.config.fans.indices.contains(fan)
          ? content.config.fans[fan].controller.curve : nil
      }, locale: locale)
    return ZStack {
      ForEach(elements) { element in
        Color.clear
          .frame(width: element.frame.width, height: element.frame.height)
          .accessibilityElement()
          .accessibilityLabel(Text(verbatim: element.label))
          .accessibilityValue(Text(verbatim: element.value))
          .accessibilityAddTraits(selection.selected == element.id ? .isSelected : [])
          .modifier(
            ChartPointActions(isOffered: context.isEditable) { key in
              let step = CurveInteraction.step(key, shift: false)
              adjust(element.id, temperature: step.temperature, output: step.output, in: context)
            }
          )
          .accessibilityRotorEntry(id: element.id, in: rotors)
          .position(x: element.frame.midX, y: element.frame.midY)
      }
    }
    // The pointer is the gesture's: these take none of its events.
    .allowsHitTesting(false)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(
      Text(verbatim: CurveChartAccessibility.containerLabel(pointCount: elements.count))
    )
    .accessibilityRotor(Text(verbatim: CurveChartAccessibility.changedRotor)) {
      ForEach(elements.filter(\.isChanged)) { element in
        AccessibilityRotorEntry(Text(verbatim: element.label), id: element.id, in: rotors)
      }
    }
    .accessibilityRotor(Text(verbatim: CurveChartAccessibility.invalidRotor)) {
      ForEach(elements.filter(\.isInvalid)) { element in
        AccessibilityRotorEntry(Text(verbatim: element.label), id: element.id, in: rotors)
      }
    }
  }

  // MARK: Events

  /// Runs one event through the reducer and stores what it changed.
  @discardableResult
  private func update<Outcome>(
    _ event: (inout ChartReducer, inout CurveSelection) -> Outcome
  ) -> Outcome {
    var reducer = reducer
    var selection = selection
    let result = event(&reducer, &selection)
    self.reducer = reducer
    if selection != self.selection { self.selection = selection }
    return result
  }

  private func handle(
    _ event: ChartPointerEvent, origin: CGPoint, in context: ChartReducer.Context
  ) {
    func inPlot(_ location: CGPoint) -> CGPoint {
      CGPoint(x: location.x - origin.x, y: location.y - origin.y)
    }
    switch event {
    case .down(let location):
      // A click gives the chart the keyboard, with or without Full
      // Keyboard Access.
      isFocused = true
      update { $0.pointerDown(at: inPlot(location), in: context, selection: &$1) }
    case .dragged(let translation, let fine):
      announceStop(
        update { $0.pointerMoved(by: translation, fine: fine, in: context, selection: &$1) })
    case .up:
      update { $0.pointerUp(in: context, selection: &$1) }
    case .hover(let location):
      update { $0.hover(at: location.map(inPlot), in: context, selection: &$1) }
    case .interrupted:
      update { $0.interrupt(selection: &$1) }
    }
  }

  private func handle(_ press: KeyPress, in context: ChartReducer.Context) -> KeyPress.Result {
    // ⌘←, ⌥↑ and the like are the system's or a menu's, not a nudge.
    guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
    let key: CurveInteraction.Nudge
    switch press.key {
    case .leftArrow: key = .cooler
    case .rightArrow: key = .warmer
    case .upArrow: key = .up
    case .downArrow: key = .down
    case .escape:
      guard press.phase == .down else { return .ignored }
      return update { $0.escape(in: context, selection: &$1) } ? .handled : .ignored
    default:
      return .ignored
    }
    if press.phase == .up {
      update { $0.nudgeKeyReleased(key, in: context, selection: &$1) }
    } else {
      announceStop(
        update {
          $0.nudgeKey(
            key, shift: press.modifiers.contains(.shift), isRepeat: press.phase == .repeat,
            in: context, selection: &$1)
        })
    }
    return .handled
  }

  private func adjust(
    _ point: Int, temperature: Int, output: Int, in context: ChartReducer.Context
  ) {
    announceStop(
      update {
        $0.adjust(
          point: point, temperature: temperature, output: output, in: context, selection: &$1)
      })
  }

  private func navigator(_ context: ChartReducer.Context) -> CurveNavigator {
    func go(_ step: ChartReducer.Navigation) -> @MainActor () -> Void {
      { update { $0.navigate(step, in: context, selection: &$1) } }
    }
    return CurveNavigator(
      next: go(.next), previous: go(.previous), first: go(.first), last: go(.last))
  }

  /// Says that a point has reached a neighbour's temperature and cannot
  /// pass it, to whoever cannot see the stop mark.
  private func announceStop(_ neighbour: Int?) {
    guard let neighbour, let text = AnnouncementPlanner.forStop(atNeighbour: neighbour) else {
      return
    }
    root.environment.announce(text)
  }

}

/// What a move in progress depends on staying as it was.
private struct ChartRunWatch: Equatable {
  var fan: Int
  var device: ObjectIdentifier
  var curve: Curve
  var isEditable: Bool
}

// MARK: - Captions

/// The captions as the two lines of the design, 32 pt high.
///
/// In a card too narrow for the Now line and the prediction side by side,
/// shorter forms are tried before anything is cut: first without "device:"
/// and "(predicted)", then with the prediction on the hint's line, where
/// the hint gives way. A number is cut only in a card narrower than every
/// form. What is spoken is the whole sentence in every form.
public struct CurveChartCaptionLines: View {
  public static let height: CGFloat = 32

  /// How the two lines are filled, from the widest to the narrowest.
  enum Form: CaseIterable, Sendable {
    /// The whole sentences side by side, and the hint under them.
    case whole
    /// The shorter sentences side by side.
    case short
    /// The shorter sentences, the prediction before the hint on its line.
    case predictionBelow
  }

  /// The form on show, and whether the card is narrower than it.
  struct Layout: Equatable, Sendable {
    var form: Form
    var isCut: Bool
  }

  /// The layout the lines chose for the width they were given.
  struct LayoutKey: PreferenceKey {
    static let defaultValue: Layout? = nil

    static func reduce(value: inout Layout?, nextValue: () -> Layout?) {
      value = nextValue() ?? value
    }
  }

  private let captions: CurveChartCaptions?
  /// The one form to show, whatever fits: for measuring it.
  private let pinned: Form?
  @Environment(\.accessibilitySettings) private var settings

  public init(_ captions: CurveChartCaptions?) {
    self.captions = captions
    pinned = nil
  }

  init(_ captions: CurveChartCaptions?, pinned: Form) {
    self.captions = captions
    self.pinned = pinned
  }

  public var body: some View {
    Group {
      if let captions {
        if let pinned {
          lines(captions, Layout(form: pinned, isCut: false))
        } else {
          ViewThatFits(in: .horizontal) {
            ForEach(Form.allCases, id: \.self) { form in
              lines(captions, Layout(form: form, isCut: false))
            }
            // Narrower than every form: only here is a sentence cut.
            lines(captions, Layout(form: .predictionBelow, isCut: true))
          }
        }
      }
    }
    .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
  }

  private func lines(_ captions: CurveChartCaptions, _ layout: Layout) -> some View {
    let isShort = layout.form != .whole
    let prediction = isShort ? captions.shortPrediction : captions.prediction
    let now = isShort ? captions.shortNow : captions.now
    let isBelow = layout.form == .predictionBelow
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 16) {
        Text("\(Text(verbatim: captions.nowLabel).fontWeight(.semibold)) \(now)")
        .accessibilityLabel(Text(verbatim: "\(captions.nowLabel) \(captions.now)"))
        if !isBelow, let prediction {
          predictionText(prediction, spoken: captions.prediction)
        }
      }
      .font(Typography.secondary)
      .lineLimit(1)
      // A form that fits is laid out at its own width, never a point under it.
      .fixedSize(horizontal: !layout.isCut, vertical: false)
      .frame(height: Self.height / 2)
      HStack(spacing: 16) {
        if isBelow, let prediction {
          predictionText(prediction, spoken: captions.prediction)
            .font(Typography.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: !layout.isCut, vertical: false)
        }
        Text(verbatim: captions.hint)
          .font(Typography.caption)
          .foregroundStyle(
            captions.hintTone == .neutral
              ? AnyShapeStyle(.secondary)
              : AnyShapeStyle(Theme.color(for: captions.hintTone, settings))
          )
          .lineLimit(1)
          .truncationMode(.tail)
          // The hint takes what is left and asks for nothing: it is cut
          // before a form is given up for it.
          .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
      .frame(height: Self.height / 2)
    }
    .preference(key: LayoutKey.self, value: layout)
  }

  private func predictionText(_ shown: String, spoken: String?) -> some View {
    Text(verbatim: shown)
      .foregroundStyle(.secondary)
      .accessibilityLabel(Text(verbatim: spoken ?? shown))
  }
}

// MARK: - Parts

/// The actions of a point's accessibility element: the adjustable one for
/// the output and the two named ones for the temperature. Offered only
/// while the point can be moved: an action that does nothing must not be
/// announced.
private struct ChartPointActions: ViewModifier {
  let isOffered: Bool
  let nudge: (CurveInteraction.Nudge) -> Void

  func body(content: Content) -> some View {
    if isOffered {
      content
        .accessibilityAdjustableAction { direction in
          switch direction {
          case .increment: nudge(.up)
          case .decrement: nudge(.down)
          @unknown default: break
          }
        }
        .accessibilityAction(named: Text(verbatim: CurveChartAccessibility.warmerAction)) {
          nudge(.warmer)
        }
        .accessibilityAction(named: Text(verbatim: CurveChartAccessibility.coolerAction)) {
          nudge(.cooler)
        }
    } else {
      content
    }
  }
}

/// The row above the plot: the two axis titles and what the lines and
/// markers stand for.
///
/// It is one line and none of its words is cut short: where the chart is
/// too narrow for the spacing of the frames, as at the smallest window
/// with every item and the longer axis title, the items move closer.
struct ChartLegend: View {
  /// The room between the parts of the row, widest first.
  struct Spacing: Equatable, Sendable {
    /// Between two items.
    var items: CGFloat
    /// Between an axis title and the items, at least.
    var titles: CGFloat
    /// Between an item's swatch and its word.
    var swatch: CGFloat

    /// As the frames draw it.
    static let regular = Spacing(items: 10, titles: 8, swatch: 4)
    static let all = [
      regular, Spacing(items: 8, titles: 6, swatch: 4), Spacing(items: 6, titles: 5, swatch: 3),
    ]
  }

  let legend: CurveChartPresentation.Legend
  /// The dot in the legend is drawn as the one in the plot.
  let readingIsStale: Bool
  let palette: ChartPalette

  var body: some View {
    ViewThatFits(in: .horizontal) {
      ForEach(Spacing.all.indices, id: \.self) { index in
        row(Spacing.all[index])
      }
    }
  }

  /// The row at one spacing. Narrower than it asks for, its words are cut.
  func row(_ spacing: Spacing) -> some View {
    HStack(spacing: 0) {
      Text(verbatim: legend.leftTitle)
      Spacer(minLength: spacing.titles)
      HStack(spacing: spacing.items) {
        if legend.showsDeviceCurve {
          item(CurveChartCopy.deviceCurve, spacing) {
            Line()
              .stroke(palette.deviceLine, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
              .frame(width: 14, height: 1.5)
          }
        }
        item(legend.curve, spacing) {
          Rectangle().fill(palette.curve).frame(width: 12, height: 2)
        }
        if let deviceDot = legend.deviceDot {
          item(deviceDot, spacing) {
            Circle()
              .fill(palette.ink.opacity(readingIsStale ? ChartDrawing.staleOpacity : 1))
              .frame(width: 8, height: 8)
          }
        }
        if legend.showsAfterWrite {
          item(CurveChartCopy.afterWrite, spacing) {
            AfterWriteMarker(palette: palette, diameter: 8, centre: 2)
          }
        }
      }
      Spacer(minLength: spacing.titles)
      Text(verbatim: legend.rightTitle).foregroundStyle(palette.axisText)
    }
    .font(Typography.caption)
    .foregroundStyle(palette.label)
    .lineLimit(1)
  }

  private func item(
    _ text: String, _ spacing: Spacing, @ViewBuilder swatch: () -> some View
  ) -> some View {
    HStack(spacing: spacing.swatch) {
      swatch()
      Text(verbatim: text)
    }
  }
}

/// A horizontal line through the middle of its frame.
private struct Line: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: rect.minX, y: rect.midY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
    return path
  }
}

/// The prediction's marker: a ring with a dot in its centre, so it is told
/// from a curve point (a plain ring) and from the device's reading (a
/// filled dot) by shape.
private struct AfterWriteMarker: View {
  let palette: ChartPalette
  var diameter: CGFloat = 12
  var centre: CGFloat = 4

  var body: some View {
    ZStack {
      Circle().fill(palette.card)
      Circle().strokeBorder(palette.ink, lineWidth: 2)
      Circle().fill(palette.ink).frame(width: centre, height: centre)
    }
    .frame(width: diameter, height: diameter)
  }
}

/// Everything drawn above the canvas, in the plot's coordinates: the notes,
/// the points, the stop mark and the two markers. None of it takes pointer
/// events: the chart's one gesture finds the point under the pointer by
/// position, so the device's dot never hides a point from a click.
private struct ChartMarks: View {
  let geometry: ChartGeometry
  let presentation: CurveChartPresentation
  let selection: CurveSelection
  let style: CurveChartStyle
  let palette: ChartPalette

  private static let stopNoteHeight: CGFloat = 14
  private static let surroundingRing: CGFloat = 22

  var body: some View {
    let invalid = geometry.invalidSegments
    let blocked = Set(invalid.compactMap(\.upper))
    let squares =
      style.invalidPointsAreSquare ? Set(invalid.flatMap { [$0.lower, $0.upper] }) : []
    let count = min(geometry.curve.temperatures.count, geometry.curve.outputs.count)
    ZStack(alignment: .topLeading) {
      Color.clear
      if let note = presentation.latchNote {
        Text(verbatim: note)
          .font(Typography.caption)
          .foregroundStyle(palette.ink)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(palette.card, in: RoundedRectangle(cornerRadius: 4))
          .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(palette.grid, lineWidth: 1))
          .frame(maxWidth: 0.46 * geometry.size.width, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
          .padding(4)
      }
      if let note = presentation.stopNote {
        HStack(spacing: 4) {
          ToneSymbol(tone: .warning).font(.system(size: 10))
          Text(verbatim: note.text).fontWeight(.semibold)
        }
        .font(Typography.caption)
        .foregroundStyle(palette.warning)
        .padding(.horizontal, 4)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 3))
        .frame(height: Self.stopNoteHeight)
        .fixedSize()
        // The corner is the label's bottom left, 4 pt clear of the line's
        // end. An offset, so a label near an edge cannot shift the points.
        .offset(x: note.corner.x + 4, y: max(note.corner.y - Self.stopNoteHeight, 0))
      }
      ForEach(0..<count, id: \.self) { point in
        let isSelected = selection.selected == point
        let isDragged = selection.dragging == point
        PointMark(
          colour: blocked.contains(point) ? palette.blocked : palette.curve, card: palette.card,
          isSquare: squares.contains(point), isFilled: isSelected || isDragged,
          isSelected: isSelected,
          scale: style.scale(isHovered: selection.hovered == point, isDragged: isDragged)
        )
        .position(geometry.position(of: point))
        .zIndex(isSelected || isDragged ? 1 : 0)
      }
      if let mark = presentation.stopMark {
        RoundedRectangle(cornerRadius: 1.5)
          .fill(palette.ink)
          .frame(width: mark.width, height: mark.height)
          .position(x: mark.midX, y: mark.midY)
          .zIndex(2)
      }
      if let marker = presentation.afterWrite, !presentation.afterWriteSurroundsDot {
        AfterWriteMarker(palette: palette).position(marker).zIndex(3)
      }
      // Above the points: where the device is must stay visible.
      if let dot = presentation.deviceDot {
        Circle()
          .fill(
            palette.ink.opacity(presentation.readingIsStale ? ChartDrawing.staleOpacity : 1)
          )
          .frame(width: 10, height: 10)
          .background(Circle().fill(palette.card).frame(width: 14, height: 14))
          .position(dot)
          .zIndex(4)
      }
      // On the reading: the prediction is the ring around the dot, clear of
      // the dot's halo, and the dot is its centre.
      if let marker = presentation.afterWrite, presentation.afterWriteSurroundsDot {
        Circle()
          .strokeBorder(palette.ink, lineWidth: 2)
          .background(Circle().strokeBorder(palette.card, lineWidth: 4))
          .frame(width: Self.surroundingRing, height: Self.surroundingRing)
          .position(marker)
          .zIndex(5)
      }
    }
    .allowsHitTesting(false)
  }
}

/// One curve point: a ring, filled while selected or dragged, with the
/// selection's ring around it.
private struct PointMark: View {
  let colour: Color
  let card: Color
  let isSquare: Bool
  let isFilled: Bool
  let isSelected: Bool
  let scale: CGFloat

  private static let size: CGFloat = 12

  var body: some View {
    let shape = isSquare ? AnyShape(Rectangle()) : AnyShape(Circle())
    ZStack {
      if isSelected {
        // A 2 pt gap in the card's colour, then a 2 pt ring in the accent.
        Circle().fill(Color.accentColor).frame(width: 20, height: 20)
        Circle().fill(card).frame(width: 16, height: 16)
      }
      shape.fill(isFilled ? colour : card).frame(width: Self.size, height: Self.size)
      // Inside the 12 pt: a type-erased shape has no inner border of its own.
      shape.stroke(colour, lineWidth: 2).frame(width: Self.size - 2, height: Self.size - 2)
    }
    .frame(width: Self.size, height: Self.size)
    .scaleEffect(scale)
    // No animation where nothing scales: Reduce Motion.
    .animation(.easeOut(duration: 0.1), value: scale)
  }
}
