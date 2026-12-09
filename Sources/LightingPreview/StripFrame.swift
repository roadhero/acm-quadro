import QuadroKit

/// What the strip shows at one moment, LED by LED from the first. Every
/// list has `Lighting.ledLimit` entries.
public struct StripFrame: Equatable, Sendable {
  /// The colour of each LED; `nil` for one that is unlit.
  public var leds: [RGB8?]
  /// The zone that shows on each LED, counted from 0; `nil` where none does
  /// and while the strip is off.
  public var shown: [Int?]
  /// The LEDs the preview cannot draw: their zone has an effect or a colour
  /// it has no picture of.
  public var unknown: [Bool]

  public init(leds: [RGB8?], shown: [Int?], unknown: [Bool]) {
    self.leds = leds
    self.shown = shown
    self.unknown = unknown
  }

  /// A strip with nothing on it.
  public static let unlit = StripFrame(
    leds: Array(repeating: nil, count: Lighting.ledLimit),
    shown: Array(repeating: nil, count: Lighting.ledLimit),
    unknown: Array(repeating: false, count: Lighting.ledLimit))
}
