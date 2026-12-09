/// The sign of a number in shown text.
///
/// The formats of `Units.swift` write a negative number with a hyphen,
/// which is what a field takes when it is typed. Text that is shown has the
/// one minus sign, U+2212, and text that is spoken has the word. Everything
/// that shows a formatted number takes its sign from here.
public enum ShownNumber {
  /// The minus sign of shown text, U+2212.
  public static let minus = "\u{2212}"

  /// What stands between a number and its unit in shown text: a no-break
  /// space, so that no line ends with the number and begins with the unit.
  public static let unitSpace = "\u{00A0}"

  /// "90 %" with the no-break space.
  public static func with(_ number: String, _ unit: String) -> String {
    number + unitSpace + unit
  }

  /// `number` with the minus sign in place of a hyphen at its front, or,
  /// spoken, with "minus " there. A number without one is returned as it is.
  public static func signed(_ number: String, isSpoken: Bool = false) -> String {
    guard number.hasPrefix("-") else { return number }
    return (isSpoken ? "minus " : minus) + number.dropFirst()
  }
}
