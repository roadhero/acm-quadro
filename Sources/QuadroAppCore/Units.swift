import Foundation

/// Why a typed text is not a value the field can hold.
public enum ParseRejection: Error, Equatable, Sendable {
  case empty, notANumber
  /// The raw limits of the field.
  case belowField(minimum: Int)
  case aboveField(maximum: Int)
}

/// How an editable field's raw device integer is shown as text and read back from it.
public struct FieldFormat: Equatable, Sendable {
  /// Raw steps in one displayed unit: 100, 10 or 1.
  public var rawPerUnit: Int
  /// Digits shown after the decimal separator: 0, 1 or 2.
  public var fractionDigits: Int
  /// What the field can hold: `0...65535` or `-32768...32767`.
  public var rawRange: ClosedRange<Int>

  init(rawPerUnit: Int, fractionDigits: Int, rawRange: ClosedRange<Int>) {
    self.rawPerUnit = rawPerUnit
    self.fractionDigits = fractionDigits
    self.rawRange = rawRange
  }

  private static let unsigned = 0...65535
  private static let signed = -32768...32767

  /// A power in 0.01 %, shown in whole percent.
  public static let percent = FieldFormat(rawPerUnit: 100, fractionDigits: 0, rawRange: unsigned)
  /// A curve or startup temperature in 0.01 °C, shown with one decimal.
  public static let temperature = FieldFormat(rawPerUnit: 100, fractionDigits: 1, rawRange: signed)
  /// A target temperature in 0.01 °C, shown with one decimal.
  public static let targetTemperature = FieldFormat(
    rawPerUnit: 100, fractionDigits: 1, rawRange: unsigned)
  /// A sensor offset in 0.01 K, shown with two decimals.
  public static let offset = FieldFormat(rawPerUnit: 100, fractionDigits: 2, rawRange: signed)
  /// A duration in 0.1 s, shown with one decimal.
  public static let seconds = FieldFormat(rawPerUnit: 10, fractionDigits: 1, rawRange: unsigned)
  /// A temperature difference in 0.01 K, shown with two decimals.
  public static let kelvin = FieldFormat(rawPerUnit: 100, fractionDigits: 2, rawRange: unsigned)
  /// A plain whole number: P, I, D, rpm.
  public static let integer = FieldFormat(rawPerUnit: 1, fractionDigits: 0, rawRange: unsigned)

  /// `raw` rounded half away from zero to `fractionDigits`, with the locale's decimal separator and no unit.
  public func string(_ raw: Int, locale: Locale) -> String {
    DecimalText.string(
      raw, rawPerUnit: rawPerUnit, fractionDigits: fractionDigits, locale: locale)
  }

  /// The raw value nearest to `text`, rounded half away from zero; rejects anything that is not a plain number inside `rawRange`.
  public func parse(_ text: String, locale: Locale) throws(ParseRejection) -> Int {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw .empty }

    var body = Substring(trimmed)
    let isNegative = body.first == "-" || body.first == "\u{2212}"
    if isNegative { body.removeFirst() }

    // Splitting on the locale's separator only: the other locale's separator,
    // and any grouping separator, stays in a part and fails the digit check.
    let parts = String(body).components(separatedBy: DecimalText.separator(of: locale))
    guard parts.count <= 2 else { throw .notANumber }
    let whole = Array(parts[0].utf8)
    let fraction = parts.count == 2 ? Array(parts[1].utf8) : []
    guard !(whole.isEmpty && fraction.isEmpty),
      whole.allSatisfy(DecimalText.isDigit), fraction.allSatisfy(DecimalText.isDigit)
    else { throw .notANumber }

    let significant = whole.drop { $0 == DecimalText.zero }
    guard significant.count <= DecimalText.maximumWholeDigits else {
      throw isNegative
        ? .belowField(minimum: rawRange.lowerBound) : .aboveField(maximum: rawRange.upperBound)
    }

    // Tenths of a raw step: one digit more than the field stores, which is
    // the digit that decides the rounding.
    var tenths = significant.reduce(0) { $0 * 10 + DecimalText.value(of: $1) }
    var position = 0
    var weight = rawPerUnit * 10
    while weight > 1 {
      tenths =
        tenths * 10 + (position < fraction.count ? DecimalText.value(of: fraction[position]) : 0)
      position += 1
      weight /= 10
    }
    let magnitude = (tenths + 5) / 10
    let raw = isNegative ? -magnitude : magnitude

    guard raw >= rawRange.lowerBound else { throw .belowField(minimum: rawRange.lowerBound) }
    guard raw <= rawRange.upperBound else { throw .aboveField(maximum: rawRange.upperBound) }
    return raw
  }

  /// Whether `a` and `b` are shown as the same text, so that replacing one with the other is not an edit.
  public func displaysSame(_ a: Int, _ b: Int) -> Bool {
    DecimalText.displayed(a, rawPerUnit: rawPerUnit, fractionDigits: fractionDigits)
      == DecimalText.displayed(b, rawPerUnit: rawPerUnit, fractionDigits: fractionDigits)
  }
}

/// Text for live, read-only values; no unit, the view adds it.
public enum ReadingFormat: Sendable {
  /// A power in 0.01 % with one decimal: "47.3".
  public static func power(_ raw: Int, locale: Locale) -> String {
    DecimalText.string(raw, rawPerUnit: 100, fractionDigits: 1, locale: locale)
  }

  /// A temperature in 0.01 °C with one decimal: "32.7".
  public static func temperature(_ raw: Int, locale: Locale) -> String {
    DecimalText.string(raw, rawPerUnit: 100, fractionDigits: 1, locale: locale)
  }

  /// A voltage in 0.01 V with two decimals: "12.04".
  public static func voltage(_ raw: Int, locale: Locale) -> String {
    DecimalText.string(raw, rawPerUnit: 100, fractionDigits: 2, locale: locale)
  }

  /// A current in mA, shown in A with two decimals: "0.09".
  public static func current(_ raw: Int, locale: Locale) -> String {
    DecimalText.string(raw, rawPerUnit: 1000, fractionDigits: 2, locale: locale)
  }

  /// A power in 0.01 W with two decimals: "1.03".
  public static func watts(_ raw: Int, locale: Locale) -> String {
    DecimalText.string(raw, rawPerUnit: 100, fractionDigits: 2, locale: locale)
  }
}

/// Fixed-point text in integer arithmetic, shared by the editable and the read-only formats.
enum DecimalText {
  static let zero = UInt8(ascii: "0")
  /// More whole digits than this cannot be a field value, and stopping here keeps the scaling inside `Int`.
  static let maximumWholeDigits = 9

  static func isDigit(_ byte: UInt8) -> Bool {
    (zero...UInt8(ascii: "9")).contains(byte)
  }

  static func value(of digit: UInt8) -> Int {
    Int(digit - zero)
  }

  static func separator(of locale: Locale) -> String {
    locale.decimalSeparator ?? "."
  }

  /// What is shown for `raw`: the count of display steps, rounded half away from zero, and its sign. Zero is never negative.
  static func displayed(
    _ raw: Int, rawPerUnit: Int, fractionDigits: Int
  ) -> (isNegative: Bool, steps: UInt) {
    var rawPerStep = UInt(rawPerUnit)
    for _ in 0..<fractionDigits { rawPerStep /= 10 }
    let steps = (raw.magnitude + rawPerStep / 2) / rawPerStep
    return (raw < 0 && steps != 0, steps)
  }

  static func string(_ raw: Int, rawPerUnit: Int, fractionDigits: Int, locale: Locale) -> String {
    let (isNegative, steps) = displayed(raw, rawPerUnit: rawPerUnit, fractionDigits: fractionDigits)
    var stepsPerUnit: UInt = 1
    for _ in 0..<fractionDigits { stepsPerUnit *= 10 }

    var text = isNegative ? "-" : ""
    text += String(steps / stepsPerUnit)
    if fractionDigits > 0 {
      let fraction = String(steps % stepsPerUnit)
      text += separator(of: locale)
      text += String(repeating: "0", count: fractionDigits - fraction.count)
      text += fraction
    }
    return text
  }
}
