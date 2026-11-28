/// Finds unlabelled controls in an accessibility dump.
///
/// It reads the text `AXDump` writes and nothing else, so it runs on a stored
/// dump as well as on a fresh one.
public enum AXAudit {
  /// One line of a dump: an element with what it reports about itself.
  struct Element: Equatable, Sendable {
    /// How far below its window the element is; the window is 0.
    var depth: Int
    var role: String
    var attributes: [String: String]

    /// What assistive technology reads as the element's name. The
    /// placeholder of a text field is not one.
    var name: String? {
      // A text is read by what it says.
      for key in role == "AXStaticText" ? ["label", "title", "value"] : ["label", "title"] {
        if let text = attributes[key], !AXAudit.isBlank(text) { return text }
      }
      return nil
    }

    /// Whether the element says it can be acted on, by an action of the
    /// system's or by a named one of its own.
    var listsAnAction: Bool {
      ["actions", "custom"].contains { key in
        attributes[key].map { !AXAudit.isBlank($0) } ?? false
      }
    }
  }

  /// Nothing, or nothing but spaces: read aloud, that is silence.
  static func isBlank(_ text: String) -> Bool {
    text.allSatisfy(\.isWhitespace)
  }

  /// The roles a person operates. Each needs a name.
  static let controlRoles: Set<String> = [
    "AXButton", "AXCheckBox", "AXColorWell", "AXComboBox", "AXDisclosureTriangle",
    "AXIncrementor", "AXMenuButton", "AXPopUpButton", "AXRadioButton", "AXSlider",
    "AXTextArea", "AXTextField",
  ]

  /// Buttons the system draws and names: the three in a window's corner,
  /// and the two arrows of a stepper, whose label is on the stepper. They
  /// are not the app's to label.
  static let systemButtonSubroles: Set<String> = [
    "AXCloseButton", "AXDecrementArrow", "AXFullScreenButton", "AXIncrementArrow",
    "AXMinimizeButton", "AXZoomButton",
  ]

  /// The two ends of a scroll bar's track, as buttons: only below a scroll
  /// bar are they the system's.
  static let scrollBarPageSubroles: Set<String> = ["AXDecrementPage", "AXIncrementPage"]

  /// Whether `element` is a part the system draws, names and operates by
  /// where it stands, which the app cannot label: a page button directly
  /// below a scroll bar, or the disclosure triangle of an outline's row.
  /// `ancestors` are the elements above it, its parent last.
  ///
  /// Never by the missing label alone: the same role or subrole anywhere
  /// else is the app's control.
  static func isSystemPart(_ element: Element, below ancestors: [Element]) -> Bool {
    switch element.role {
    case "AXButton":
      guard let subrole = element.attributes["subrole"] else { return false }
      return scrollBarPageSubroles.contains(subrole) && ancestors.last?.role == "AXScrollBar"
    case "AXDisclosureTriangle":
      // A row holds its triangle in a cell.
      guard let row = ancestors.last(where: { $0.role != "AXCell" }) else { return false }
      return row.role == "AXRow" && row.attributes["subrole"] == "AXOutlineRow"
    default: return false
    }
  }

  /// One sentence for each element a person operates that has no name, for
  /// each one named by its symbol, and for each item of the menu bar
  /// without a title. An element is operated if its role is a control's or
  /// if it lists an action, whatever its role: a point of the chart has
  /// none of its own. A part of the system's that the app cannot label is
  /// passed over (`isSystemPart`); which element stands below which is read
  /// from how far each line is indented. A sheet or an alert is in a dump
  /// twice, as a child of its window and as a window of its own; what is
  /// said about it is said once.
  public static func violations(in dump: String) -> [String] {
    var found: [String] = []
    // The element last read at each depth: the way down to the line.
    var path: [Int: Element] = [:]
    for line in dump.split(separator: "\n") {
      // Whatever the line is, what stood at its depth or deeper is not
      // above what follows it.
      let indent = line.prefix(while: { $0 == " " }).count
      let depth = indent / 2
      path = path.filter { $0.key < depth }
      let violation: String?
      if let element = element(in: line) {
        // A depth that was skipped, by a line that is no element or by an
        // indent that is none of the dump's, leaves the element with no
        // known parent, and what is below an element so indented with none.
        let ancestors = (0..<depth).compactMap { path[$0] }
        let isPlaced = indent.isMultiple(of: 2) && ancestors.count == depth
        violation = self.violation(of: element, below: isPlaced ? ancestors : [])
        if isPlaced { path[depth] = element }
      } else {
        violation = menuViolation(in: line)
      }
      guard let violation, !found.contains(violation) else { continue }
      found.append(violation)
    }
    return found
  }

  private static func violation(of element: Element, below ancestors: [Element]) -> String? {
    guard controlRoles.contains(element.role) || element.listsAnAction else { return nil }
    if let subrole = element.attributes["subrole"], systemButtonSubroles.contains(subrole) {
      return nil
    }
    if isSystemPart(element, below: ancestors) { return nil }
    let identifier = element.attributes["id"].flatMap { $0.isEmpty ? nil : $0 }
    let place = element.attributes["frame"].map { " at \($0)" } ?? ""
    guard let name = element.name else {
      let known = identifier.map { " “\($0)”" } ?? ""
      return "\(element.role)\(known)\(place) has no label."
    }
    // A button that shows only a symbol carries the symbol's name as its
    // identifier; read aloud, that name is no label. An identifier the
    // app gave may well equal the label.
    if name == identifier, looksLikeSymbolName(name) {
      return "\(element.role)\(place) is labelled with its symbol name “\(name)”."
    }
    return nil
  }

  /// Whether `text` has the shape of a symbol's name: words of lower-case
  /// letters and digits, joined by full stops ("fan", "arrow.uturn.backward").
  static func looksLikeSymbolName(_ text: String) -> Bool {
    let words = text.split(separator: ".", omittingEmptySubsequences: false)
    return words.allSatisfy { word in
      !word.isEmpty && word.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
    }
  }

  /// A line of the menu bar whose item, or a menu on the way to it, has no
  /// title.
  private static func menuViolation(in line: Substring) -> String? {
    let marker = "menu "
    guard line.hasPrefix(marker),
      let path = attributes(in: line.dropFirst(marker.count))["path"]
    else { return nil }
    var titles: [String] = []
    var rest = Substring(path)
    while let separator = rest.firstRange(of: menuSeparator) {
      titles.append(String(rest[..<separator.lowerBound]))
      rest = rest[separator.upperBound...]
    }
    titles.append(String(rest))
    guard let untitled = titles.firstIndex(where: isBlank) else { return nil }
    guard untitled > 0 else { return "A menu of the menu bar has no title." }
    let menu = titles[..<untitled].joined(separator: menuSeparator)
    return "A menu item under “\(menu)” has no title."
  }

  /// Between a menu and its item in a line of the menu bar.
  static let menuSeparator = " > "

  /// The element a line of the dump describes; `nil` for a line that is not
  /// an element, such as one of the menu bar.
  static func element(in line: some StringProtocol) -> Element? {
    let indent = line.prefix(while: { $0 == " " }).count
    var rest = line.dropFirst(indent)
    let role = rest.prefix(while: { $0 != " " })
    guard role.hasPrefix("AX") else { return nil }
    rest = rest.dropFirst(role.count)

    return Element(
      depth: indent / 2, role: String(role), attributes: attributes(in: Substring(rest)))
  }

  /// The `key="value"` pairs of a line, up to the first that is not one.
  static func attributes(in text: Substring) -> [String: String] {
    var rest = text
    var attributes: [String: String] = [:]
    while true {
      rest = rest.drop(while: { $0 == " " })
      let key = rest.prefix(while: { $0 != "=" })
      rest = rest.dropFirst(key.count)
      guard !key.isEmpty, rest.hasPrefix("=\"") else { break }
      rest = rest.dropFirst(2)

      var value = ""
      var isClosed = false
      while let character = rest.popFirst() {
        if character == "\"" {
          isClosed = true
          break
        }
        guard character == "\\", let escaped = rest.popFirst() else {
          value.append(character)
          continue
        }
        value.append(escaped == "n" ? "\n" : escaped)
      }
      guard isClosed else { break }
      attributes[String(key)] = value
    }
    return attributes
  }

  /// `text` as it stands between the quotes of a dump line.
  static func quoted(_ text: String) -> String {
    var quoted = ""
    for character in text {
      switch character {
      case "\\": quoted += "\\\\"
      case "\"": quoted += "\\\""
      case "\n", "\r\n", "\r": quoted += "\\n"
      default: quoted.append(character)
      }
    }
    return quoted
  }
}
