import CoreGraphics
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// The fan pages outside the curve editor: the other three modes, an empty
  /// channel, a channel whose settings are mostly unconfirmed, and the
  /// blocks and warnings that show in a form.
  static let fan: [DemoScenario] = [
    fanPage("3p", "Power preset") { draft in
      try draft.set(.mode(.powerPreset), for: .fan(0, .mode))
      try draft.set(.number(5500), for: .fan(0, .presetPower))
    },
    fanPage("3q", "Target temperature · named speed", dark: true) { draft in
      try draft.set(.mode(.targetTemperature), for: .fan(0, .mode))
    },
    fanPage("3r", "Target temperature · User defined") { draft in
      try draft.set(.mode(.targetTemperature), for: .fan(0, .mode))
      try setControllerValues(
        PIDSettings(p: 1800, i: 1000, d: 50, resetTime: 30, hysteresis: 15), in: draft)
    },
    fanPage("3s", "Follow fan", fan: 2),
    fanPage("3t", "Fan 4 · empty channel: 0 rpm and 0 A, stated plainly", fan: 3),
    fanPage("3u", "Fan 2 · most settings unconfirmed", fan: 1, dark: true),
    fanPage("3v", "Percentage outside 0–100") { draft in
      try draft.set(.number(12000), for: .fan(0, .fallbackPower))
    },
    fanPage("3w", "Minimum above maximum", dark: true) { draft in
      try draft.set(.number(9500), for: .fan(0, .minPower))
      try draft.set(.number(9000), for: .fan(0, .maxPower))
    },
    fanPage("3y", "Follows itself") { draft in
      try draft.set(.mode(.follow(fan: 0)), for: .fan(0, .mode))
    },
    fanPage("3z", "Follows a follower", dark: true) { draft in
      try draft.set(.mode(.follow(fan: 2)), for: .fan(0, .mode))
    },
    fanPage("3ad", "Can stop at its 0 % preset") { draft in
      try draft.set(.mode(.powerPreset), for: .fan(0, .mode))
      try draft.set(.number(0), for: .fan(0, .presetPower))
    },
    fanPage("3ae", "Can stop below its target temperature", dark: true) { draft in
      try draft.set(.mode(.targetTemperature), for: .fan(0, .mode))
      try draft.set(.flag(false), for: .fan(0, .holdMinPower))
    },
    fanPage("3af", "Can stop on its fallback power") { draft in
      try draft.set(.number(0), for: .fan(0, .fallbackPower))
    },
    fanPage("3ai", "Follower can stop because Fan 2 can", fan: 2) { draft in
      // Fan 2's curve from 0 % with nothing to hold it, and Fan 3's own
      // fallback at 0 %.
      try draft.set(.flag(false), for: .fan(1, .holdMinPower))
      for point in 0..<16 {
        let output = Int((100 * Double(point) / 15).rounded()) * 100
        try draft.set(.number(output), for: .fan(1, .curveOutput(point: point)))
      }
      try draft.set(.number(0), for: .fan(2, .fallbackPower))
    },
    fanPage("3aj", "Values outside the usual range", dark: true) { draft in
      try draft.set(.mode(.targetTemperature), for: .fan(0, .mode))
      try draft.set(.number(4500), for: .fan(0, .targetTemperature))
      try draft.set(.number(400), for: .fan(0, .resetTime))
    },
    fanPage("3br", "Factor P and hysteresis outside the usual range") { draft in
      try draft.set(.mode(.targetTemperature), for: .fan(0, .mode))
      try setControllerValues(
        PIDSettings(p: 5200, i: 1200, d: 0, resetTime: 40, hysteresis: 5), in: draft)
    },
  ]

  /// The page of `fan` on the unit of the frames, with `edit` applied to its
  /// draft. Without an edit the device stays in sync.
  private static func fanPage(
    _ id: String, _ caption: String, fan: Int = 0, dark: Bool = false,
    edit: (@MainActor @Sendable (Draft) throws -> Void)? = nil
  ) -> DemoScenario {
    let serial = DemoFixtures.workstation.serial
    return DemoScenario(
      id: id, caption: caption, size: CGSize(width: 1180, height: 780), dark: dark,
      units: [DemoFixtures.workstation],
      expected: Expected(state: edit == nil ? .inSync : .draftPending),
      arrange: { root, _ in
        guard let device = root.model.device(serial: serial) else {
          throw DemoRigError.unknownUnit(serial)
        }
        try edit?(device.draft)
        root.window.show(.fan(fan), on: serial)
      })
  }

  /// The five controller values of Fan 1, each as an edit of its own field.
  @MainActor private static func setControllerValues(
    _ values: PIDSettings, in draft: Draft
  ) throws {
    try draft.set(.number(values.p), for: .fan(0, .p))
    try draft.set(.number(values.i), for: .fan(0, .i))
    try draft.set(.number(values.d), for: .fan(0, .d))
    try draft.set(.number(values.resetTime), for: .fan(0, .resetTime))
    try draft.set(.number(values.hysteresis), for: .fan(0, .hysteresis))
  }
}
