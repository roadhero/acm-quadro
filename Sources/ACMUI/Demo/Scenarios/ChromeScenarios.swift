import AppKit
import CoreGraphics
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// The frames of the window itself: no device, a device that cannot be
  /// read, an unverified firmware, two devices, changes on several pages,
  /// offline, the smallest window, a block on another page, and the
  /// sidebar hidden.
  ///
  /// No frame of the design, here or on any page, shows the demo banner or
  /// "Demo" in the sidebar: a frame is drawn as the design has it, and its
  /// root is not a simulated launch (`UIEnvironment.isSimulated`). The
  /// banner is the plain launch's, and `chrome-demo` alone stages that.
  static let chrome: [DemoScenario] = [
    DemoScenario(
      id: "3be", caption: "No device", size: large, units: [], expected: Expected(),
      arrange: { _, _ in }),
    DemoScenario(
      id: "3bf", caption: "Device could not be read · Dark", size: large, dark: true, units: [],
      // The state carries the checksums that did not match; the arrangement
      // checks its kind.
      expected: Expected(),
      arrange: { root, rig in
        let unit = DemoFixtures.workstation
        try await rig.attach(unit, unreadable: true)
        guard case .unreadable = root.model.device(serial: unit.serial)?.state else {
          throw DemoRigError.expectedNotReached(scenario: "3bf")
        }
        // As the window does when the app lists a device.
        root.window.reconcile(with: root.model.devices.map(\.id))
      }),
    frame("3bg", "Unverified firmware", unit: DemoFixtures.unverifiedFirmware),
    // The scenario `3bh`, the same warning over the Sensors page, is among
    // that page's scenarios.
    DemoScenario(
      id: "3bi", caption: "A character a fan name does not take", size: large,
      units: [DemoFixtures.workstation],
      expected: Expected(state: .inSync, popover: refusedFanNameCharacter),
      // What was typed stays in the field and is not the draft's, so the
      // field shows the device's name here, not the frame's "L".
      arrange: { root, _ in
        root.window.show(.fan(0), on: DemoFixtures.workstation.serial)
        root.window.pendingFocus = .field(.fan(0, .name))
        root.window.popover = refusedFanNameCharacter
      }),
    frame(
      "3bd", "Two devices", units: [DemoFixtures.workstation, DemoFixtures.testBench],
      state: .draftPending
    ) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
    },
    frame("3bc", "Changes on three pages", state: .draftPending) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
      try draft.set(.number(6000), for: .fan(1, .fallbackPower))
      try draft.set(.number(50), for: .sensorOffset(1))
      try draft.set(.text("Room"), for: .sensorName(2))
    },
    DemoScenario(
      id: "3g", caption: "Offline with a draft · Dark", size: large, dark: true,
      units: [DemoFixtures.workstation], expected: Expected(state: .offline),
      arrange: { root, rig in
        let serial = DemoFixtures.workstation.serial
        guard let device = root.model.device(serial: serial) else {
          throw DemoRigError.unknownUnit(serial)
        }
        try DemoFixtures.applyFrameEdits(to: device.draft)
        try await rig.detach(serial)
      }),
    frame("3c", "Smallest window, a block on the page", size: small, state: .draftPending) {
      try blockedDraft($0)
    },
    frame(
      "3d", "Smallest window, unverified firmware", size: small,
      unit: DemoFixtures.unverifiedFirmware, state: .draftPending
    ) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
    },
    frame("3aa", "A block on another page", state: .draftPending) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
      // One block that is Fan 2's alone.
      try draft.set(.number(12000), for: .fan(1, .fallbackPower))
    },
    // Not a frame of the design: the smallest window with the sidebar
    // hidden, where the header has to clear the window's buttons.
    DemoScenario(
      id: "chrome-collapsed", caption: "Smallest window, sidebar hidden", size: small,
      units: [DemoFixtures.workstation], expected: Expected(state: .draftPending),
      arrange: { root, _ in
        let serial = DemoFixtures.workstation.serial
        guard let device = root.model.device(serial: serial) else {
          throw DemoRigError.unknownUnit(serial)
        }
        try blockedDraft(device.draft)
        hideSidebar()
      }),
    // Not a frame of the design: a write was interrupted, the device came
    // back and its read failed. On an unverified firmware, so the banner
    // and the row of the save that was not confirmed both stand above
    // the empty state.
    DemoScenario(
      id: "chrome-unreadable-unsaved",
      caption: "Could not be read after an interrupted write, unverified firmware", size: large,
      units: [DemoFixtures.unverifiedFirmware],
      // The state carries the checksums that did not match; the
      // arrangement checks its kind.
      expected: Expected(),
      arrange: { root, rig in
        let unit = DemoFixtures.unverifiedFirmware
        guard let device = root.model.device(serial: unit.serial) else {
          throw DemoRigError.unknownUnit(unit.serial)
        }
        try DemoFixtures.applyFrameEdits(to: device.draft)
        try await rig.arm(.disconnectedMidWrite, on: unit.serial)
        root.flows.requestWrite(on: device)
        await root.flows.confirm(.draft, on: device)
        try await rig.detach(unit.serial)
        await rig.simulator(unit.serial)?.reconnect()
        try await rig.attach(unit, unreadable: true)
        guard case .unreadable = device.state, !device.unsavedReports.isEmpty else {
          throw DemoRigError.expectedNotReached(scenario: "chrome-unreadable-unsaved")
        }
        // The alert about the write that was interrupted is not this picture's.
        root.window.sheet = nil
        while root.window.alert != nil { root.window.dismissAlert() }
      }),
    // Not a frame of the design: the window of the plain launch, which
    // says on every page that its device is simulated.
    DemoScenario(
      id: "chrome-demo", caption: "The plain launch: demo banner and sidebar word", size: large,
      units: [DemoFixtures.workstation], expected: Expected(state: .inSync), marksDemo: true,
      arrange: { root, _ in
        root.window.show(.fan(0), on: DemoFixtures.workstation.serial)
      }),
  ]

  /// "ü" typed after "L" into the name of Fan 1.
  static let refusedFanNameCharacter = PopoverRoute.nameError(
    .fan(0, .name), NameInput.filter(old: "L", new: "Lü").refusal ?? "")

  private static let large = CGSize(width: 1180, height: 780)
  private static let small = CGSize(width: 1000, height: 720)

  /// A frame of one page, Fan 1's unless another is named, of the first of
  /// `units`, with `edit` applied to that unit's draft.
  private static func frame(
    _ id: String, _ caption: String, size: CGSize = large, dark: Bool = false,
    unit: DemoUnit = DemoFixtures.workstation, units: [DemoUnit]? = nil, page: Page = .fan(0),
    state: DeviceState = .inSync, edit: (@MainActor @Sendable (Draft) throws -> Void)? = nil
  ) -> DemoScenario {
    let units = units ?? [unit]
    let serial = units[0].serial
    return DemoScenario(
      id: id, caption: caption, size: size, dark: dark, units: units,
      expected: Expected(state: state),
      arrange: { root, _ in
        guard let device = root.model.device(serial: serial) else {
          throw DemoRigError.unknownUnit(serial)
        }
        try edit?(device.draft)
        root.window.show(page, on: serial)
      })
  }

  /// The draft of the frames with Fan 1's minimum above its maximum: four
  /// changes and one block.
  @MainActor private static func blockedDraft(_ draft: Draft) throws {
    try DemoFixtures.applyFrameEdits(to: draft)
    try draft.set(.number(9500), for: .fan(0, .minPower))
  }

  /// Hides the sidebar of the window on screen, as View › Hide Sidebar
  /// does, at once and without its animation. Staged without a window
  /// there is no sidebar, and nothing happens.
  @MainActor private static func hideSidebar() {
    for window in NSApplication.shared.windows where window.isVisible {
      guard let content = window.contentView, let split = splitView(in: content),
        let controller = split.delegate as? NSSplitViewController
      else { continue }
      controller.splitViewItems.first?.isCollapsed = true
    }
  }

  @MainActor private static func splitView(in view: NSView) -> NSSplitView? {
    if let split = view as? NSSplitView { return split }
    for subview in view.subviews {
      if let split = splitView(in: subview) { return split }
    }
    return nil
  }
}
