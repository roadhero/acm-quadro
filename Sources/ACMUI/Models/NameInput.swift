import QuadroKit

/// Filtering a name as it is typed.
///
/// The app stores a name as up to 23 printable ASCII characters, which a
/// slot of the name table holds with its closing NUL; whether the device
/// takes more, or other characters, has not been tested. What
/// does not fit is never cut or replaced in silence: it is kept out of the
/// field, and a sentence says what was not entered.
public enum NameInput {
  /// What the field holds after `new` was typed or pasted over `old`, and
  /// the sentence to show when something was kept out.
  ///
  /// Only what the change put in is judged: the part of `new` between what
  /// it shares with `old` at the start and at the end. A line break in it,
  /// which only a paste brings, is a space: two lines pasted are two words,
  /// and no sentence names a break. A no-break space is a space too. Of the rest, code points that are not
  /// printable ASCII are left out, each named in the refusal.
  /// When none of it is left, the change is no change: a refused keystroke
  /// over a selection does not delete the selection. A change that would
  /// make the name longer than the device holds is refused whole. What
  /// `old` already had is never touched, so a byte the device itself held
  /// stays until the person deletes it.
  public static func filter(old: String, new: String) -> (text: String, refusal: String?) {
    let before = Array(old.unicodeScalars)
    let after = Array(new.unicodeScalars)
    let head = zip(before, after).prefix { $0 == $1 }.count
    let tail = zip(before.dropFirst(head).reversed(), after.dropFirst(head).reversed())
      .prefix { $0 == $1 }.count
    let inserted = spacesForLineBreaks(after[head..<after.count - tail])

    let stored = inserted.filter(isStorable)
    let refused = distinct(inserted.filter { !isStorable($0) })
    if !refused.isEmpty, stored.isEmpty { return (old, notEntered(refused)) }

    let kept = after[..<head] + stored + after[(after.count - tail)...]
    guard kept.count <= NameTable.maxNameLength else { return (old, tooLong) }
    return (text(kept), refused.isEmpty ? nil : notEntered(refused))
  }

  /// The sentence for a name the draft refused to store. Typing lets no
  /// such name come about: one that is refused for a code point holds it
  /// from the device.
  static func refusal(for error: NameError, name: String) -> String? {
    switch error {
    case .tooLong: return tooLong
    case .notASCII:
      let held = distinct(name.unicodeScalars.filter { !isStorable($0) }).map { "“\(shown($0))”" }
      let isOne = held.count == 1
      return "The name has \(list(held)), which names cannot use."
        + " Delete \(isOne ? "it" : "them") first."
    // No field names a slot the table lacks.
    case .slotOutOfRange: return nil
    }
  }

  /// The limit is the app's own; the device's is not tested.
  static let tooLong =
    "Not entered: the app limits names to \(NameTable.maxNameLength) characters."

  // MARK: - Private

  private static let printableASCII: ClosedRange<UInt32> = 0x20...0x7E

  /// Whether the name table stores the code point as it is.
  private static func isStorable(_ scalar: Unicode.Scalar) -> Bool {
    printableASCII.contains(scalar.value)
  }

  /// What a text ends a line with: line feed, vertical tab, form feed,
  /// carriage return, next line, and the line and paragraph separators.
  private static let lineBreaks: Set<UInt32> = [0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029]

  static func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
    lineBreaks.contains(scalar.value)
  }

  /// The spaces that do not break a line: the no-break space, which the
  /// app's own text has between a number and its unit and which comes with
  /// text copied from it, and the narrow one.
  private static let noBreakSpaces: Set<UInt32> = [0xA0, 0x202F]

  /// `scalars` with a space for each line break and each no-break space; a
  /// carriage return with its line feed is one break.
  private static func spacesForLineBreaks(
    _ scalars: some Sequence<Unicode.Scalar>
  ) -> [Unicode.Scalar] {
    var result: [Unicode.Scalar] = []
    var afterCarriageReturn = false
    for scalar in scalars {
      defer { afterCarriageReturn = scalar == "\r" }
      if scalar == "\n", afterCarriageReturn { continue }
      let isSpace = isLineBreak(scalar) || noBreakSpaces.contains(scalar.value)
      result.append(isSpace ? " " : scalar)
    }
    return result
  }

  private static func text(_ scalars: some Sequence<Unicode.Scalar>) -> String {
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars)
    return String(view)
  }

  private static func distinct(_ scalars: some Sequence<Unicode.Scalar>) -> [Unicode.Scalar] {
    var seen: [Unicode.Scalar] = []
    for scalar in scalars where !seen.contains(scalar) { seen.append(scalar) }
    return seen
  }

  /// "“ü” was not entered: names can use only plain characters, without accents."
  private static func notEntered(_ scalars: [Unicode.Scalar]) -> String {
    let quoted = scalars.map { "“\(shown($0))”" }
    return "\(list(quoted)) \(quoted.count == 1 ? "was" : "were") not entered:"
      + " names can use only plain characters, without accents."
  }

  /// "a", "a and b", "a, b and c".
  static func list(_ items: [String]) -> String {
    guard items.count > 1, let last = items.last else { return items.first ?? "" }
    return "\(items.dropLast().joined(separator: ", ")) and \(last)"
  }

  /// The code point itself, or its number when it has nothing to show on
  /// its own: a line break, a space of another kind, a combining accent.
  private static func shown(_ scalar: Unicode.Scalar) -> String {
    switch scalar.properties.generalCategory {
    case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator,
      .nonspacingMark, .spacingMark, .enclosingMark:
      let hex = String(scalar.value, radix: 16, uppercase: true)
      return "U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    default:
      return String(Character(scalar))
    }
  }
}
