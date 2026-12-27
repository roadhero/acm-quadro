import AppKit
import QuadroAppCore
import SwiftUI

/// The alerts of the write and restore flows, presented over the view it
/// modifies: the window's alert on screen, one at a time, in the order
/// they were queued.
///
/// The text is the flows' (`FlowController.alertText`), from what the
/// models hold. A button asks the flows for its action, with the alert it
/// belongs to, and then takes the alert off the window; the next one
/// waiting is presented after it. No button writes or restores: the ones
/// that lead there open a review.
public struct FlowAlerts: ViewModifier {
  /// One button as the alert shows it.
  struct ShownButton: Equatable {
    var title: String
    var action: AlertAction
    var role: ButtonRole?
    /// Return presses it.
    var isDefault: Bool
    /// Escape presses it.
    var isEscape = false
  }

  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  /// The alert on screen; `nil` between two alerts, so that the second is
  /// presented anew and not painted into the first.
  @State private var presented: AlertRoute?
  /// The alert last presented: what the one that is closing still shows.
  @State private var last: AlertRoute?
  /// The alert whose button was pressed, until the flows have answered.
  @State private var resolving: AlertRoute?
  /// Whether the window has a sheet of the system's attached: one of the
  /// app's, an alert that is still closing, or a panel that asks for a file.
  @State private var windowHasSheet = false

  public init() {}

  public func body(content: Content) -> some View {
    let route = presented ?? last
    let text = route.map { root.flows.alertText(for: $0, locale: locale) }
    let isQuestion = route.map(Self.isQuestion) ?? false
    content
      .onChange(of: root.window.alert, initial: true) { _, _ in follow() }
      .onChange(of: root.window.sheet) { _, _ in follow() }
      .onChange(of: windowHasSheet) { _, _ in follow() }
      .background(
        AlertPanelWatcher(
          alertTitle: presented == nil ? nil : text?.title,
          escapeTitle: presented == nil ? nil : Self.escapeAddedTo(text, isQuestion: isQuestion),
          windowHasSheet: $windowHasSheet))
      .alert(text?.title ?? "", isPresented: isPresented, presenting: route) { route in
        let buttons = Self.buttons(of: text, isQuestion: isQuestion)
        ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in
          Button(button.title, role: button.role) {
            press(button.action, on: route)
          }
          .keyboardShortcut(button.isDefault ? .defaultAction : nil)
        }
      } message: { _ in
        Text(Self.message(of: text))
      }
      .dialogIcon(
        route.map { Image(symbol: Self.symbol(for: $0)).symbolRenderingMode(.multicolor) })
  }

  // MARK: - What the alert shows

  /// The buttons of `text` in its order, each with its own action.
  ///
  /// Return presses the default one, which the text names. Escape presses
  /// the safe one: the default one when it changes nothing, otherwise the
  /// first button that does. So wherever the safe button is the default
  /// it has both keys.
  ///
  /// The system gives a button one key. A button that is not the default
  /// gets Escape by the cancelling role. The default one gets Return by
  /// its shortcut, and Escape from `AlertEscapeKey`. Beside a destructive
  /// button the system adds a Cancel of its own unless a button has the
  /// cancelling role, so there the safe button has it even when it is the
  /// default one.
  ///
  /// The role also decides the side. The system puts a default button
  /// with the cancelling role on the left and one without it on the
  /// right, so in a question (`isQuestion`) the safe button has the role
  /// with or without a destructive button beside it: Cancel stands on the
  /// same side in every question.
  nonisolated static func buttons(
    of text: AlertText?, isQuestion: Bool = false
  ) -> [ShownButton] {
    guard let text else { return [] }
    func changesNothing(_ index: Int) -> Bool {
      text.buttons[index].action == .dismiss && !text.buttons[index].isDestructive
    }
    let escape =
      text.buttons.indices.contains(text.defaultButton) && changesNothing(text.defaultButton)
      ? text.defaultButton : text.buttons.indices.first(where: changesNothing)
    let hasDestructive = text.buttons.contains(where: \.isDestructive)
    return text.buttons.enumerated().map { index, button in
      let isDefault = index == text.defaultButton
      let cancels = index == escape && (!isDefault || hasDestructive || isQuestion)
      return ShownButton(
        title: button.title, action: button.action,
        role: button.isDestructive ? .destructive : cancels ? .cancel : nil,
        isDefault: isDefault, isEscape: index == escape)
    }
  }

  /// The title of the button that needs Escape added to its Return: the
  /// safe one, when it is the default one. `nil` when Escape has its
  /// button by the role already, and without a safe button.
  nonisolated static func escapeAddedTo(_ text: AlertText?, isQuestion: Bool = false) -> String? {
    buttons(of: text, isQuestion: isQuestion).first { $0.isEscape && $0.isDefault }?.title
  }

  /// Whether an alert asks before something is done, with Cancel as the
  /// way out, and not what to do after something happened.
  nonisolated static func isQuestion(_ route: AlertRoute) -> Bool {
    switch route {
    case .crossUnit, .deleteBackup, .quit, .openOnHardware: true
    case .verifyFailed, .disconnected, .writeFailed, .reconnected, .backupFailed, .nothingSent,
      .notOpenedOnHardware:
      false
    }
  }

  /// The alert to have on screen: the window's, while the window shows no
  /// sheet. Under a sheet an alert waits; it is not handed to the system
  /// behind the sheet, where it loses Return on its default button.
  nonisolated static func wanted(alert: AlertRoute?, sheet: SheetRoute?) -> AlertRoute? {
    sheet == nil ? alert : nil
  }

  /// The alert to present next, given the one that is presented and the
  /// one that is wanted. Another one in the place of the one on screen
  /// closes that one first; and nothing is presented while the window has
  /// a sheet attached, the closing alert included, so that every alert is
  /// presented anew on a window that is free.
  nonisolated static func step(
    presented: AlertRoute?, wanted: AlertRoute?, windowHasSheet: Bool
  ) -> AlertRoute? {
    if presented == wanted { return presented }
    if presented != nil { return nil }
    return windowHasSheet ? nil : wanted
  }

  /// The paragraphs, a blank line apart.
  nonisolated static func message(of text: AlertText?) -> String {
    (text?.paragraphs ?? []).joined(separator: "\n\n")
  }

  /// The symbol of an alert: a write that failed and one that did not
  /// start are an error; a disconnection, a reconnection and a question
  /// are a warning.
  nonisolated static func symbol(for route: AlertRoute) -> String {
    switch route {
    case .verifyFailed, .writeFailed, .backupFailed, .nothingSent: Symbols.blocked
    case .disconnected, .reconnected, .crossUnit, .deleteBackup, .quit, .openOnHardware,
      .notOpenedOnHardware:
      Symbols.warning
    }
  }

  // MARK: - Private

  private var isPresented: Binding<Bool> {
    Binding(
      get: { presented != nil },
      set: { isShown in
        guard !isShown, let route = presented else { return }
        presented = nil
        // Closed by a button, its action is on its way. Closed by anything
        // else, the alert is taken off as by the button that changes
        // nothing, so the ones waiting behind it are not held up. One the
        // flows took off in the meantime is left alone by `act`.
        Task { @MainActor in
          if resolving == nil { press(.dismiss, on: route) }
        }
      })
  }

  /// Brings the alert on screen in line with the window's. See `step`.
  private func follow() {
    let next = Self.step(
      presented: presented, wanted: Self.wanted(alert: root.window.alert, sheet: root.window.sheet),
      windowHasSheet: windowHasSheet)
    guard next != presented else { return }
    presented = next
    if let next { last = next }
  }

  private func press(_ action: AlertAction, on route: AlertRoute) {
    resolving = route
    Task { @MainActor in
      await Self.act(action, on: route, in: root)
      resolving = nil
    }
  }

  /// What a button of the alert `route` does: the flows are asked for its
  /// action, and then that alert is taken off the window. Only that one:
  /// the flows may have taken it off themselves while they were asked,
  /// and the one on screen by then is another button's to answer.
  ///
  /// The device is not passed on: an alert about a device acts on that
  /// one, whichever page shows.
  static func act(_ action: AlertAction, on route: AlertRoute, in root: AppRoot) async {
    await root.flows.resolve(action, on: nil, alert: route)
    if root.window.alert == route { root.window.dismissAlert() }
  }
}

/// The button that gives Escape to the default button of an alert.
///
/// The system's alert gives a button one key, and a default button has
/// Return. Where that button is the safe one, Escape has to press it too.
/// So the alert gets one more button that nobody sees or reaches, and that
/// assistive technology does not find, whose key is Escape and which
/// presses the default button.
///
/// It is put only into the panel of the alert it is for: one that shows
/// the alert's title and whose default button has the title that is asked
/// for. Any other panel on the window, like the one that asks for a file,
/// gets nothing. It is taken out again when another button is to have it,
/// when none is, and when the alert is gone.
@MainActor final class AlertEscapeHelper {
  /// The button nobody sees: without size, title or border.
  private final class EscapeButton: NSButton {}

  private(set) weak var button: NSButton?

  /// `panel` is the sheet attached to the window now, if any; `alertTitle`
  /// the title of the alert on screen and `buttonTitle` the title of its
  /// button that is to have Escape, or `nil` when none is. Safe to call at
  /// any time and any number of times.
  func update(in panel: NSWindow?, alertTitle: String?, buttonTitle: String?) {
    var target: NSButton?
    if let content = panel?.contentView, let alertTitle, let buttonTitle,
      Self.texts(in: content).contains(alertTitle),
      let standard = panel?.defaultButtonCell?.controlView as? NSButton,
      standard.title == buttonTitle
    {
      target = standard
    }
    if let button, button.target !== target || button.window !== panel || target == nil {
      button.removeFromSuperview()
      self.button = nil
    }
    guard let target, button == nil, let content = panel?.contentView else { return }
    let escape = EscapeButton(frame: .zero)
    escape.title = ""
    escape.isBordered = false
    escape.keyEquivalent = "\u{1B}"
    escape.refusesFirstResponder = true
    escape.setAccessibilityElement(false)
    escape.cell?.setAccessibilityElement(false)
    escape.target = target
    escape.action = #selector(NSButton.performClick(_:))
    content.addSubview(escape)
    button = escape
  }

  private static func texts(in view: NSView) -> [String] {
    ((view as? NSTextField).map { [$0.stringValue] } ?? [])
      + view.subviews.flatMap { texts(in: $0) }
  }
}

/// Follows the sheets of this view's window: says whether one is attached,
/// and keeps the alert's Escape button in step (`AlertEscapeHelper`).
private struct AlertPanelWatcher: NSViewRepresentable {
  let alertTitle: String?
  let escapeTitle: String?
  @Binding var windowHasSheet: Bool

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSView {
    let view = NSView(frame: .zero)
    view.setAccessibilityElement(false)
    context.coordinator.follow(view)
    return view
  }

  func updateNSView(_ view: NSView, context: Context) {
    let coordinator = context.coordinator
    coordinator.alertTitle = alertTitle
    coordinator.escapeTitle = escapeTitle
    coordinator.report = { [windowHasSheet = $windowHasSheet] hasSheet in
      if windowHasSheet.wrappedValue != hasSheet { windowHasSheet.wrappedValue = hasSheet }
    }
    coordinator.look()
  }

  @MainActor final class Coordinator: NSObject {
    var alertTitle: String?
    var escapeTitle: String?
    var report: (@MainActor (Bool) -> Void)?
    private let helper = AlertEscapeHelper()
    private weak var view: NSView?

    /// Every sheet that begins or ends on the view's window is looked at a
    /// turn of the main queue later, when it is attached or gone.
    func follow(_ view: NSView) {
      self.view = view
      for name in [NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification] {
        NotificationCenter.default.addObserver(
          self, selector: #selector(sheetChanged), name: name, object: nil)
      }
    }

    @objc private func sheetChanged(_ notification: Notification) {
      guard let window = notification.object as? NSWindow, window === view?.window else { return }
      DispatchQueue.main.async { [weak self] in self?.look() }
    }

    /// Looks at the window's sheet as it is now.
    func look() {
      let panel = view?.window?.attachedSheet
      helper.update(in: panel, alertTitle: alertTitle, buttonTitle: escapeTitle)
      // Told a turn later: this may run while the view is being updated.
      let hasSheet = panel != nil
      DispatchQueue.main.async { [weak self] in self?.report?(hasSheet) }
    }
  }
}
