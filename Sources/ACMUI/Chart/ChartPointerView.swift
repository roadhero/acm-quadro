import AppKit
import SwiftUI

/// What the pointer does over the chart, in the chart's own coordinates.
enum ChartPointerEvent: Equatable, Sendable {
  case down(CGPoint)
  /// How far the pointer is from where it went down, and whether Option is
  /// held at this very event: it can go down or up in the middle of a drag.
  case dragged(translation: CGSize, fine: Bool)
  case up
  /// The pointer is over the chart at this place, or has left it.
  case hover(CGPoint?)
  /// The window is no longer the key window: neither the pointer's nor a
  /// key's release will arrive.
  case interrupted
}

/// Takes the pointer for the whole chart. An AppKit view, not a SwiftUI
/// gesture: it gets every event with the modifier keys of that event, keeps
/// a drag that leaves its bounds, and can be driven in a window that is not
/// on screen.
struct ChartPointerCatcher: NSViewRepresentable {
  var onEvent: (ChartPointerEvent) -> Void

  func makeNSView(context: Context) -> ChartPointerView {
    let view = ChartPointerView()
    // The points are reached through their accessibility elements.
    view.setAccessibilityElement(false)
    return view
  }

  func updateNSView(_ view: ChartPointerView, context: Context) {
    view.onEvent = onEvent
    view.isEnabled = context.environment.isEnabled
  }
}

final class ChartPointerView: NSView {
  var onEvent: ((ChartPointerEvent) -> Void)?
  /// A disabled page takes no pointer.
  var isEnabled = true

  private var pressedAt: CGPoint?
  private var tracking: NSTrackingArea?

  // Top left origin, as the views it lies over.
  override var isFlipped: Bool { true }

  // A drag on the chart moves a point, never the window.
  override var mouseDownCanMoveWindow: Bool { false }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    guard let window else { return }
    center.addObserver(
      self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification,
      object: window)
  }

  @objc private func windowDidResignKey(_ notification: Notification) {
    pressedAt = nil
    onEvent?(.interrupted)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self)
    addTrackingArea(area)
    tracking = area
  }

  override func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    let location = location(of: event)
    pressedAt = location
    onEvent?(.down(location))
  }

  override func mouseDragged(with event: NSEvent) {
    guard let pressedAt else { return }
    let location = location(of: event)
    onEvent?(
      .dragged(
        translation: CGSize(width: location.x - pressedAt.x, height: location.y - pressedAt.y),
        fine: event.modifierFlags.contains(.option)))
  }

  override func mouseUp(with event: NSEvent) {
    guard pressedAt != nil else { return }
    pressedAt = nil
    onEvent?(.up)
  }

  override func mouseEntered(with event: NSEvent) { hover(event) }
  override func mouseMoved(with event: NSEvent) { hover(event) }

  override func mouseExited(with event: NSEvent) {
    onEvent?(.hover(nil))
  }

  private func hover(_ event: NSEvent) {
    guard isEnabled else { return }
    onEvent?(.hover(location(of: event)))
  }

  private func location(of event: NSEvent) -> CGPoint {
    convert(event.locationInWindow, from: nil)
  }
}
