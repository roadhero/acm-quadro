import AppKit
import QuadroAppCore

/// Everything the views and flows reach outside the app for: the clock, the
/// time zone, the locale of what is spoken, announcements, Finder, the
/// Trash and the browser.
public struct UIEnvironment: Sendable {
  public var directories: AppDirectories
  public var now: @Sendable () -> Date
  public var timeZone: TimeZone
  /// For sentences that no view words: what the flows announce and the
  /// notices they raise. Views read the locale of their own environment.
  public var locale: Locale
  public var announce: @MainActor @Sendable (String) -> Void
  public var terminate: @MainActor @Sendable () -> Void
  public var reveal: @MainActor @Sendable (URL) -> Void
  public var trash: @Sendable (URL) throws -> Void
  /// Opens a page of the web in the browser.
  public var openLink: @MainActor @Sendable (URL) -> Void
  /// Whether the system's keyboard navigation is on, with which Tab reaches
  /// buttons and a button can be given the keyboard. Asked when it matters:
  /// the setting can change while the app runs.
  public var isFullKeyboardAccessEnabled: @MainActor @Sendable () -> Bool
  /// The folder in which this launch keeps what it exchanges with real
  /// devices, a folder for each device by its serial; `nil` for a launch
  /// that keeps none: the demo device and the staged frames.
  public var exchangeLog: URL?
  /// Seconds on a clock that only moves forward, for how long something
  /// has run. `now` is the clock people read, which the system and its
  /// owner can set while the app runs.
  public var uptime: @Sendable () -> TimeInterval
  /// Whether the devices are simulated: the composition root chose the demo
  /// provider. The window then says so on every page, and nothing takes
  /// that away. `false` for hardware, and for a staged frame of the design,
  /// which is drawn as the design has it.
  public var isSimulated: Bool
  /// Whether a write reaches a real device: the composition root chose the
  /// hardware provider. `false` for the demo device, for a staged frame
  /// and in every test. A first write is then preceded by a notice
  /// (`FirstWriteNoticeCopy`).
  public var isHardware: Bool
  /// The units, each on its firmware, that notice was accepted for.
  public var firstWriteNotice: FirstWriteNoticeRecord
  /// Opens the app again on real devices, read-only or not, and says what
  /// became of that launch; `nil` where that is not offered. Only the
  /// composition root gives one, and only to the demo device of a bundle:
  /// a staged frame, hardware and every test have none, and `live` gives
  /// none.
  public var openOnHardware:
    (@MainActor @Sendable (_ readOnly: Bool) async -> HardwareRelaunch.Outcome)?
  /// Whether the window offers to open the app on real devices: its
  /// devices are simulated, and the composition root said how.
  public var offersHardware: Bool { isSimulated && openOnHardware != nil }

  public init(
    directories: AppDirectories,
    now: @escaping @Sendable () -> Date,
    timeZone: TimeZone,
    locale: Locale,
    announce: @escaping @MainActor @Sendable (String) -> Void,
    terminate: @escaping @MainActor @Sendable () -> Void,
    reveal: @escaping @MainActor @Sendable (URL) -> Void,
    trash: @escaping @Sendable (URL) throws -> Void,
    isFullKeyboardAccessEnabled: @escaping @MainActor @Sendable () -> Bool = { false },
    isSimulated: Bool = false,
    exchangeLog: URL? = nil,
    uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    isHardware: Bool = false,
    openLink: @escaping @MainActor @Sendable (URL) -> Void = { _ in }
  ) {
    self.isHardware = isHardware
    self.openLink = openLink
    self.firstWriteNotice = FirstWriteNoticeRecord(in: directories.root)
    self.directories = directories
    self.now = now
    self.timeZone = timeZone
    self.locale = locale
    self.announce = announce
    self.terminate = terminate
    self.reveal = reveal
    self.trash = trash
    self.isFullKeyboardAccessEnabled = isFullKeyboardAccessEnabled
    self.isSimulated = isSimulated
    self.exchangeLog = exchangeLog
    self.uptime = uptime
  }
}

extension UIEnvironment {
  /// The system's clock, time zone and locale, VoiceOver, Finder, the Trash and
  /// the browser. The only place in the views' module that names any of
  /// them. `isSimulated`
  /// is the composition root's to say: it alone knows the provider.
  /// So is `exchangeLog`: it makes the provider that keeps the log.
  /// And so is `isHardware`.
  public static func live(
    directories: AppDirectories, isSimulated: Bool = false, exchangeLog: URL? = nil,
    isHardware: Bool = false
  ) -> UIEnvironment {
    UIEnvironment(
      directories: directories,
      now: Date.init,
      timeZone: .autoupdatingCurrent,
      locale: .autoupdatingCurrent,
      announce: { text in
        // Without a window there is nothing on screen to speak about.
        // `NSApp` is nil until the application object exists; `shared` is not.
        let application = NSApplication.shared
        guard let window = application.mainWindow ?? application.keyWindow else { return }
        NSAccessibility.post(
          element: window, notification: .announcementRequested,
          userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
          ])
      },
      terminate: { NSApplication.shared.terminate(nil) },
      reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
      trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
      isFullKeyboardAccessEnabled: { NSApplication.shared.isFullKeyboardAccessEnabled },
      isSimulated: isSimulated, exchangeLog: exchangeLog, isHardware: isHardware,
      openLink: { NSWorkspace.shared.open($0) })
  }
}
