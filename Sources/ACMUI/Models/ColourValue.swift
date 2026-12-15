import LightingPreview
import QuadroKit

/// A stored colour as the page shows and says it. Nothing here changes
/// the colour: showing one never rewrites it.
struct ColourValue: Equatable {
  var stored: HSV

  init(_ stored: HSV) {
    self.stored = stored
  }

  /// The colour as an LED would have it; `nil` for a hue outside the turn,
  /// which is shown hatched and kept as it is.
  var rgb: RGB8? { stored.rgb }

  /// "#00B4FF"; `nil` where there is no colour to give it for.
  var hex: String? { rgb.map(ColourDisplay.hex) }

  /// The three numbers as the device has them.
  var numbers: String {
    LightingCopy.stored(hue: stored.hue, saturation: stored.saturation, value: stored.value)
  }

  /// What assistive technology says of the colour called `label`:
  /// "Colour 2, hue 197 degrees, saturation 100 percent, brightness 100
  /// percent." One that cannot be drawn: "Colour 2, kept as stored, hue
  /// 2000."
  func spoken(_ label: String) -> String {
    guard rgb != nil else { return "\(label), kept as stored, hue \(stored.hue)." }
    let degrees = ColourDisplay.degrees(hue: stored.hue)
    // As it is drawn: a number past its byte at the nearest end.
    func drawn(_ byte: Int) -> Int { ColourDisplay.percent(byte: min(max(byte, 0), 255)) }
    return "\(label), hue \(degrees) \(degrees == 1 ? "degree" : "degrees"), saturation"
      + " \(drawn(stored.saturation)) percent, brightness"
      + " \(drawn(stored.value)) percent."
  }

  /// What became of text typed into the Hex field.
  enum HexOutcome: Equatable {
    /// The text is the colour's own hex, however it is written: no edit.
    case unchanged
    /// Another colour: all three numbers are its.
    case changed(HSV)
    case refused(String)
  }

  /// Takes `text` from the Hex field: six digits of 0–9 and A–F, in either
  /// case, with or without the number sign. Text that gives the colour the
  /// field already shows changes nothing, so that leaving the field never
  /// rewrites a stored colour.
  func entering(hex text: String) -> HexOutcome {
    let typed = String(text.filter { !$0.isWhitespace })
    // A colour without a hex shows an empty field: left empty, it is as it was.
    if typed.isEmpty, hex == nil { return .unchanged }
    guard let entered = ColourDisplay.rgb(hex: typed) else {
      return .refused(LightingCopy.hexNotEntered)
    }
    return entered == rgb ? .unchanged : .changed(HSV(nearest: entered))
  }
}

/// What the strip's preview draws, worked out from a frame.
enum StripCells {
  /// One LED as it is drawn.
  enum Cell: Equatable {
    case lit(RGB8)
    /// Outline only: no zone, a dark colour, or the strip is off.
    case unlit
    /// Hatched: the preview has no picture of it.
    case unknown
  }

  /// The first `count` LEDs of `frame`, as far as it has them.
  static func cells(of frame: StripFrame, count: Int) -> [Cell] {
    (0..<min(max(count, 0), frame.leds.count)).map { led in
      if frame.unknown.indices.contains(led), frame.unknown[led] { return .unknown }
      return frame.leds[led].map(Cell.lit) ?? .unlit
    }
  }
}
