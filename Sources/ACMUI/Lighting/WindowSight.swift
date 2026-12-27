import AppKit
import SwiftUI

/// What can be seen of a window, as the system says it.
struct WindowSight: Equatable, Sendable {
  /// Nothing of the window shows: it is covered whole, on another Space,
  /// or was never put on screen.
  var isOccluded = false
  /// The window is in the Dock.
  var isMiniaturised = false

  init() {}

  /// Of `window` now. A view without a window has nothing to be seen in.
  @MainActor init(of window: NSWindow?) {
    isOccluded = !(window?.occlusionState.contains(.visible) ?? false)
    isMiniaturised = window?.isMiniaturized ?? false
  }
}

/// Tells what can be seen of the window it lies in, and again whenever
/// that may have changed. It draws nothing.
struct WindowSightReader: NSViewRepresentable {
  var onChange: @MainActor (WindowSight) -> Void

  func makeNSView(context: Context) -> WindowSightView {
    let view = WindowSightView()
    view.setAccessibilityElement(false)
    return view
  }

  func updateNSView(_ view: WindowSightView, context: Context) {
    view.onChange = onChange
  }
}

final class WindowSightView: NSView {
  var onChange: (@MainActor (WindowSight) -> Void)?
  /// What was last told.
  private(set) var sight = WindowSight()

  /// When the window is asked again. The first three are the changes
  /// themselves. A window that becomes key or moves to another screen is
  /// one a person is looking at: it is asked then too, so that a change
  /// the system did not announce does not leave a preview standing still
  /// in a window that shows.
  static let changes = [
    NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
    NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification,
    NSWindow.didChangeScreenNotification,
  ]

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    super.viewWillMove(toWindow: newWindow)
    for name in Self.changes {
      NotificationCenter.default.removeObserver(self, name: name, object: window)
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard let window else { return }
    for name in Self.changes {
      NotificationCenter.default.addObserver(
        self, selector: #selector(windowChanged), name: name, object: window)
    }
    tell()
  }

  @objc private func windowChanged(_ notification: Notification) { tell() }

  /// In a turn of its own: the view comes into its window while the views
  /// around it are being made, when their state must not be changed.
  private func tell() {
    sight = WindowSight(of: window)
    let told = sight
    RunLoop.main.perform { [weak self] in
      MainActor.assumeIsolated { self?.onChange?(told) }
    }
  }
}
