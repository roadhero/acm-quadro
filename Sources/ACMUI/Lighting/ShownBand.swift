import LightingPreview
import QuadroKit

/// One bracket of the band under the strip preview: a run of LEDs that
/// shows the same zone.
struct ShownRun: Equatable, Sendable {
  /// The zone, counted from 0.
  var zone: Int
  /// The run, counted from 1.
  var leds: ClosedRange<Int>
  /// An LED of the run cannot be drawn: the bracket carries "?".
  var cannotDraw: Bool
  /// The zone goes on past the last LED of the strip: the bracket ends
  /// open at the axis's end.
  var reachesPastTheStrip: Bool
}

/// Which zone shows where, as runs. It says without colour what the
/// preview says with it.
enum ShownBand {
  /// The least width at which a bracket carries its zone's number.
  static let numberedFrom = 12.0

  /// The brackets for the first `count` LEDs of `frame`. `lighting` is
  /// what the frame was drawn from: it says which zone goes on past the
  /// strip's end. A strip that is off has no brackets.
  static func runs(of frame: StripFrame, lighting: Lighting, count: Int) -> [ShownRun] {
    guard !lighting.strip.isOff else { return [] }
    let count = min(max(count, 0), frame.shown.count, frame.unknown.count)
    var runs: [ShownRun] = []
    for led in stride(from: 1, through: count, by: 1) {
      guard let zone = frame.shown[led - 1] else { continue }
      let unknown = frame.unknown[led - 1]
      if let last = runs.last, last.zone == zone, last.leds.upperBound == led - 1 {
        runs[runs.count - 1].leds = last.leds.lowerBound...led
        runs[runs.count - 1].cannotDraw = last.cannotDraw || unknown
      } else {
        runs.append(
          ShownRun(zone: zone, leds: led...led, cannotDraw: unknown, reachesPastTheStrip: false))
      }
    }
    if let last = runs.last, last.leds.upperBound == count,
      lighting.records.indices.contains(last.zone)
    {
      let record = lighting.records[last.zone]
      runs[runs.count - 1].reachesPastTheStrip = record.firstLED + record.ledCount > count
    }
    return runs
  }

  /// The zone that shows on `led`, counted from 1: what a click there
  /// selects. `nil` where none shows and past the strip.
  static func zone(at led: Int, in frame: StripFrame, count: Int) -> Int? {
    guard led >= 1, led <= min(count, frame.shown.count) else { return nil }
    return frame.shown[led - 1]
  }

  /// Whether the bracket of `run` has room for its zone's number.
  static func carriesItsNumber(_ run: ShownRun, on axis: LEDAxis) -> Bool {
    Double(run.leds.count) * axis.pitch >= numberedFrom
  }
}
