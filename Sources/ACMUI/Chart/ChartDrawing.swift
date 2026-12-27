import AppKit
import QuadroAppCore
import QuadroKit
import SwiftUI

// MARK: - Style

/// What the accessibility display settings change in the drawing.
public struct CurveChartStyle: Equatable, Sendable {
  /// The dash of a segment that runs backwards; empty for a solid line.
  /// Differentiate Without Colour dashes it, so red is not its only mark.
  public var invalidDash: [CGFloat]
  /// The two points of such a segment are drawn as squares.
  public var invalidPointsAreSquare: Bool
  /// How much a point grows under the pointer and while dragged. Reduce
  /// Motion leaves both at 1.
  public var hoverScale: CGFloat
  public var dragScale: CGFloat

  public static func make(_ settings: DisplayAccommodations) -> CurveChartStyle {
    CurveChartStyle(
      invalidDash: settings.differentiate ? [3, 2] : [],
      invalidPointsAreSquare: settings.differentiate,
      hoverScale: settings.reduceMotion ? 1 : 1.25,
      dragScale: settings.reduceMotion ? 1 : 1.4)
  }

  public func scale(isHovered: Bool, isDragged: Bool) -> CGFloat {
    if isDragged { return dragScale }
    return isHovered ? hoverScale : 1
  }
}

// MARK: - Drawing

/// The colours of the drawing, with what Increase Contrast and Reduce
/// Transparency make of them.
struct ChartPalette: Sendable {
  let curve = Theme.curve
  let card = Theme.card
  let warning = Theme.warning
  let ink = Color.primary
  let label = Color.secondary
  let hatch = Color(nsColor: .tertiarySystemFill)
  var fill: Color
  var axisText: Color
  var deviceLine: Color
  var blocked: Color
  var grid: Color

  init(_ settings: DisplayAccommodations) {
    fill = Theme.curveFill(settings)
    axisText = Theme.axisText(settings)
    deviceLine = Theme.deviceLine(settings)
    blocked = Theme.blocked(settings)
    grid = settings.increaseContrast ? .secondary : Color(nsColor: .separatorColor)
  }
}

/// What the `Canvas` draws: grid, axis labels, the latch region, the area,
/// the lines and the guides. Points and markers are views above it.
struct ChartDrawing: Sendable {
  var geometry: ChartGeometry
  var presentation: CurveChartPresentation
  /// The curve Auto Setup would fill in, on the draft's axes; empty
  /// without one.
  var preview: [CGPoint]
  var style: CurveChartStyle
  var palette: ChartPalette
  var locale: Locale

  /// The room beside and below the plot that the axis labels stand in.
  static let sideInset = Metrics.plotSideInset
  static let axisHeight: CGFloat = 24
  /// How strongly a reading that is no longer renewed is drawn.
  static let staleOpacity = 0.5
  /// How far above the plot the canvas reaches: the labels of the top grid
  /// line stand half above it.
  static let topOverhang: CGFloat = 8
  /// From one line of a label to the next.
  private static let lineHeight: CGFloat = 13
  /// How far over its grid line a wide tick stands.
  static let wideTickLift: CGFloat = 4

  /// Where a tick of the fan-power axis is drawn, for the grid line at `y`
  /// of a plot `plotWidth` wide, and which point of its text is put there.
  /// A tick stands beside the plot, centred on its line. A wide one has no
  /// room there: it ends where that room ends and stands over its line,
  /// clear of the line and of what is written under the plot.
  static func tickPlace(isWide: Bool, y: CGFloat, plotWidth: CGFloat) -> (
    point: CGPoint, anchor: UnitPoint
  ) {
    isWide
      ? (CGPoint(x: plotWidth + sideInset, y: y - wideTickLift), .bottomTrailing)
      : (CGPoint(x: plotWidth + 4, y: y), .leading)
  }

  /// `curve` from the plot's left edge to its right, on the axes of
  /// `geometry`, which do not move for it; empty without a curve.
  static func previewLine(of curve: Curve?, on geometry: ChartGeometry) -> [CGPoint] {
    guard let curve else { return [] }
    return ChartGeometry(
      curve: curve, startup: geometry.startup, setup: geometry.setup, size: geometry.size,
      frozenRange: geometry.range
    ).line
  }

  func draw(in context: inout GraphicsContext) {
    context.translateBy(x: Self.sideInset, y: Self.topOverhang)
    drawGrid(in: &context)
    drawLatch(in: &context)
    drawCurves(in: &context)
    let dotted = StrokeStyle(lineWidth: 1, dash: [2, 3])
    let reading = palette.ink.opacity(presentation.readingIsStale ? Self.staleOpacity : 1)
    for guide in presentation.guides {
      context.stroke(path(guide), with: .color(reading), style: dotted)
    }
    if let guide = presentation.predictionGuide {
      context.stroke(path(guide), with: .color(palette.ink), style: dotted)
    }
    drawWideTicks(in: &context)
  }

  private var size: CGSize { geometry.size }

  private func path(_ points: [CGPoint]) -> Path {
    var path = Path()
    path.addLines(points)
    return path
  }

  private func path(_ segments: [ChartGeometry.Segment]) -> Path {
    var path = Path()
    for segment in segments {
      path.move(to: segment.start)
      path.addLine(to: segment.end)
    }
    return path
  }

  private func label(_ text: String, _ colour: Color, bold: Bool = false) -> Text {
    Text(verbatim: text)
      .font(Typography.caption.weight(bold ? .bold : .regular).monospacedDigit())
      .foregroundStyle(colour)
  }

  /// The curve's line. Where a segment that runs backwards is dashed, the
  /// line leaves it out: drawn under the dashes it would fill their gaps.
  private func solidLine(_ line: [CGPoint]) -> Path {
    guard !style.invalidDash.isEmpty else { return path(line) }
    let dashed = geometry.invalidSegments
    var solid = Path()
    for (start, end) in zip(line, line.dropFirst())
    where !dashed.contains(where: { $0.start == start && $0.end == end }) {
      solid.move(to: start)
      solid.addLine(to: end)
    }
    return solid
  }

  private func drawGrid(in context: inout GraphicsContext) {
    var lines = Path()
    for (output, tick) in zip(ChartGeometry.axisOutputs, presentation.rightTicks) {
      let y = geometry.y(output)
      lines.move(to: CGPoint(x: 0, y: y))
      lines.addLine(to: CGPoint(x: size.width, y: y))
      let left = FieldFormat.percent.string(output, locale: locale)
      context.draw(label(left, palette.label), at: CGPoint(x: -6, y: y), anchor: .trailing)
      // A wide tick reaches into the plot and is drawn after all of it.
      guard !tick.isWide else { continue }
      let colour = tick.isStop ? palette.warning : palette.axisText
      let place = Self.tickPlace(isWide: false, y: y, plotWidth: size.width)
      context.draw(
        label(tick.text, colour, bold: tick.isStop), at: place.point, anchor: place.anchor)
      if let above = tick.above {
        context.draw(
          label(above, colour, bold: tick.isStop),
          at: CGPoint(x: place.point.x, y: place.point.y - Self.lineHeight),
          anchor: place.anchor)
      }
    }
    for temperature in geometry.xTicks {
      let x = geometry.x(temperature)
      lines.move(to: CGPoint(x: x, y: 0))
      lines.addLine(to: CGPoint(x: x, y: size.height))
      // The ticks are whole degrees: the range's ends are multiples of 5 °C.
      let degrees = CurveChartCopy.shown(
        FieldFormat.integer.string(temperature / 100, locale: locale))
      context.draw(
        label(degrees, palette.label), at: CGPoint(x: x, y: size.height + 4), anchor: .top)
    }
    context.stroke(lines, with: .color(palette.grid), lineWidth: 1)
    context.draw(
      label(CurveChartCopy.unit, palette.label),
      at: CGPoint(x: size.width + 12, y: size.height + 4), anchor: .topLeading)
  }

  /// The ticks of the fan-power axis that reach into the plot, over
  /// everything else there: under the curve's fill, which is opaque for
  /// some display settings, the part of "may stop" inside the plot would
  /// be lost and the axis would read "stop".
  private func drawWideTicks(in context: inout GraphicsContext) {
    for (output, tick) in zip(ChartGeometry.axisOutputs, presentation.rightTicks)
    where tick.isWide {
      let place = Self.tickPlace(isWide: true, y: geometry.y(output), plotWidth: size.width)
      context.draw(
        label(tick.text, tick.isStop ? palette.warning : palette.axisText, bold: tick.isStop),
        at: place.point, anchor: place.anchor)
    }
  }

  /// Hatching over the temperatures below the startup temperature, while
  /// that is in force.
  private func drawLatch(in context: inout GraphicsContext) {
    guard let width = geometry.latchWidth, width > 0 else { return }
    var hatched = context
    hatched.clip(to: Path(CGRect(x: 0, y: 0, width: width, height: size.height)))
    var stripes = Path()
    // Stripes 4 pt wide, 8 pt apart, falling to the right.
    let spacing: CGFloat = 8 * 2.0.squareRoot()
    for offset in stride(from: -size.height, through: width, by: spacing) {
      stripes.move(to: CGPoint(x: offset, y: 0))
      stripes.addLine(to: CGPoint(x: offset + size.height, y: size.height))
    }
    hatched.stroke(stripes, with: .color(palette.hatch), lineWidth: 4)
    context.stroke(
      path([CGPoint(x: width, y: 0), CGPoint(x: width, y: size.height)]),
      with: .color(palette.label), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
  }

  private func drawCurves(in context: inout GraphicsContext) {
    let line = geometry.line
    var area = path(line)
    area.addLine(to: CGPoint(x: size.width, y: size.height))
    area.addLine(to: CGPoint(x: 0, y: size.height))
    area.closeSubpath()
    context.fill(area, with: .color(palette.fill))
    context.stroke(
      path(presentation.deviceLine), with: .color(palette.deviceLine),
      style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
    if !preview.isEmpty {
      context.stroke(
        path(preview), with: .color(.accentColor),
        style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
      // The line runs in from and out to the plot's edges; the points are
      // what lies between.
      for point in preview.dropFirst().dropLast() {
        context.fill(
          Path(ellipseIn: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)),
          with: .color(.accentColor))
      }
    }
    context.stroke(
      solidLine(line), with: .color(palette.curve),
      style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    context.stroke(path(geometry.stopSegments), with: .color(palette.warning), lineWidth: 5)
    context.stroke(
      path(geometry.invalidSegments), with: .color(palette.blocked),
      style: StrokeStyle(lineWidth: 3, dash: style.invalidDash))
  }
}
