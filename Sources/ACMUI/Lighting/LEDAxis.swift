import Foundation

/// The horizontal axis the strip preview and the zones' lanes share: where
/// each LED stands, so that an LED, its ruler tick and every zone's bar are
/// in one vertical line. LEDs are counted from 1 here, as they are shown.
struct LEDAxis: Equatable, Sendable {
  /// The widest an LED is drawn.
  static let pitchMax = 24.0
  /// The inset of a card's content at each side, and the gap between the
  /// label column and the axis.
  static let cardInset = 16.0
  static let labelGap = 12.0

  /// The width the axis may take.
  let width: Double
  /// The LEDs on the strip.
  let count: Int
  /// From one LED's leading edge to the next one's.
  let pitch: Double

  /// The axis of `count` LEDs in `width` points. The pitch is the widest
  /// that fits, rounded down to a half point, and never over `pitchMax`.
  /// Without an LED or without room the pitch is 0 and nothing is drawn.
  init(width: Double, count: Int) {
    self.width = max(width, 0)
    self.count = max(count, 0)
    guard self.count > 0, self.width > 0 else {
      pitch = 0
      return
    }
    pitch = min(Self.pitchMax, (self.width / Double(self.count) * 2).rounded(.down) / 2)
  }

  /// The width left for the axis in a card `card` wide whose labels take
  /// `labelColumn`.
  static func width(inCard card: Double, labelColumn: Double) -> Double {
    max(card - 2 * cardInset - labelColumn - labelGap, 0)
  }

  /// The leading edge of LED `led`. `count + 1` gives the trailing edge of
  /// the last one.
  func leadingEdge(of led: Int) -> Double {
    Double(led - 1) * pitch
  }

  /// The middle of LED `led`, where its ruler tick stands.
  func middle(of led: Int) -> Double {
    leadingEdge(of: led) + pitch / 2
  }

  /// The points the LEDs take together.
  var extent: Double { Double(count) * pitch }

  /// How wide a lit LED is drawn: a point less than the pitch, two from a
  /// pitch of 10.
  var cellWidth: Double {
    max(pitch - (pitch >= 10 ? 2 : 1), 0)
  }

  /// The LED under `x`; `nil` before the first and after the last.
  func led(at x: Double) -> Int? {
    guard pitch > 0, x >= 0, x < extent else { return nil }
    return min(Int(x / pitch) + 1, count)
  }

  /// The LEDs with a ruler tick: the first, every tenth and the last.
  var ticks: [Int] {
    guard count > 0 else { return [] }
    return Self.marks(every: 10, upTo: count)
  }

  /// The LEDs whose tick carries its number: all of them, and under a
  /// pitch of 6 the first, every twentieth and the last.
  var numbers: [Int] {
    guard count > 0 else { return [] }
    return pitch < 6 ? Self.marks(every: 20, upTo: count) : ticks
  }

  private static func marks(every step: Int, upTo count: Int) -> [Int] {
    var marks = [1]
    marks += stride(from: step, through: count, by: step)
    if marks.last != count { marks.append(count) }
    return marks
  }
}
