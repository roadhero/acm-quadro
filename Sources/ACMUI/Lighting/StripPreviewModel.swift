import LightingPreview
import QuadroAppCore
import QuadroKit

/// What the strip preview shows at one moment: the LEDs, the ruler, the
/// brackets that say which zone shows where, and what is said of it all.
struct StripPreviewModel: Equatable {
  var cells: [StripCells.Cell]
  var runs: [ShownRun]
  /// The LEDs whose number the ruler carries.
  var numbers: [Int]
  /// Over the axis in place of brackets: the strip is off, or no zone has
  /// an effect.
  var message: String?
  /// Play is there to press: not while the strip is off.
  var canPlay: Bool
  /// A zone in use follows the flow, of which the app has no reading.
  var followsFlow: Bool
  /// The preview as one value for assistive technology.
  var spoken: String

  /// `frame` is the renderer's for `lighting` now; `count` how many LEDs
  /// the strip is said to have.
  static func make(frame: StripFrame, lighting: Lighting, axis: LEDAxis) -> StripPreviewModel {
    let count = axis.count
    let runs = ShownBand.runs(of: frame, lighting: lighting, count: count)
    let isOff = lighting.strip.isOff
    let noZone = !lighting.records.contains(where: \.isInUse)
    let message = isOff ? LightingCopy.stripIsOff : noZone ? LightingCopy.noZoneHasAnEffect : nil
    let said = runs.map { run in
      LightingCopy.previewRun(
        first: run.leds.lowerBound, last: run.leds.upperBound, zone: run.zone + 1,
        effect: lighting.records.indices.contains(run.zone)
          ? EffectLabels.listed(lighting.records[run.zone].kind) : "",
        cannotDraw: run.cannotDraw)
    }
    let followsFlow = lighting.records.contains { $0.isInUse && $0.source == .flow }
    let whole = LightingCopy.previewSpoken(count: count, runs: said)
    return StripPreviewModel(
      // Off, every LED is an unlit cell, whatever the frame holds.
      cells: isOff
        ? Array(repeating: .unlit, count: min(max(count, 0), frame.leds.count))
        : StripCells.cells(of: frame, count: count),
      runs: runs, numbers: PreviewRuler.numbers(on: axis), message: message, canPlay: !isOff,
      followsFlow: followsFlow,
      spoken: message ?? (followsFlow ? "\(whole) \(LightingCopy.previewWithoutFlow)" : whole))
  }
}

/// Which ticks of the ruler carry their number. The axis lists the first
/// LED, every tenth (every twentieth on a narrow one) and the last; where
/// two numbers would stand closer than a number is wide, the last LED's
/// is the one that is drawn, since it says how long the strip is, and
/// its neighbour's is dropped. The neighbour's tick stays.
enum PreviewRuler {
  /// The room a digit takes in the ruler's type, and the gap that keeps
  /// two numbers apart.
  static let digit = 6.0
  static let gap = 3.0

  static func width(of led: Int) -> Double {
    Double(String(led).count) * digit
  }

  static func numbers(on axis: LEDAxis) -> [Int] {
    var kept: [Int] = []
    // From the last LED back: each number is kept when it ends before the
    // one after it begins.
    for led in axis.numbers.reversed() {
      if let next = kept.last,
        axis.leadingEdge(of: led) + width(of: led) + gap > axis.leadingEdge(of: next)
      {
        continue
      }
      kept.append(led)
    }
    return kept.reversed()
  }
}
