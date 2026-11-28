import CoreGraphics
import QuadroAppCore
import QuadroKit

/// Where a curve's points, axes and segments lie in the plot.
///
/// Temperatures and outputs are the device's raw integers (×0.01 °C,
/// ×0.01 %); positions are points in the plot, origin top left, x to the
/// right and y downwards. Points are indexed 0...15.
public struct ChartGeometry: Equatable, Sendable {
  /// What the fan-power axis reads beside one controller output.
  public enum RightTick: Equatable, Sendable {
    /// Fan power in ×0.01 %, above 0.
    case power(Int)
    /// 0 % fan power: the range gives 0 %, or the controller output is 0 %
    /// and the minimum is not held. That the fan stops in the second case is
    /// assumed, not observed, which is why labels read "may stop".
    case stop
    /// The minimum is above the maximum, or one of them is outside
    /// 0...100 %: there is no mapping to show.
    case unknown
  }

  /// A straight stretch of the line. `lower` and `upper` are the curve points
  /// at its ends; `nil` where it ends on the plot's edge (the flat run-in
  /// before point 0 and the run-out after the last point).
  public struct Segment: Equatable, Sendable {
    public var start: CGPoint
    public var end: CGPoint
    public var lower: Int?
    public var upper: Int?
  }

  /// The one label about stopping the chart carries. The view words it.
  public enum StopLabel: Equatable, Sendable {
    /// Some or all of the curve gives 0 % fan power: what the rules report
    /// as "can stop where the curve reaches 0 %". The point is the label's
    /// bottom-left corner: the left end of the first such stretch, above the
    /// curve points the label would otherwise cover.
    case mayStop(CGPoint)
    /// The maximum power is 0 %: what the rules report as "will not run".
    case doesNotRun
  }

  /// The controller outputs the horizontal grid lines stand at, top to
  /// bottom; `rightAxis` has one entry for each.
  public static let axisOutputs = [10000, 7500, 5000, 2500, 0]
  /// Side of the square around a point's centre that selects it.
  public static let hitSize: CGFloat = 24
  /// Points whose centres are at most this far apart share a place.
  public static let overlapDistance: CGFloat = 6

  private static let fullOutput = 10000
  private static let rangeStep = 500
  private static let rangeMargin = 200
  private static let mostTickIntervals = 14

  public let curve: Curve
  /// The startup temperature, ×0.01 °C.
  public let startup: Int
  /// The draft's fan setup: the fan-power axis is on its range.
  public let setup: FanSetup
  /// The setup the device holds; `nil` when there is none to compare with.
  public let deviceSetup: FanSetup?
  /// The size of the plot.
  public let size: CGSize
  /// The temperatures across the plot, ×0.01 °C, both ends multiples of 500
  /// unless a frozen range was given.
  public let range: ClosedRange<Int>

  /// `frozenRange` keeps the temperature axis still for the length of a
  /// drag; without it the range follows the curve.
  public init(
    curve: Curve, startup: Int, setup: FanSetup, deviceSetup: FanSetup? = nil, size: CGSize,
    frozenRange: ClosedRange<Int>? = nil
  ) {
    self.curve = curve
    self.startup = startup
    self.setup = setup
    self.deviceSetup = deviceSetup
    self.size = size
    self.range = frozenRange ?? Self.range(of: curve, startup: startup)
  }

  /// The curve's temperatures with 2 °C to spare, widened to whole 5 °C.
  /// The startup temperature counts only while it is in force.
  private static func range(of curve: Curve, startup: Int) -> ClosedRange<Int> {
    var coldest = curve.temperatures.min() ?? startup
    let warmest = curve.temperatures.max() ?? startup
    if isLatched(curve) { coldest = min(coldest, startup) }
    let low = floorDivide(coldest - rangeMargin, by: rangeStep) * rangeStep
    let high = -floorDivide(-(warmest + rangeMargin), by: rangeStep) * rangeStep
    return low...high
  }

  /// Point 0 at 0 %: the output stays 0 % until the sensor first passes the
  /// startup temperature.
  private static func isLatched(_ curve: Curve) -> Bool { curve.outputs.first == 0 }

  private var pointCount: Int { min(curve.temperatures.count, curve.outputs.count) }

  // MARK: Axes

  /// Where `temperature` lies across the plot; outside the range it is on the edge.
  public func x(_ temperature: Int) -> CGFloat {
    let span = range.upperBound - range.lowerBound
    guard span > 0 else { return 0 }
    let offset = min(max(temperature, range.lowerBound), range.upperBound) - range.lowerBound
    return CGFloat(offset) * size.width / CGFloat(span)
  }

  /// Where a controller `output` lies down the plot; outside 0...100 % it is on the edge.
  public func y(_ output: Int) -> CGFloat {
    let above = Self.fullOutput - min(max(output, 0), Self.fullOutput)
    return CGFloat(above) * size.height / CGFloat(Self.fullOutput)
  }

  /// The centre of curve point `point`, which must be one of the curve's.
  public func position(of point: Int) -> CGPoint {
    CGPoint(x: x(curve.temperatures[point]), y: y(curve.outputs[point]))
  }

  /// The place on the line at `temperature`: where a marker for a sensor
  /// reading belongs.
  public func positionOnCurve(at temperature: Int) -> CGPoint {
    CGPoint(x: x(temperature), y: y(CurveMath.output(of: curve, at: temperature)))
  }

  /// The temperatures of the vertical grid lines: every 5 °C, fewer on a
  /// range too wide for that many labels.
  public var xTicks: [Int] {
    let span = range.upperBound - range.lowerBound
    let step =
      [1, 2, 5, 10, 20, 50].map { $0 * Self.rangeStep }
      .first { span <= $0 * Self.mostTickIntervals } ?? span
    guard step > 0 else { return [range.lowerBound] }
    let first = -Self.floorDivide(-range.lowerBound, by: step) * step
    return Array(stride(from: first, through: range.upperBound, by: step))
  }

  // MARK: Fan power

  /// Whether hold minimum power is on in the draft. Its effect at a
  /// controller output of 0 % is assumed, not observed, so the view needs
  /// the fact as well as the mapping.
  public var holdsMinimum: Bool { setup.holdMinPower }

  /// The draft's minimum or maximum power differs from the device's: the
  /// fan-power axis then reads the draft's range, and a value the device
  /// reports does not belong on it.
  public var axisIsDraftRange: Bool {
    guard let deviceSetup else { return false }
    return setup.minPower != deviceSetup.minPower || setup.maxPower != deviceSetup.maxPower
  }

  private var powerRangeIsValid: Bool {
    let percent = 0...Self.fullOutput
    return setup.minPower <= setup.maxPower && percent.contains(setup.minPower)
      && percent.contains(setup.maxPower)
  }

  /// A controller output of 0 % with no minimum held above 0 %: the case in
  /// which the rules warn that the fan can stop. The observed mapping gives
  /// minimum power there; that the fan stops instead is assumed, not
  /// observed.
  private func isUnheldZero(_ output: Int) -> Bool {
    output <= 0 && !(setup.holdMinPower && setup.minPower > 0)
  }

  /// min + output × (max − min) / 100 %, and 0 where the fan is taken
  /// to stop (`isUnheldZero`). Halves round up, as the simulated device
  /// rounds.
  private func rawFanPower(at output: Int) -> Int {
    if isUnheldZero(output) { return 0 }
    let rise = output * (setup.maxPower - setup.minPower)
    let (quotient, remainder) = (2 * rise + Self.fullOutput).quotientAndRemainder(
      dividingBy: 2 * Self.fullOutput)
    return setup.minPower + (remainder < 0 ? quotient - 1 : quotient)
  }

  /// The fan power the draft's setup gives at a controller `output`, which
  /// is read as 0 % below 0 and as 100 % above.
  public func fanPower(at output: Int) -> RightTick {
    guard powerRangeIsValid else { return .unknown }
    let power = rawFanPower(at: min(max(output, 0), Self.fullOutput))
    return power <= 0 ? .stop : .power(power)
  }

  /// The fan-power axis, one entry for each of `axisOutputs`.
  public var rightAxis: [RightTick] { Self.axisOutputs.map(fanPower(at:)) }

  // MARK: The line and its marked stretches

  /// The curve from the plot's left edge to its right: flat up to point 0
  /// and flat from the last point on.
  public var line: [CGPoint] {
    let points = (0..<pointCount).map(position(of:))
    guard let first = points.first, let last = points.last else { return [] }
    return [CGPoint(x: 0, y: first.y)] + points + [CGPoint(x: size.width, y: last.y)]
  }

  /// The stretches whose two ends both satisfy `holds`, with the run-in and
  /// the run-out, whose one end decides.
  private func stretches(where holds: (Int) -> Bool) -> [Segment] {
    let count = pointCount
    guard count > 0 else { return [] }
    var segments: [Segment] = []
    let first = position(of: 0)
    if holds(0) {
      segments.append(
        Segment(start: CGPoint(x: 0, y: first.y), end: first, lower: nil, upper: 0))
    }
    for point in 1..<count where holds(point - 1) && holds(point) {
      segments.append(
        Segment(
          start: position(of: point - 1), end: position(of: point), lower: point - 1,
          upper: point))
    }
    let last = position(of: count - 1)
    if holds(count - 1) {
      segments.append(
        Segment(start: last, end: CGPoint(x: size.width, y: last.y), lower: count - 1, upper: nil))
    }
    return segments
  }

  /// An unheld 0 % counts whatever the power range is; the mapping counts
  /// only while the range is one it can be computed on.
  private func stops(at point: Int) -> Bool {
    let output = curve.outputs[point]
    return isUnheldZero(output) || (powerRangeIsValid && rawFanPower(at: output) <= 0)
  }

  /// The stretches of the line on which the fan is taken to get 0 % power:
  /// the mapping gives 0 %, or the controller output is 0 % and the minimum
  /// is not held (assumed).
  public var stopSegments: [Segment] { stretches(where: stops(at:)) }

  /// The stretches on which the controller output is 0 %, whatever the
  /// setup makes of it. With `holdsMinimum` these are where the fan stops if
  /// the hold does not do what it is assumed to.
  public var zeroOutputSegments: [Segment] { stretches { curve.outputs[$0] <= 0 } }

  /// The stretches that run backwards: `upper` is colder than `lower`.
  public var invalidSegments: [Segment] {
    (0..<pointCount).dropFirst().compactMap { point in
      guard curve.temperatures[point] < curve.temperatures[point - 1] else { return nil }
      return Segment(
        start: position(of: point - 1), end: position(of: point), lower: point - 1, upper: point)
    }
  }

  /// Agrees with `Rules.check` for a fan in curve mode: `.doesNotRun` where
  /// it finds `willNotRun`, otherwise `.mayStop` where it finds
  /// `canStop(.curveReachesZero)`.
  public var stopLabel: StopLabel? {
    if setup.maxPower == 0 { return .doesNotRun }
    guard let firstStopped = (0..<pointCount).first(where: stops(at:)) else { return nil }
    let left = stopSegments.first?.start.x ?? position(of: firstStopped).x
    // The label is about a sixth of the plot wide. It stands 5 % above the
    // highest point in that reach, so it does not sit on the line.
    let reachStart = left - 0.02 * size.width
    let reachEnd = left + 0.16 * size.width
    let highest =
      (0..<pointCount).filter {
        let x = position(of: $0).x
        return x >= reachStart && x <= reachEnd
      }
      .map { curve.outputs[$0] }.max() ?? 0
    return .mayStop(CGPoint(x: left, y: y(max(highest, 0) + 500)))
  }

  /// How far from the left edge the startup temperature lies; `nil` unless
  /// point 0's output is 0 %, the only case in which it is in force.
  public var latchWidth: CGFloat? { Self.isLatched(curve) ? x(startup) : nil }

  // MARK: Hit testing

  /// The point whose 24 pt square holds `location`. The nearest centre
  /// wins; of equally near ones the selected point, else the highest index,
  /// which is the one drawn on top.
  public func hit(_ location: CGPoint, selected: Int?) -> Int? {
    let reach = Self.hitSize / 2
    var best: (point: Int, distance: CGFloat)?
    for point in 0..<pointCount {
      let centre = position(of: point)
      let dx = location.x - centre.x
      let dy = location.y - centre.y
      guard abs(dx) <= reach, abs(dy) <= reach else { continue }
      let distance = dx * dx + dy * dy
      if let best {
        if distance > best.distance { continue }
        if distance == best.distance && best.point == selected { continue }
      }
      best = (point, distance)
    }
    return best?.point
  }

  /// The points that share `point`'s place, itself included, ascending.
  /// Empty when `point` is not one of the curve's.
  public func overlapping(_ point: Int) -> [Int] {
    guard (0..<pointCount).contains(point) else { return [] }
    let centre = position(of: point)
    return (0..<pointCount).filter {
      let other = position(of: $0)
      let dx = other.x - centre.x
      let dy = other.y - centre.y
      return dx * dx + dy * dy <= Self.overlapDistance * Self.overlapDistance
    }
  }

  /// The point a click on the already selected `point` moves the selection
  /// to: the next of its pile in index order, wrapping; `point` itself when
  /// it stands alone. The pile is every point reached through overlaps, so
  /// a chain of points is cycled through once each, whichever is clicked.
  public func nextOverlapping(after point: Int) -> Int {
    var pile = Set(overlapping(point))
    var unvisited = pile.subtracting([point])
    while let member = unvisited.popFirst() {
      let found = Set(overlapping(member)).subtracting(pile)
      pile.formUnion(found)
      unvisited.formUnion(found)
    }
    let ordered = pile.sorted()
    guard let index = ordered.firstIndex(of: point) else { return point }
    return ordered[(index + 1) % ordered.count]
  }

  /// `dividend / divisor` rounded towards negative infinity; `divisor` is positive.
  private static func floorDivide(_ dividend: Int, by divisor: Int) -> Int {
    let (quotient, remainder) = dividend.quotientAndRemainder(dividingBy: divisor)
    return remainder < 0 ? quotient - 1 : quotient
  }
}
