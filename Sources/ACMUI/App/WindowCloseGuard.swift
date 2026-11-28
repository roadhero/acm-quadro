import AppKit
import SwiftUI

/// Asks before the window it lies in closes.
///
/// It draws nothing. It finds its window and puts a delegate of its own in
/// front of the one the window had, which goes on receiving every call but
/// the question whether the window may close.
struct WindowCloseGuard: NSViewRepresentable {
  /// Whether the window may close now. A `false` leaves it open; saying why
  /// is the callee's.
  let mayClose: @MainActor () -> Bool

  func makeNSView(context: Context) -> WindowCloseProbe {
    WindowCloseProbe(mayClose: mayClose)
  }

  func updateNSView(_ probe: WindowCloseProbe, context: Context) {
    probe.delegate.mayClose = mayClose
    // The window may have been given another delegate since.
    probe.install()
  }
}

/// The view that finds the window.
final class WindowCloseProbe: NSView {
  let delegate = WindowCloseDelegate()

  init(mayClose: @escaping @MainActor () -> Bool) {
    super.init(frame: .zero)
    delegate.mayClose = mayClose
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    super.viewWillMove(toWindow: newWindow)
    // The window that is left gets back the delegate it had.
    if let window, window !== newWindow, window.delegate === delegate {
      window.delegate = delegate.original
      delegate.original = nil
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    install()
  }

  /// Puts the guard's delegate in front of the window's. Called again, it
  /// changes nothing unless the window was given another delegate, which
  /// is then the one in the second place.
  func install() {
    guard let window, window.delegate !== delegate else { return }
    delegate.original = window.delegate
    window.delegate = delegate
  }
}

/// Answers whether the window may close, and passes every other call on to
/// the delegate the window had.
///
/// The class is not bound to the main actor, so that it can answer the
/// runtime's questions about what it responds to; the window calls its
/// delegate on the main thread only.
final class WindowCloseDelegate: NSObject {
  /// The delegate the window had. Not kept alive here: the window did not
  /// keep it alive either.
  weak var original: (any NSWindowDelegate)?
  var mayClose: @MainActor () -> Bool = { true }

  override func responds(to selector: Selector!) -> Bool {
    super.responds(to: selector) || (original?.responds(to: selector) ?? false)
  }

  override func forwardingTarget(for selector: Selector!) -> Any? {
    if let original, original.responds(to: selector) { return original }
    return super.forwardingTarget(for: selector)
  }
}

extension WindowCloseDelegate: NSWindowDelegate {
  /// The guard is asked first. When it lets the window close, the delegate
  /// the window had still has its say.
  @MainActor func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard mayClose() else { return false }
    return original?.windowShouldClose?(sender) ?? true
  }
}
