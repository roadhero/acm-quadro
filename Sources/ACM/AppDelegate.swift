import ACMUI
import AppKit

/// The application delegate: activation and termination.
final class AppDelegate: NSObject, NSApplicationDelegate {
  /// Started from a shell there is no Info.plist, and the process would get
  /// neither a Dock icon nor a menu bar.
  private var isUnbundled: Bool { Bundle.main.bundleIdentifier == nil }

  /// What the window shows; set by the app before it finishes launching.
  var root: AppRoot?

  func applicationWillFinishLaunching(_ notification: Notification) {
    if isUnbundled {
      NSApplication.shared.setActivationPolicy(.regular)
    }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // Best effort: the system does not always let a process started from a
    // shell come to the front. What needs the app active starts the bundle
    // with `open`.
    if isUnbundled {
      NSApplication.shared.activate()
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }

  /// Quitting is refused while a write runs and asks first while there is
  /// work that would be lost. The alert's Quit comes back here with the
  /// person's agreement on record.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    QuitGuard.terminateReply(root)
  }
}
