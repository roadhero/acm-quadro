import CoreGraphics
import QuadroAppCore
import QuadroKit

/// One simulated device of a scenario.
public struct DemoUnit: Equatable, Sendable {
  public var serial: String
  public var firmware: Int
  public var label: String?

  public init(serial: String, firmware: Int, label: String? = nil) {
    self.serial = serial
    self.firmware = firmware
    self.label = label
  }
}

/// One frame of the design, as a state the app can be put into on simulated
/// devices. The design is a set of pictures, its frames, which is not part
/// of this repository: a scenario stages what one of them shows.
public struct DemoScenario: Identifiable, Sendable {
  /// `manual`: a frame with an open menu, which the app cannot photograph.
  public enum Capture: Sendable { case snapshot, manual }
  /// What the window shows: the app, or a page of the component gallery.
  public enum Surface: Sendable { case app, gallery(Int) }

  /// What the scenario has reached once it is staged; `nil` is not checked
  /// for the device state and "none showing" for a presentation.
  public struct Expected: Equatable, Sendable {
    /// The question of a restore, as a frame can say it. The routes of a
    /// restore carry the question itself (`RestoreConfirmation`), which
    /// only a device's model builds, so a frame names what it is about.
    public struct Restore: Equatable, Sendable {
      public var backup: Backup.ID
      /// The backup is of another unit: the alert that asks first shows,
      /// and no review yet. Otherwise the review of the restore shows.
      public var isCrossUnit: Bool
      public var discardsDraft: Bool

      public init(backup: Backup.ID, isCrossUnit: Bool, discardsDraft: Bool) {
        self.backup = backup
        self.isCrossUnit = isCrossUnit
        self.discardsDraft = discardsDraft
      }
    }

    public var state: DeviceState?
    public var sheet: SheetRoute?
    public var alert: AlertRoute?
    public var popover: PopoverRoute?
    /// A restore asked for. It stands for the sheet or the alert that
    /// asks, so `sheet` and `alert` are not compared when it is set.
    public var restoring: Restore?

    public init(
      state: DeviceState? = nil, sheet: SheetRoute? = nil, alert: AlertRoute? = nil,
      popover: PopoverRoute? = nil, restoring: Restore? = nil
    ) {
      self.state = state
      self.sheet = sheet
      self.alert = alert
      self.popover = popover
      self.restoring = restoring
    }

    /// Whether a sheet is to show: the one of `sheet`, or the review of
    /// the restore asked for.
    public var showsSheet: Bool {
      restoring.map { !$0.isCrossUnit } ?? (sheet != nil)
    }

    /// Whether an alert is to show: the one of `alert`, or the question
    /// about a backup of another unit.
    public var showsAlert: Bool {
      restoring.map(\.isCrossUnit) ?? (alert != nil)
    }
  }

  /// The scenario id: "3a" … "3br", "3ca" … "3cv", "3s1" … "3s4".
  public let id: String
  public let caption: String
  /// In points: 1180×780 or 1000×720.
  public let size: CGSize
  public let dark: Bool
  public let increaseContrast: Bool
  /// The `AppleAccentColor` value; `nil` is the system's default.
  public let accent: Int?
  public let units: [DemoUnit]
  public let capture: Capture
  public let surface: Surface
  public let expected: Expected
  /// Whether the window says that its devices are simulated, as the plain
  /// launch does (`UIEnvironment.isSimulated`). No frame of the design
  /// does: a frame is drawn as the design has it.
  public let marksDemo: Bool
  public let arrange: @MainActor @Sendable (AppRoot, DemoRig) async throws -> Void

  public init(
    id: String, caption: String, size: CGSize, dark: Bool = false,
    increaseContrast: Bool = false, accent: Int? = nil, units: [DemoUnit],
    capture: Capture = .snapshot, surface: Surface = .app, expected: Expected,
    marksDemo: Bool = false,
    arrange: @escaping @MainActor @Sendable (AppRoot, DemoRig) async throws -> Void
  ) {
    self.marksDemo = marksDemo
    self.id = id
    self.caption = caption
    self.size = size
    self.dark = dark
    self.increaseContrast = increaseContrast
    self.accent = accent
    self.units = units
    self.capture = capture
    self.surface = surface
    self.expected = expected
    self.arrange = arrange
  }

  /// This scenario as one that is looked at by hand: an open menu, which
  /// the app cannot photograph.
  func byHand() -> DemoScenario {
    DemoScenario(
      id: id, caption: caption, size: size, dark: dark, increaseContrast: increaseContrast,
      accent: accent, units: units, capture: .manual, surface: surface, expected: expected,
      marksDemo: marksDemo, arrange: arrange)
  }

  /// Every scenario, by area.
  public static var all: [DemoScenario] {
    gallery + chrome + chart + fan + sensors + lighting + device + review + write + restore
  }

  public static func named(_ id: String) -> DemoScenario? {
    all.first { $0.id == id }
  }
}
