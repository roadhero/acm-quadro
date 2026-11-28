import CoreGraphics
import Foundation
import QuadroAppCore
import QuadroKit

/// One curve point as assistive technology meets it: a 24 pt element on the
/// point, with what it is called and what it holds.
public struct ChartPointElement: Equatable, Identifiable, Sendable {
  /// The point, 0-based.
  public var id: Int
  /// In the plot's coordinates, centred on the point.
  public var frame: CGRect
  /// "Point 8 of 16".
  public var label: String
  /// "38.9 degrees, 48 percent controller output", then what is wrong
  /// with the point, then "changed, not yet written" for one that differs
  /// from the device's.
  public var value: String
  /// The point differs from what the device holds.
  public var isChanged: Bool
  /// The point is colder than the one before it, which blocks writing.
  public var isInvalid: Bool

  public init(
    id: Int, frame: CGRect, label: String, value: String, isChanged: Bool, isInvalid: Bool
  ) {
    self.id = id
    self.frame = frame
    self.label = label
    self.value = value
    self.isChanged = isChanged
    self.isInvalid = isInvalid
  }
}

/// What the chart says to assistive technology. The drawing is hidden from
/// it; these elements stand in for the points.
public enum CurveChartAccessibility {
  public static let changedRotor = "Changed points"
  public static let invalidRotor = "Invalid points"
  /// The two named actions of a point. Its adjustable action moves the
  /// output by 1 %.
  public static let warmerAction = "Warmer by 0.1 degrees"
  public static let coolerAction = "Cooler by 0.1 degrees"
  /// Added to the value of a point that is out of order, which the
  /// drawing shows in the blocked colour.
  public static let invalidNote = "temperature below the point before it"

  /// "Curve chart, 16 points".
  public static func containerLabel(pointCount: Int) -> String {
    "Curve chart, \(pointCount) points"
  }

  /// One element per point of `curve`, in order. `deviceCurve` is what the
  /// device holds for the same fan; `nil` marks no point as changed.
  public static func elements(
    geometry: ChartGeometry, curve: Curve, deviceCurve: Curve?, locale: Locale
  ) -> [ChartPointElement] {
    let count = min(curve.temperatures.count, curve.outputs.count)
    let invalid = Set(geometry.invalidSegments.compactMap(\.upper))
    let side = ChartGeometry.hitSize
    return (0..<count).map { point in
      let centre = CGPoint(
        x: geometry.x(curve.temperatures[point]), y: geometry.y(curve.outputs[point]))
      let differs = deviceCurve.map { isChanged(point, in: curve, from: $0) } ?? false
      return ChartPointElement(
        id: point,
        frame: CGRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side),
        label: "Point \(point + 1) of \(count)",
        value: value(
          temperature: curve.temperatures[point], output: curve.outputs[point], locale: locale)
          + (invalid.contains(point) ? ", \(invalidNote)" : "")
          // Last, as a changed cell of the table says it.
          + (differs ? ", \(Spoken.changed)" : ""),
        isChanged: differs,
        isInvalid: invalid.contains(point))
    }
  }

  /// "38.9 degrees, 48 percent controller output"; "minus 5.0 degrees, 0
  /// percent controller output". The percentage is what the controller
  /// puts out, as the table's column and the axis call it, and not a
  /// fan's power or speed.
  public static func value(temperature: Int, output: Int, locale: Locale) -> String {
    let spoken = Wording(locale: locale, isSpoken: true)
    // The fields of any point: all points share one format.
    var degrees = spoken.value(temperature, of: .fan(0, .curveTemperature(point: 0)))
    // A point is one of sixteen read in a row: the scale is said by the
    // chart's axis, not sixteen times over.
    if degrees.hasSuffix(celsiusSuffix) { degrees.removeLast(celsiusSuffix.count) }
    return "\(degrees), \(spoken.value(output, of: .fan(0, .curveOutput(point: 0))))"
      + " \(outputName)"
  }

  /// What a point's percentage is of.
  public static let outputName = "controller output"

  private static let celsiusSuffix = " Celsius"

  private static func isChanged(_ point: Int, in curve: Curve, from device: Curve) -> Bool {
    guard device.temperatures.indices.contains(point), device.outputs.indices.contains(point)
    else { return true }
    return curve.temperatures[point] != device.temperatures[point]
      || curve.outputs[point] != device.outputs[point]
  }
}
