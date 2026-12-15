import QuadroKit

/// A colour as an LED is sent it: eight bits a channel.
public struct RGB8: Equatable, Hashable, Sendable {
  public var red: UInt8
  public var green: UInt8
  public var blue: UInt8

  public init(red: UInt8, green: UInt8, blue: UInt8) {
    self.red = red
    self.green = green
    self.blue = blue
  }

  public static let black = RGB8(red: 0, green: 0, blue: 0)
}

extension HSV {
  /// The colour in red, green and blue, in whole numbers: the turn is six
  /// sectors of 256 hues. `nil` for a hue outside the turn, which the
  /// preview cannot draw. A saturation or value outside its byte is used at
  /// the nearest end.
  public var rgb: RGB8? {
    guard (0..<HSV.hueTurn).contains(hue) else { return nil }
    let s = min(max(saturation, 0), 255)
    let v = min(max(value, 0), 255)
    let sector = hue / 256
    let part = hue % 256
    let whole = 255 * 256
    let low = Colour.rounded(v * (255 - s), over: 255)
    let rising = Colour.rounded(v * (whole - s * (256 - part)), over: whole)
    let falling = Colour.rounded(v * (whole - s * part), over: whole)
    let (red, green, blue): (Int, Int, Int) =
      switch sector {
      case 0: (v, rising, low)
      case 1: (falling, v, low)
      case 2: (low, v, rising)
      case 3: (low, falling, v)
      case 4: (rising, low, v)
      default: (v, low, falling)
      }
    return RGB8(red: UInt8(red), green: UInt8(green), blue: UInt8(blue))
  }

  /// The stored colour nearest to `rgb`. A grey has hue 0. Its `rgb` is
  /// `rgb` itself or one step from it in a channel, never more: of the
  /// 16 777 216 colours 305 730 come back one step off.
  public init(nearest rgb: RGB8) {
    let (red, green, blue) = (Int(rgb.red), Int(rgb.green), Int(rgb.blue))
    let high = max(red, green, blue)
    let spread = high - min(red, green, blue)
    guard spread > 0 else {
      self.init(hue: 0, saturation: 0, value: high)
      return
    }
    // The position in a turn of six sectors, each `spread` wide here.
    let position: Int
    if high == red {
      position = green >= blue ? green - blue : 6 * spread - (blue - green)
    } else if high == green {
      position = 2 * spread + blue - red
    } else {
      position = 4 * spread + red - green
    }
    self.init(
      hue: Colour.rounded(position * 256, over: spread) % HSV.hueTurn,
      saturation: Colour.rounded(spread * 255, over: high), value: high)
  }
}

/// A stored colour as a person reads and types it: degrees, percent and
/// hex. These are for display. A stored value is rewritten only from text
/// that was typed, so showing a value and reading it back changes nothing.
/// A number outside what its field can hold is taken at the nearest end.
public enum ColourDisplay {
  /// The hue in whole degrees: the least degree that `hue(degrees:)`
  /// stores no lower than `hue`. So every degree that is typed is shown
  /// again as typed, and the last hues of the turn show as 360. A hue that
  /// no whole degree gives shows as the next degree up, which would store
  /// another value.
  public static func degrees(hue: Int) -> Int {
    (min(max(hue, 0), Int(UInt16.max)) * 360 + 1534) / 1535
  }

  /// The stored hue of whole degrees, 0 to 360: the degrees times 1535
  /// over 360, rounded down.
  public static func hue(degrees: Int) -> Int {
    min(max(degrees, 0), 360) * 1535 / 360
  }

  /// A stored byte, 0 to 255, as a whole percent.
  public static func percent(byte: Int) -> Int {
    Colour.rounded(min(max(byte, 0), 255) * 100, over: 255)
  }

  /// The stored byte of a whole percent, 0 to 100: the percent times 2.55,
  /// rounded.
  public static func byte(percent: Int) -> Int {
    Colour.rounded(min(max(percent, 0), 100) * 255, over: 100)
  }

  /// Six digits after a number sign, in capitals: "#FF8000".
  public static func hex(_ rgb: RGB8) -> String {
    let digits = Array("0123456789ABCDEF")
    return "#"
      + String(
        [rgb.red, rgb.green, rgb.blue].flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] })
  }

  /// The colour of six hex digits, with or without the number sign, in
  /// either case. `nil` for any other text.
  public static func rgb(hex: String) -> RGB8? {
    let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
    let values = digits.utf8.compactMap { Colour.hexValue($0) }
    guard digits.utf8.count == 6, values.count == 6 else { return nil }
    return RGB8(
      red: values[0] << 4 | values[1], green: values[2] << 4 | values[3],
      blue: values[4] << 4 | values[5])
  }
}

enum Colour {
  /// `value` over `divisor`, to the nearest whole number; for values that
  /// are not negative.
  static func rounded(_ value: Int, over divisor: Int) -> Int {
    (2 * value + divisor) / (2 * divisor)
  }

  static func hexValue(_ character: UInt8) -> UInt8? {
    switch character {
    case UInt8(ascii: "0")...UInt8(ascii: "9"): character - UInt8(ascii: "0")
    case UInt8(ascii: "a")...UInt8(ascii: "f"): character - UInt8(ascii: "a") + 10
    case UInt8(ascii: "A")...UInt8(ascii: "F"): character - UInt8(ascii: "A") + 10
    default: nil
    }
  }

  /// `colour` at `level` of 255.
  static func scaled(_ colour: RGB8, by level: Int) -> RGB8 {
    func channel(_ value: UInt8) -> UInt8 { UInt8(rounded(Int(value) * level, over: 255)) }
    return RGB8(red: channel(colour.red), green: channel(colour.green), blue: channel(colour.blue))
  }

  /// The colour `weight` of `span` along the way from `first` to `second`.
  static func mixed(_ first: RGB8, _ second: RGB8, weight: Int, of span: Int) -> RGB8 {
    func channel(_ from: UInt8, _ to: UInt8) -> UInt8 {
      UInt8(rounded(Int(from) * (span - weight) + Int(to) * weight, over: span))
    }
    return RGB8(
      red: channel(first.red, second.red), green: channel(first.green, second.green),
      blue: channel(first.blue, second.blue))
  }
}
