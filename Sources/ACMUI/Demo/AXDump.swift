import AppKit

/// Writes the accessibility tree and the menu bar as text.
///
/// One line for each element, indented by its depth, the role first and then
/// what the element reports about itself as `key="value"`. After the windows,
/// one line for each item of the menu bar. `AXAudit` reads the same text.
///
/// The walk is in process and needs no permission. SwiftUI's elements do not
/// conform to the accessibility protocol in Swift and table cells answer
/// only the older calls, so every element is read by name at run time.
/// Why there is no dump. Each is a clause that ends a sentence.
public enum AXDumpError: Error, Equatable, CustomStringConvertible {
  /// The application does not take the request that turns the tree on.
  case requestNotAnswered
  /// The windows were walked, and nothing SwiftUI draws was among them.
  case noTree
  case tooDeep

  public var description: String {
    switch self {
    case .requestNotAnswered: "the app does not take the request for its accessibility tree"
    case .noTree: "the accessibility tree holds none of the elements of the app's views"
    case .tooDeep: "the accessibility tree is deeper than \(AXDump.deepest) levels"
    }
  }
}

@MainActor public enum AXDump {
  /// The tree of every window on screen, then the menu bar.
  ///
  /// Throws `AXDumpError` when the tree does not hold the elements of the
  /// app's views. A dump of the window's frame alone has nothing in it to
  /// find fault with, and an audit of it would pass.
  public static func text() async throws -> String {
    let application = NSApplication.shared
    // A sheet is a child of its window in the tree, and a window of its
    // own in this list: walked from its window only.
    return try await text(
      of: application.windows.filter { $0.isVisible && $0.sheetParent == nil },
      menu: application.mainMenu)
  }

  /// The trees of `windows`, then `menu`.
  ///
  /// SwiftUI builds its elements only once the application has been asked
  /// for the enhanced interface, and has them one turn of the main queue
  /// later. That request is not known to change what is drawn, but a
  /// picture is taken before this is called, never after.
  static func text(of windows: [NSWindow], menu: NSMenu?) async throws -> String {
    try requestFullTree(of: NSApplication.shared)
    await mainQueueTurn()

    var lines: [String] = []
    for window in windows { lines += try tree(of: window) }
    guard hasTree(lines) else { throw AXDumpError.noTree }
    if let menu {
      walk(menu, path: [], into: &lines)
    }
    return lines.joined(separator: "\n") + "\n"
  }

  /// Whether the lines hold what SwiftUI draws: at least one hosting view,
  /// and below every one of them at least one element. The hosting view of
  /// a table's cell, directly below an `AXCell`, may hold none: a cell
  /// whose content is hidden from accessibility is such a view, and it
  /// counts neither for nor against.
  nonisolated static func hasTree(_ lines: [String]) -> Bool {
    let elements = lines.compactMap { AXAudit.element(in: $0) }
    var hostingViews = 0
    // The element last read at each depth: the way down to the element.
    var path: [Int: AXAudit.Element] = [:]
    for (index, element) in elements.enumerated() {
      path = path.filter { $0.key < element.depth }
      defer { path[element.depth] = element }
      guard element.attributes["subrole"] == hostingViewSubrole else { continue }
      if path[element.depth - 1]?.role == cellRole { continue }
      hostingViews += 1
      let next = elements.index(after: index)
      guard next < elements.endIndex, elements[next].depth > element.depth else { return false }
    }
    return hostingViews > 0
  }

  nonisolated static let cellRole = "AXCell"

  /// What the view that holds SwiftUI's elements reports as its subrole.
  nonisolated static let hostingViewSubrole = "AXHostingView"

  /// One turn of the main queue.
  static func mainQueueTurn() async {
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async { continuation.resume() }
    }
  }

  private static func requestFullTree(of application: NSApplication) throws {
    // The setter is deprecated in Swift and still what turns the tree on.
    let setter = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    guard application.responds(to: setter) else { throw AXDumpError.requestNotAnswered }
    _ = application.perform(
      setter, with: NSNumber(value: true), with: "AXEnhancedUserInterface" as NSString)
  }

  // MARK: - Elements

  /// The lines of `window` and of everything below it.
  static func tree(of window: NSWindow) throws -> [String] {
    var lines: [String] = []
    var seen: Set<ObjectIdentifier> = []
    // SwiftUI makes its elements when they are asked for. One that went
    // while the walk ran would leave its address to the next, which would
    // then be taken for seen and left out: every element walked is kept
    // until the walk is over.
    var kept: [NSObject] = []
    try walk(window, depth: 0, in: window, seen: &seen, kept: &kept, into: &lines)
    return lines
  }

  /// Deeper than any tree the app draws. One that goes on below this is
  /// not cut short: a dump with a part missing would be audited as whole.
  nonisolated static let deepest = 64

  private static func walk(
    _ element: NSObject, depth: Int, in window: NSWindow, seen: inout Set<ObjectIdentifier>,
    kept: inout [NSObject], into lines: inout [String]
  ) throws {
    guard depth <= deepest else { throw AXDumpError.tooDeep }
    // An element that is listed twice is written where it came first.
    guard seen.insert(ObjectIdentifier(element)).inserted else { return }
    kept.append(element)
    lines.append(line(for: element, depth: depth, in: window))
    let children = read("accessibilityChildren", or: "AXChildren", of: element) as? [Any] ?? []
    for case let child as NSObject in children {
      try walk(child, depth: depth + 1, in: window, seen: &seen, kept: &kept, into: &lines)
    }
  }

  private static func line(for element: NSObject, depth: Int, in window: NSWindow) -> String {
    func string(_ key: String, _ attribute: String) -> String? {
      switch read(key, or: attribute, of: element) {
      case let text as String: text
      case let text as NSAttributedString: text.string
      case let number as NSNumber: number.stringValue
      default: nil
      }
    }

    var parts: [(key: String, value: String?)] = [
      ("subrole", string("accessibilitySubrole", "AXSubrole")),
      ("label", string("accessibilityLabel", "AXDescription")),
      ("title", string("accessibilityTitle", "AXTitle")),
      ("value", string("accessibilityValue", "AXValue")),
      // What `.accessibilityValue(_:)` of a SwiftUI view arrives as.
      ("valueDescription", string("accessibilityValueDescription", "AXValueDescription")),
      ("help", string("accessibilityHelp", "AXHelp")),
      ("id", string("accessibilityIdentifier", "AXIdentifier")),
    ]
    if let enabled = read("accessibilityEnabled", getter: "isAccessibilityEnabled", of: element)
      as? NSNumber
    {
      parts.append(("enabled", enabled.boolValue ? "true" : "false"))
    }
    if let frame = (read("accessibilityFrame", or: "AXFrame", of: element) as? NSValue)?.rectValue,
      !frame.isEmpty
    {
      // From the window's top left corner, so a dump does not depend on
      // where the window stands on the screen.
      let x = Int((frame.minX - window.frame.minX).rounded())
      let y = Int((window.frame.maxY - frame.maxY).rounded())
      parts.append(
        ("frame", "\(x),\(y) \(Int(frame.width.rounded()))×\(Int(frame.height.rounded()))"))
    }
    parts.append(("actions", allowedActions(of: element)))
    parts.append(
      (
        "custom",
        names(read("accessibilityCustomActions", of: element)) {
          (action: NSAccessibilityCustomAction) in action.name
        }
      ))
    parts.append(
      (
        "rotors",
        names(read("accessibilityCustomRotors", of: element)) {
          (rotor: NSAccessibilityCustomRotor) in rotor.label
        }
      ))

    let role = string("accessibilityRole", "AXRole") ?? "AXUnknown"
    let attributes = parts.compactMap { part -> String? in
      guard let value = part.value, !value.isEmpty else { return nil }
      return "\(part.key)=\"\(AXAudit.quoted(value))\""
    }
    return String(repeating: "  ", count: depth) + ([role] + attributes).joined(separator: " ")
  }

  private static func names<T>(_ value: Any?, _ name: (T) -> String) -> String? {
    (value as? [Any])?.compactMap { ($0 as? T).map(name) }.joined(separator: ", ")
  }

  /// The value `element` gives for a property of the accessibility
  /// protocol, by the property's name, or else for the attribute of the
  /// older calls. A name the element does not answer to is not asked.
  private static func read(
    _ key: String, getter: String? = nil, or attribute: String? = nil, of element: NSObject
  ) -> Any? {
    if element.responds(to: NSSelectorFromString(getter ?? key)) {
      return element.value(forKey: key)
    }
    let older = NSSelectorFromString("accessibilityAttributeValue:")
    guard let attribute, element.responds(to: older) else { return nil }
    return element.perform(older, with: attribute as NSString)?.takeUnretainedValue()
  }

  private static let actions: [(name: String, selector: String)] = [
    ("press", "accessibilityPerformPress"),
    ("increment", "accessibilityPerformIncrement"),
    ("decrement", "accessibilityPerformDecrement"),
    ("showMenu", "accessibilityPerformShowMenu"),
    ("pick", "accessibilityPerformPick"),
    ("confirm", "accessibilityPerformConfirm"),
    ("cancel", "accessibilityPerformCancel"),
  ]

  /// The actions of the protocol that `element` says it takes now.
  private static func allowedActions(of element: NSObject) -> String? {
    let question = NSSelectorFromString("isAccessibilitySelectorAllowed:")
    guard element.responds(to: question), let method = element.method(for: question) else {
      return nil
    }
    // The question takes a selector, which no `perform` passes.
    typealias Question = @convention(c) (NSObject, Selector, Selector) -> Bool
    let isAllowed = unsafeBitCast(method, to: Question.self)
    let allowed = actions.filter { action in
      let selector = NSSelectorFromString(action.selector)
      return element.responds(to: selector) && isAllowed(element, question, selector)
    }
    // A view or a window of AppKit says yes to every one, which says
    // nothing about it.
    guard allowed.count < actions.count else { return nil }
    return allowed.map(\.name).joined(separator: ", ")
  }

  // MARK: - Menu bar

  private static func walk(_ menu: NSMenu, path: [String], into lines: inout [String]) {
    // SwiftUI fills in titles and enabled states when the menu's delegate
    // is told that the menu is about to show, as a key press tells it.
    menu.delegate?.menuNeedsUpdate?(menu)
    menu.update()
    for item in menu.items where !item.isSeparatorItem {
      let itemPath = path + [item.title]
      if let submenu = item.submenu {
        walk(submenu, path: itemPath, into: &lines)
      } else {
        lines.append(
          "menu path=\"\(AXAudit.quoted(itemPath.joined(separator: AXAudit.menuSeparator)))\""
            + " key=\"\(AXAudit.quoted(keyEquivalent(of: item)))\""
            + " enabled=\"\(item.isEnabled)\"")
      }
    }
  }

  /// The shortcut as the menu draws it: "⇧⌘Z", "Space", "" for none.
  static func keyEquivalent(of item: NSMenuItem) -> String {
    guard !item.keyEquivalent.isEmpty else { return "" }
    let named: [String: String] = [
      " ": "Space", "\r": "↩", "\u{8}": "⌫", "\u{7F}": "⌦", "\u{1B}": "⎋", "\t": "⇥",
      "\u{F700}": "↑", "\u{F701}": "↓", "\u{F702}": "←", "\u{F703}": "→",
      "\u{F729}": "Home", "\u{F72B}": "End",
    ]
    var flags = item.keyEquivalentModifierMask
    // A capital letter is the letter with Shift.
    if item.keyEquivalent != item.keyEquivalent.lowercased() { flags.insert(.shift) }
    var text = ""
    if flags.contains(.control) { text += "⌃" }
    if flags.contains(.option) { text += "⌥" }
    if flags.contains(.shift) { text += "⇧" }
    if flags.contains(.command) { text += "⌘" }
    return text + (named[item.keyEquivalent] ?? item.keyEquivalent.uppercased())
  }
}
