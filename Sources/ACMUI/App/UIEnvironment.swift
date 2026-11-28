import AppKit
import QuadroAppCore

/// Everything the views and flows reach outside the app for: the clock, the
/// time zone, the locale of what is spoken, announcements, Finder and the
/// Trash.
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
  /// The firmware versions that notice was accepted for.
  public var firstWriteNotice: FirstWriteNoticeRecord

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
    isHardware: Bool = false
  ) {
    self.isHardware = isHardware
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
  /// The system's clock, time zone and locale, VoiceOver, Finder and the Trash. The
  /// only place in the views' module that names any of them. `isSimulated`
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
      isSimulated: isSimulated, exchangeLog: exchangeLog, isHardware: isHardware)
  }
}
