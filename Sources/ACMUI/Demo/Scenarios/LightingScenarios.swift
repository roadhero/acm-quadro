import CoreGraphics
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// The Lighting page: the four zones of the frames as they are read, in
  /// the window's sizes and appearances, with drafts that move, cover and
  /// remove zones, and on units whose lighting the app keeps as stored.
  ///
  /// The preview is paused at its first moment in every one of them, so
  /// that two pictures of a scenario are the same picture.
  static let lighting: [DemoScenario] = [
    lightingPage("3ca", "Lighting, in sync"),
    lightingPage("3cb", "Lighting, in sync · smallest window", size: small),
    lightingPage("3cc", "Lighting · Dark", dark: true),
    lightingPage("3cd", "Lighting · Increase Contrast", increaseContrast: true),
    lightingPage(
      "3cf", "Factory lighting, 90 LEDs, zone 5’s hatched colour", unit: DemoFixtures.factoryLit,
      zone: 4, ledsOnTheStrip: Lighting.ledLimit),
    lightingPage("3cg", "Strip off") { draft in
      try draft.set(.flag(false), for: .strip(.isOn))
    },
    lightingPage("3ch", "No zone in use") { draft in
      for zone in 0..<4 { try draft.removeZone(zone) }
    },
    lightingPage("3cj", "Last LED moved by the keyboard", zone: 1) { draft in
      // LEDs 16 to 40 become 16 to 43, one LED to a key, as one step.
      for count in 26...28 {
        try draft.setRange(zone: 1, first: 15, count: count, coalescing: true)
      }
      draft.endCoalescing()
    },
    lightingPage("3ck", "A zone covered on every LED", zone: 3) { draft in
      // Zone 4 on LEDs 46 to 60, all of them zone 3's.
      try draft.setRange(zone: 3, first: 45, count: 15)
    },
    lightingPage(
      "3cl", "Zones past the strip: 30 LEDs set, layout to 90", zone: 3, ledsOnTheStrip: 30
    ) { draft in
      try draft.setRange(zone: 3, first: 60, count: 30)
    },
    // What these four are about is below the window's edge: the keyboard
    // in a field under it brings it up, and the row over that field with
    // it.
    lightingPage(
      "3cn", "Six colours, add and remove · smallest window", size: small, zone: 1,
      edit: { draft in
        // A colour change with as many colours as its list takes.
        try draft.chooseEffect(zone: 1, .colourChange)
        try draft.set(.number(6), for: .light(1, .parameter(slot: 1)))
        draft.endCoalescing()
      },
      // Speed, the row under the list of colours.
      then: { root, _, _ in show(.light(1, .parameter(slot: 0)), in: root) }),
    lightingPage(
      "3co", "Scanner: every control", zone: 1,
      edit: { draft in try draft.chooseEffect(zone: 1, .scanner) },
      // The longest interval, the last of its sliders.
      then: { root, _, _ in show(.light(1, .parameter(slot: 5)), in: root) }),
    lightingPage(
      "3cp", "Colour switch: three steps",
      then: { root, _, _ in show(.light(0, .parameter(slot: 3)), in: root) }),
    lightingPage(
      "3cq", "Speed follows a sensor, with “Preview at”", zone: 1,
      edit: { draft in
        // Breathing's speed from 10 at 20 °C to 100 at 70 °C of sensor 1.
        try draft.set(.lightSource(.sensor(0)), for: .light(1, .source))
        try draft.set(.flag(true), for: .light(1, .firstFollows))
        try draft.set(.number(20), for: .light(1, .firstInputLow))
        try draft.set(.number(70), for: .light(1, .firstInputHigh))
        try draft.set(.number(10), for: .light(1, .firstOutputLow))
        try draft.set(.number(100), for: .light(1, .firstOutputHigh))
      },
      then: { root, _, serial in
        // The preview drawn as at 45 °C, not at what the sensor reads.
        root.window.setPreviewValue(45, of: .sensor(0), on: serial)
        // The strip's brightness, under the zone's last group, in which
        // "Preview at" stands.
        show(.strip(.brightness), in: root)
      }),
    lightingPage("3cr", "Unknown effect (code 6)", unit: DemoFixtures.unknownEffect, zone: 2),
    lightingPage(
      "lighting-unknown-source", "A stored source this app does not know",
      unit: DemoFixtures.unknownSource, zone: 1),
    lightingPage(
      "3cs", "A stored effect that needs a computer", unit: DemoFixtures.computerFed, zone: 2),
    // Speed is the one kept as stored; Intensity is the row under it.
    lightingPage(
      "3ct", "A parameter outside its range", unit: DemoFixtures.outsideRange, zone: 1,
      then: { root, _, _ in show(.light(1, .parameter(slot: 1)), in: root) }),
    lightingPage(
      "3cv", "Disconnected with a draft · Dark", dark: true, zone: 1, state: .offline,
      edit: { draft in try draft.chooseEffect(zone: 1, .wave) },
      then: { _, rig, serial in try await rig.detach(serial) }),
    // The review of a draft that dims the strip, gives zone 2 another
    // effect, recolours zone 3 and puts zone 4 under zone 3 on every LED;
    // the new effect's settings are open.
    lightingPage(
      "3cw", "Review: strip, an effect changed, a colour, a covered zone", zone: 1,
      sheet: .review(serial: DemoFixtures.workstation.serial, .draft),
      edit: { draft in
        try draft.set(.number(128), for: .strip(.brightness))
        try draft.chooseEffect(zone: 1, .wave)
        try draft.setColour(zone: 2, slot: 0, HSV(hue: 1280, saturation: 255, value: 255))
        try draft.setRange(zone: 3, first: 45, count: 15)
        draft.endCoalescing()
      },
      then: { root, _, serial in
        try review(root, serial, expanded: [.field(.light(1, .effect))])
      }),
    // Zones 2 and 4 exchanged, "Fans" and "Back" with them: the names go
    // too, so the write has two parts.
    lightingPage(
      "3cx", "Review: zone order with names, two parts", zone: 3,
      sheet: .review(serial: DemoFixtures.workstation.serial, .draft),
      edit: { draft in try draft.moveZone(1, to: 3) },
      then: { root, _, serial in try review(root, serial) }),
    // A lighting setting written: the sheet at its end.
    lightingPage(
      "3cy", "Written and verified, with lighting", zone: 1, state: .inSync,
      sheet: .writing(
        serial: DemoFixtures.workstation.serial, WritePlan(passes: [.config], isRestore: false)),
      edit: { draft in try draft.set(.number(40), for: .light(1, .parameter(slot: 0))) },
      then: { root, _, serial in
        guard let device = root.model.device(serial: serial) else {
          throw DemoRigError.unknownUnit(serial)
        }
        root.flows.requestWrite(on: device)
        await root.flows.confirm(.draft, on: device)
      }),
    // An open menu cannot be photographed: staged up to the closed menu.
    lightingPage("3cz", "Lighting presets menu").byHand(),
    lightingPage(
      "3da", "Save lighting as a preset",
      sheet: .saveLightPreset(serial: DemoFixtures.workstation.serial),
      then: { root, _, serial in
        guard let device = root.model.device(serial: serial) else {
          throw DemoRigError.unknownUnit(serial)
        }
        LightPresetActions(root: root).askToSave(of: device)
        PresetActions(root: root).type("Evening")
      }),
    lightingSidebar,
  ]

  /// The sidebar's words for the lighting of three devices: four zones
  /// with a change not yet written, a strip that is off, no zone in use.
  static let lightingSidebar = DemoScenario(
    id: "3dc", caption: "Sidebar: “Off”, “No zones”, “4 zones” with badge", size: large,
    units: [DemoFixtures.workstation, DemoFixtures.stripOff, DemoFixtures.noZones],
    expected: Expected(state: .draftPending),
    arrange: { root, _ in
      let serial = DemoFixtures.workstation.serial
      guard let device = root.model.device(serial: serial) else {
        throw DemoRigError.unknownUnit(serial)
      }
      try root.model.stripLengths.setLength(DemoFixtures.ledsOnTheStrip, for: serial)
      try device.draft.set(.number(40), for: .light(1, .parameter(slot: 0)))
      root.window.setLightingSelection(
        LightingSelection(zone: 1, isPlaying: false), of: serial)
      root.window.show(.lighting, on: serial)
      // The second opens as well: its row says "Off". A third open device
      // does not fit the window's height: its row, "No zones", is the one
      // "No zone in use" shows.
      root.window.expanded.insert(DemoFixtures.stripOff.serial)
    })

  /// Asks the page for `field`, as "Show" of an issue does: the page
  /// scrolls to it and it takes the keyboard.
  @MainActor private static func show(_ field: FieldID, in root: AppRoot) {
    root.window.pendingFocus = .field(field)
  }

  /// The review asked for as the header's button asks, with `expanded`
  /// of its rows open.
  @MainActor private static func review(
    _ root: AppRoot, _ serial: String, expanded: Set<ChangeRows.Row.ID> = []
  ) throws {
    guard let device = root.model.device(serial: serial) else {
      throw DemoRigError.unknownUnit(serial)
    }
    root.flows.requestWrite(on: device)
    root.window.expandedReviewRows = expanded
  }

  private static let large = CGSize(width: 1180, height: 780)
  private static let small = CGSize(width: 1000, height: 720)

  /// The Lighting page of `unit` with `zone` in the editor, counted from
  /// 0, the strip's number of LEDs set, `edit` applied to the draft and
  /// `then` done to the window and the rig. Without an edit the device stays in sync.
  private static func lightingPage(
    _ id: String, _ caption: String, size: CGSize = large, dark: Bool = false,
    increaseContrast: Bool = false, unit: DemoUnit = DemoFixtures.workstation, zone: Int = 0,
    ledsOnTheStrip: Int = DemoFixtures.ledsOnTheStrip, state: DeviceState? = nil,
    sheet: SheetRoute? = nil,
    edit: (@MainActor @Sendable (Draft) throws -> Void)? = nil,
    then: (@MainActor @Sendable (AppRoot, DemoRig, String) async throws -> Void)? = nil
  ) -> DemoScenario {
    DemoScenario(
      id: id, caption: caption, size: size, dark: dark, increaseContrast: increaseContrast,
      units: [unit],
      expected: Expected(
        state: state ?? (edit == nil ? .inSync : .draftPending), sheet: sheet),
      arrange: { root, rig in
        guard let device = root.model.device(serial: unit.serial) else {
          throw DemoRigError.unknownUnit(unit.serial)
        }
        // The rig's own file: nothing of the person's is written.
        if root.model.stripLengths.length(for: unit.serial) != ledsOnTheStrip {
          try root.model.stripLengths.setLength(ledsOnTheStrip, for: unit.serial)
        }
        try edit?(device.draft)
        root.window.setLightingSelection(
          LightingSelection(zone: zone, isPlaying: false), of: unit.serial)
        root.window.show(.lighting, on: unit.serial)
        try await then?(root, rig, unit.serial)
      })
  }
}
