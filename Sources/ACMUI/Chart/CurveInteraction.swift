import CoreGraphics
import QuadroAppCore
import QuadroKit

/// The values a curve point takes after a drag step or a nudge, raw
/// (×0.01 °C, ×0.01 %).
public struct PointMove: Equatable, Sendable {
  public var temperature: Int
  public var output: Int
  /// The neighbouring point whose temperature the move reached and could
  /// not pass, as far as the display tells them apart; `nil` when it moved
  /// freely or was held by the field's limit.
  public var stoppedAt: Int?

  public init(temperature: Int, output: Int, stoppedAt: Int?) {
    self.temperature = temperature
    self.output = output
    self.stoppedAt = stoppedAt
  }
}

/// Moving a curve point by pointer or keys.
public enum CurveInteraction {
  /// The key that nudges the selected point.
  public enum Nudge: Equatable, Sendable { case warmer, cooler, up, down }

  /// The points of a curve.
  public static let pointCount = 16
  /// One nudge: 0.1 °C and 1 %, raw. A drag stores multiples of the same.
  public static let temperatureStep = 10
  public static let outputStep = 100
  /// With Shift a nudge is ten steps.
  public static let coarseFactor = 10
  /// With Option a drag moves the point a fifth as far as the pointer.
  public static let fineFactor = 0.2

  private static let outputs = 0...10000

  /// What a pointer movement of `translation` adds to a dragged point's
  /// free position on a plot of size `plot` showing `range`. `translation`
  /// is the movement since the last event, so `fine` can change mid-drag.
  public static func delta(
    translation: CGSize, plot: CGSize, range: ClosedRange<Int>, fine: Bool
  ) -> (temperature: Double, output: Double) {
    guard plot.width > 0, plot.height > 0 else { return (0, 0) }
    let factor = fine ? fineFactor : 1
    let span = Double(range.upperBound - range.lowerBound)
    let temperature = Double(translation.width) / Double(plot.width) * span * factor
    // The plot's y runs downwards.
    let output =
      -Double(translation.height) / Double(plot.height) * Double(outputs.upperBound) * factor
    // A sum that has once taken in a value that is not a number never recovers.
    guard temperature.isFinite, output.isFinite else { return (0, 0) }
    return (temperature, output)
  }

  /// The values to store for `point` when the pointer has carried it to
  /// `free`. The caller keeps `free` as the sum of all deltas and never
  /// replaces it by the result, so a point held at a neighbour leaves it
  /// only when the pointer is back on its own side.
  ///
  /// The temperature is rounded to 0.1 °C and kept between the neighbours'
  /// temperatures (the field's limits at the two ends), the output rounded
  /// to 1 % and kept in 0...100 %. A neighbour off the 0.1 °C grid is
  /// reached exactly, never passed by the rounding.
  ///
  /// A value that would be shown as the same text as the stored one is not
  /// replaced, so a drag that does not move the point changes nothing and a
  /// drag along one axis leaves the other as it is.
  ///
  /// On a curve that already decreases, a move can add another decreasing
  /// pair; the rules block the write until the curve is in order.
  public static func drag(
    point: Int, in curve: Curve, free: (temperature: Double, output: Double)
  ) -> PointMove {
    var move = PointMove(
      temperature: curve.temperatures[point], output: curve.outputs[point], stoppedAt: nil)
    if let wanted = rounded(
      free.temperature, to: temperatureStep, within: FieldFormat.temperature.rawRange)
    {
      (move.temperature, move.stoppedAt) = settled(wanted, point: point, in: curve)
    }
    // Rounded within what the field holds, so that a stored value above
    // 100 % is recognised before the result is brought into 0...100 %.
    if let asked = rounded(free.output, to: outputStep, within: FieldFormat.percent.rawRange),
      !FieldFormat.percent.displaysSame(asked, move.output)
    {
      move.output = settled(output: min(asked, outputs.upperBound), from: move.output)
    }
    return move
  }

  /// The values to store for `point` moved by `temperature` and `output`
  /// raw steps from what it holds, with the limits of a drag. An axis that
  /// is not moved keeps its value as it is, and so does one whose new value
  /// would be shown as the same text.
  public static func nudge(point: Int, in curve: Curve, temperature: Int, output: Int) -> PointMove
  {
    var move = PointMove(
      temperature: curve.temperatures[point], output: curve.outputs[point], stoppedAt: nil)
    if temperature != 0 {
      (move.temperature, move.stoppedAt) = settled(
        move.temperature + temperature, point: point, in: curve)
    }
    if output != 0 {
      let wanted = min(max(move.output + output, outputs.lowerBound), outputs.upperBound)
      move.output = settled(output: wanted, from: move.output)
    }
    return move
  }

  /// The raw steps of one press of a nudge key: ±0.1 °C or ±1 %, tenfold with Shift.
  public static func step(_ nudge: Nudge, shift: Bool) -> (temperature: Int, output: Int) {
    let factor = shift ? coarseFactor : 1
    return switch nudge {
    case .warmer: (temperatureStep * factor, 0)
    case .cooler: (-temperatureStep * factor, 0)
    case .up: (0, outputStep * factor)
    case .down: (0, -outputStep * factor)
    }
  }

  /// The point Space (`backwards`: ⇧Space) selects after `selected`,
  /// wrapping; the first point when none is selected.
  public static func next(after selected: Int?, backwards: Bool) -> Int {
    guard let selected else { return 0 }
    return (selected + (backwards ? pointCount - 1 : 1)) % pointCount
  }

  /// `value` on the grid of `step`, halves away from zero, inside `limits`;
  /// `nil` when it is not a number.
  private static func rounded(_ value: Double, to step: Int, within limits: ClosedRange<Int>)
    -> Int?
  {
    guard value.isFinite else { return nil }
    // Clamped before the conversion: a far-off pointer must not overflow Int.
    let near = min(max(value, Double(limits.lowerBound)), Double(limits.upperBound))
    let onGrid = Int((near / Double(step)).rounded()) * step
    return min(max(onGrid, limits.lowerBound), limits.upperBound)
  }

  /// `wanted`, unless it reads the same as the stored output.
  private static func settled(output wanted: Int, from stored: Int) -> Int {
    FieldFormat.percent.displaysSame(wanted, stored) ? stored : wanted
  }

  /// The temperature to store for `point` when `wanted` is asked for: held
  /// between the neighbours, and the stored one when the result, or what
  /// was asked for, reads the same as it. A neighbour is named only while
  /// the point reads as being at its temperature.
  private static func settled(_ wanted: Int, point: Int, in curve: Curve)
    -> (Int, stoppedAt: Int?)
  {
    let format = FieldFormat.temperature
    let stored = curve.temperatures[point]
    var (temperature, stoppedAt) = held(wanted, point: point, in: curve)
    if format.displaysSame(wanted, stored) || format.displaysSame(temperature, stored) {
      temperature = stored
    }
    if let neighbour = stoppedAt,
      !format.displaysSame(curve.temperatures[neighbour], temperature)
    {
      stoppedAt = nil
    }
    return (temperature, stoppedAt)
  }

  /// `wanted` kept between the temperatures of `point`'s neighbours, and
  /// the neighbour it reached or would have passed.
  private static func held(_ wanted: Int, point: Int, in curve: Curve) -> (Int, stoppedAt: Int?) {
    let temperatures = curve.temperatures
    // The ends are the last temperatures the field takes when typed, so
    // the chart stores nothing its own field would refuse.
    let limits = FieldCommit.shownRange(of: .temperature)
    var lower: (temperature: Int, point: Int?) =
      point > 0 ? (temperatures[point - 1], point - 1) : (limits.lowerBound, nil)
    var upper: (temperature: Int, point: Int?) =
      point + 1 < temperatures.count
      ? (temperatures[point + 1], point + 1) : (limits.upperBound, nil)
    // A device can hold a temperature beyond those ends. An end point
    // beside such a neighbour stays in order with it.
    if upper.point == nil, lower.point != nil {
      upper.temperature = max(upper.temperature, lower.temperature)
    }
    if lower.point == nil, upper.point != nil {
      lower.temperature = min(lower.temperature, upper.temperature)
    }
    // Neighbours out of order (a curve that already decreases): the point
    // stays between the two, whichever way round they are.
    if lower.temperature > upper.temperature { swap(&lower, &upper) }
    let stored = min(max(wanted, lower.temperature), upper.temperature)
    let stoppedAt =
      (wanted >= upper.temperature ? upper.point : nil)
      ?? (wanted <= lower.temperature ? lower.point : nil)
    return (stored, stoppedAt)
  }
}
