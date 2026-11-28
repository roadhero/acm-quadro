import CoreGraphics
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// The review before a write and the two lists that lead to it: the
  /// unwritten changes from the header's pill, and the page's issues from
  /// the status row. A review is opened as the person opens it, through
  /// "Write to Device…".
  static let review: [DemoScenario] = [
    reviewFrame("3ak", "Unwritten changes", popover: .changes) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
    },
    reviewFrame("3al", "Review: four changes on two fans", opensReview: true) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
      try draft.set(.number(6000), for: .fan(1, .fallbackPower))
    },
    reviewFrame(
      "3am", "Review: the write brings a stop warning, curve points shown", opensReview: true,
      expanded: [.curve(fan: 0)]
    ) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
      try curveFromZero(draft)
    },
    reviewFrame("3an", "Review: settings the mode does not use", opensReview: true) { draft in
      try draft.set(.number(9000), for: .fan(0, .maxPower))
      try draft.set(.number(3800), for: .fan(0, .targetTemperature))
      try draft.set(.number(1000), for: .fan(0, .p))
      try draft.set(.number(800), for: .fan(0, .i))
      try draft.set(.number(80), for: .fan(0, .resetTime))
      try draft.set(.number(30), for: .fan(0, .hysteresis))
    },
    reviewFrame(
      "3ao", "Review: unverified firmware · Dark", dark: true,
      unit: DemoFixtures.unverifiedFirmware, opensReview: true
    ) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
    },
    reviewFrame("3ab", "Every issue of the page", popover: .issues) { draft in
      try curveFromZero(draft)
      try draft.set(.number(0), for: .fan(0, .fallbackPower))
      try draft.set(.source(.sensor(3)), for: .fan(0, .source))
    },
    // Not a frame of the design: more rows than the sheet is high, in the
    // smallest window, where the list has to scroll under its header.
    reviewFrame(
      "review-long", "Review: a list longer than the sheet", size: small, opensReview: true
    ) { draft in
      try DemoFixtures.applyFrameEdits(to: draft)
      for fan in 0..<4 {
        try draft.set(.number(4100 + 100 * fan), for: .fan(fan, .fallbackPower))
        try draft.set(.number(900 + 100 * fan), for: .fan(fan, .p))
        try draft.set(.number(3600 + 100 * fan), for: .fan(fan, .targetTemperature))
        try draft.set(.number(40 + 10 * fan), for: .fan(fan, .resetTime))
      }
      for sensor in 0..<4 {
        try draft.set(.number(10 * (sensor + 1)), for: .sensorOffset(sensor))
      }
    },
  ]

  private static let large = CGSize(width: 1180, height: 780)
  private static let small = CGSize(width: 1000, height: 720)

  /// Fan 1's page of `unit` with `edit` applied to its draft, and then the
  /// review asked for as the header's button asks, or `popover` open.
  private static func reviewFrame(
    _ id: String, _ caption: String, size: CGSize = large, dark: Bool = false,
    unit: DemoUnit = DemoFixtures.workstation, opensReview: Bool = false,
    popover: PopoverRoute? = nil, expanded: Set<ChangeRows.Row.ID> = [], edit: @escaping @MainActor @Sendable (Draft) throws -> Void
  ) -> DemoScenario {
    DemoScenario(
      id: id, caption: caption, size: size, dark: dark, units: [unit],
      expected: Expected(
        state: .draftPending, sheet: opensReview ? .review(serial: unit.serial, .draft) : nil,
        popover: popover),
      arrange: { root, _ in
        guard let device = root.model.device(serial: unit.serial) else {
          throw DemoRigError.unknownUnit(unit.serial)
        }
        try edit(device.draft)
        root.window.show(.fan(0), on: unit.serial)
        if opensReview {
          root.flows.requestWrite(on: device)
          root.window.expandedReviewRows = expanded
        }
        root.window.popover = popover
      })
  }

  /// Fan 1's curve from 0 % with nothing to hold a minimum, and the
  /// startup temperature Auto Setup gives such a curve.
  @MainActor private static func curveFromZero(_ draft: Draft) throws {
    try draft.edit(.autoSetup(fan: 0)) { config in
      config.fans[0].controller.curve = Curve(
        temperatures: [
          2200, 2450, 2710, 2960, 3210, 3470, 3720, 3970, 4230, 4480, 4730, 4990, 5240, 5490,
          5750, 6000,
        ],
        outputs: [0, 3, 7, 12, 18, 24, 30, 37, 44, 51, 59, 67, 75, 83, 91, 100].map { $0 * 100 })
      config.fans[0].controller.startupTemperature = 2600
    }
    try draft.set(.flag(false), for: .fan(0, .holdMinPower))
  }
}
