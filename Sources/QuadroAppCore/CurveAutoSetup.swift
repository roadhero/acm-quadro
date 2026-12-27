import Foundation
import QuadroKit

/// How an auto-setup curve bends between its two end points.
public struct CurveShape: Equatable, Sendable {
  public enum Bend: Equatable, Sendable {
    /// Convex: the output rises slowly at first.
    case slowStart
    /// Concave: the output rises quickly at first.
    case fastStart
  }

  public static let exponentRange = 100...300

  private static let linearExponent = 100
  /// Exponent hundredths from the slider's centre to either end.
  private static let sliderSpan = 200

  public var bend: Bend
  /// 100...300, kept inside that range; 100 is a straight line.
  public var exponentHundredths: Int {
    didSet { exponentHundredths = Self.clamped(exponentHundredths) }
  }

  public init(bend: Bend, exponentHundredths: Int) {
    self.bend = bend
    self.exponentHundredths = Self.clamped(exponentHundredths)
  }

  /// -1 (gentle) ... 0 (linear) ... +1 (aggressive); values outside are
  /// clamped.
  public init(slider: Double) {
    let position = slider.isNaN ? 0 : min(max(slider, -1), 1)
    self.init(
      bend: position > 0 ? .fastStart : .slowStart,
      exponentHundredths: Self.linearExponent
        + Int((abs(position) * Double(Self.sliderSpan)).rounded()))
  }

  public var slider: Double {
    let distance = Double(exponentHundredths - Self.linearExponent) / Double(Self.sliderSpan)
    return bend == .fastStart ? distance : -distance
  }

  private static func clamped(_ exponentHundredths: Int) -> Int {
    min(max(exponentHundredths, exponentRange.lowerBound), exponentRange.upperBound)
  }
}

public struct AutoSetupInput: Equatable, Sendable {
  public var shape: CurveShape
  public var minTemperature: Int  // ×0.01 °C
  public var maxTemperature: Int  // ×0.01 °C
  public var minPower: Int  // ×0.01 %
  public var maxPower: Int  // ×0.01 %

  public init(
    shape: CurveShape, minTemperature: Int, maxTemperature: Int, minPower: Int, maxPower: Int
  ) {
    self.shape = shape
    self.minTemperature = minTemperature
    self.maxTemperature = maxTemperature
    self.minPower = minPower
    self.maxPower = maxPower
  }
}

public struct AutoSetupResult: Equatable, Sendable {
  public var curve: Curve
  public var startupTemperature: Int  // ×0.01 °C
}

public enum AutoSetupRejection: Error, Equatable, Sendable {
  /// The minimum temperature is not below the maximum.
  case temperatureRangeEmpty
  /// The minimum power is above the maximum. Equal powers are a flat curve.
  case powerRangeInverted
  /// A temperature outside the signed 16-bit field.
  case temperatureOutOfField
  /// A power outside 0...10000.
  case powerOutOfRange
}

/// The curve an auto setup gives for a temperature range, a power range and
/// a shape.
public enum CurveAutoSetup {
  private static let points = 16
  private static let temperatureField = Int(Int16.min)...Int(Int16.max)
  private static let percent = 0...10000
  /// The startup temperature lies this fraction of the span above the minimum.
  private static let startupFraction = 0.1

  /// The order of the floating-point operations and the truncation are part
  /// of the result (25.00 + 4 × 2.70 °C is stored as 3579): changing either
  /// changes stored values.
  public static func generate(_ input: AutoSetupInput) throws(AutoSetupRejection)
    -> AutoSetupResult
  {
    guard temperatureField.contains(input.minTemperature),
      temperatureField.contains(input.maxTemperature)
    else { throw .temperatureOutOfField }
    guard percent.contains(input.minPower), percent.contains(input.maxPower) else {
      throw .powerOutOfRange
    }
    guard input.minTemperature < input.maxTemperature else { throw .temperatureRangeEmpty }
    guard input.minPower <= input.maxPower else { throw .powerRangeInverted }

    let last = points - 1
    let k = Double(input.shape.exponentHundredths) / 100
    let lo = Double(input.minTemperature) / 100
    let hi = Double(input.maxTemperature) / 100

    var temperatures = (0..<points).map { i in
      Int((lo + Double(i) * ((hi - lo) / Double(last))) * 100)
    }
    // The end points are the inputs themselves, whatever the truncation
    // above would make of them.
    temperatures[0] = input.minTemperature
    temperatures[last] = input.maxTemperature

    let outputs = (0..<points).map { i in
      let x = Double(i) / Double(last)
      let f = input.shape.bend == .slowStart ? pow(x, k) : 1 - pow(1 - x, k)
      return Int(Double(input.minPower) + Double(input.maxPower - input.minPower) * f)
    }

    // Single precision is part of the result too: changing it changes
    // stored values.
    let startupTemperature = Int(Double(Float(lo + (hi - lo) * startupFraction)) * 100)

    return AutoSetupResult(
      curve: Curve(temperatures: temperatures, outputs: outputs),
      startupTemperature: startupTemperature)
  }
}

public enum CurveMath {
  /// The output of `curve` at `temperature`, both in raw device units:
  /// linear between neighbouring points, the first point's output at or
  /// below its temperature, the last point's at or above its temperature.
  ///
  /// Rounding: the interpolated value is rounded to the nearest integer,
  /// an exact half upwards, as `SimulatedQuadro` does. Where two points
  /// share a temperature the later one counts at that temperature and
  /// above it; but where the curve's first points share one, the first
  /// point's output is returned at exactly that temperature, and the
  /// later one's only above it. An empty curve gives 0.
  public static func output(of curve: Curve, at temperature: Int) -> Int {
    let points = zip(curve.temperatures, curve.outputs).map { (temperature: $0, output: $1) }
    guard let first = points.first, let last = points.last else { return 0 }
    if temperature <= first.temperature { return first.output }
    if temperature >= last.temperature { return last.output }
    for (low, high) in zip(points, points.dropFirst())
    where low.temperature <= temperature && temperature < high.temperature {
      let rise = (high.output - low.output) * (temperature - low.temperature)
      return low.output + divideRounding(rise, by: high.temperature - low.temperature)
    }
    // Temperatures out of order: no segment holds the value.
    return last.output
  }

  /// `dividend / divisor` rounded to nearest, halves up; `divisor` is positive.
  private static func divideRounding(_ dividend: Int, by divisor: Int) -> Int {
    let (quotient, remainder) = (2 * dividend + divisor).quotientAndRemainder(
      dividingBy: 2 * divisor)
    return remainder < 0 ? quotient - 1 : quotient
  }
}
