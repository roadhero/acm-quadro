import CoreGraphics
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// The frames of the curve editor: Fan 1's page of the workstation, in
  /// the states the chart has to draw, and after them the states of the
  /// card around it: its source sensor, Auto Setup and a marker's popover.
  static let chart: [DemoScenario] = [
    chartFrame("3a", caption: "Curve, in sync"),
    chartFrame("3b", caption: "Draft against the device · Dark", dark: true, state: .draftPending) {
      draft, _ in
      try DemoFixtures.applyFrameEdits(to: draft)
    },
    // Purple, so that the selection ring is seen to take the accent while
    // the curve keeps its own colour.
    chartFrame("3e", caption: "Point selected · Dark · Purple accent", dark: true, accent: 5) {
      _, window in
      window.curve.selected = 7
    },
    chartFrame(
      "3f", caption: "Draft against the device · Increase Contrast", increaseContrast: true,
      state: .draftPending
    ) { draft, _ in
      try DemoFixtures.applyFrameEdits(to: draft)
    },
    chartFrame("3k", caption: "Pointer over point 6") { _, window in
      window.curve.hovered = 5
    },
    chartFrame(
      "3l", caption: "Point 9 dragged to point 10’s temperature · Dark", dark: true,
      state: .draftPending
    ) { draft, window in
      try draft.setCurvePoint(fan: 0, point: 8, temperature: 4430, output: 6000)
      window.curve = CurveSelection(selected: 8, dragging: 8)
    },
    chartFrame("3m", caption: "Point 8 selected") { _, window in
      window.curve.selected = 7
    },
    chartFrame("3x", caption: "Curve temperatures decrease", state: .draftPending) { draft, _ in
      try draft.set(.number(2800), for: .fan(0, .curveTemperature(point: 6)))
    },
    chartFrame("3ac", caption: "Curve from 0 %, hold minimum off", state: .draftPending) {
      draft, _ in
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
    },
    chartFrame("3ag", caption: "Maximum power 0 %", state: .draftPending) { draft, _ in
      try draft.set(.number(0), for: .fan(0, .minPower))
      try draft.set(.number(0), for: .fan(0, .maxPower))
    },
    chartFrame(
      "3ah", caption: "Curve from 0 %, minimum held at 0 % · Dark", dark: true,
      state: .draftPending
    ) { draft, _ in
      try draft.edit(.autoSetup(fan: 0)) { config in
        config.fans[0].controller.curve.outputs =
          [0, 2, 6, 11, 16, 21, 28, 34, 41, 49, 57, 65, 73, 82, 91, 100].map { $0 * 100 }
      }
      try draft.set(.number(0), for: .fan(0, .minPower))
    },
    chartFrame("3h", caption: "Source sensor not connected", state: .draftPending) { draft, _ in
      try draft.set(.source(.sensor(3)), for: .fan(0, .source))
    },
    chartFrame("3i", caption: "No source sensor chosen", state: .draftPending) { draft, _ in
      try draft.set(.source(ControllerSource.none), for: .fan(0, .source))
    },
    // The form opens from the curve as it is; what a person types into it
    // is the popover's own and is not staged.
    chartFrame("3n", caption: "Auto Setup open", popover: .autoSetup) { _, window in
      window.popover = .autoSetup
    },
    chartFrame(
      "3o", caption: "Why the source sensor is marked", popover: .unproven(.fan(0, .source))
    ) { _, window in
      window.popover = .unproven(.fan(0, .source))
    },
  ]

  /// A frame of the workstation's first fan page, with the draft and the
  /// window arranged by `arrange`.
  private static func chartFrame(
    _ id: String, caption: String, dark: Bool = false, increaseContrast: Bool = false,
    accent: Int? = nil, state: DeviceState = .inSync, popover: PopoverRoute? = nil,
    arrange: @escaping @MainActor @Sendable (Draft, WindowState) throws -> Void = { _, _ in }
  ) -> DemoScenario {
    let unit = DemoFixtures.workstation
    return DemoScenario(
      id: id, caption: caption, size: CGSize(width: 1180, height: 780), dark: dark,
      increaseContrast: increaseContrast, accent: accent, units: [unit],
      expected: Expected(state: state, popover: popover),
      arrange: { root, _ in
        guard let device = root.model.device(serial: unit.serial) else {
          throw DemoRigError.unknownUnit(unit.serial)
        }
        try arrange(device.draft, root.window)
      })
  }
}
