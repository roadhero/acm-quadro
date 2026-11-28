import CoreGraphics
import Foundation
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// The Sensors page of the workstation: in sync, with a draft, on a
  /// firmware the protocol facts were not confirmed on, and with a
  /// character that a name does not take.
  static let sensors: [DemoScenario] = [
    sensorsPage("3ax", "Sensors, in sync"),
    sensorsPage(
      "3j", "Two offsets and a name changed; one offset outside the usual range",
      state: .draftPending
    ) { root, device in
      try device.draft.set(.number(20), for: .sensorOffset(0))
      try device.draft.set(.number(250), for: .sensorOffset(1))
      try device.draft.set(.text("Room"), for: .sensorName(2))
    },
    // The banner is the window's; the page under it is that of the scenario `3ax`.
    sensorsPage(
      "3bh", "Sensors on unverified firmware · Dark", unit: DemoFixtures.unverifiedFirmware,
      dark: true),
    // What was typed stays in the field and is not the draft's, so the
    // field shows the device's name here, not the frame's "Au".
    sensorsPage("3bq", "A character a name does not take", popover: refusedCharacter) {
      root, _ in
      root.window.pendingFocus = .field(.sensorName(2))
      root.window.popover = refusedCharacter
    },
  ]

  /// "ß" typed after "Au" into the name of Sensor 3.
  static let refusedCharacter = PopoverRoute.nameError(
    .sensorName(2), NameInput.filter(old: "Au", new: "Auß").refusal ?? "")

  /// The Sensors page of `unit`, with `arrange` applied once the page shows.
  private static func sensorsPage(
    _ id: String, _ caption: String, unit: DemoUnit = DemoFixtures.workstation,
    dark: Bool = false, state: DeviceState = .inSync, popover: PopoverRoute? = nil,
    arrange: (@MainActor @Sendable (AppRoot, DeviceModel) throws -> Void)? = nil
  ) -> DemoScenario {
    DemoScenario(
      id: id, caption: caption, size: CGSize(width: 1180, height: 780), dark: dark,
      units: [unit], expected: Expected(state: state, popover: popover),
      arrange: { root, rig in
        guard let device = root.model.device(serial: unit.serial) else {
          throw DemoRigError.unknownUnit(unit.serial)
        }
        root.window.show(.sensors, on: unit.serial)
        // The frames draw a history for every connected sensor. It is made
        // from the readings on show, so those have to be there first.
        try await rig.wait { device.live != nil }
        stageHistory(of: device, in: root)
        try arrange?(root, device)
      })
  }

  // MARK: - History

  /// Fills the history of `device` with what the frames draw: for every
  /// connected sensor a gentle wave that ends at the reading on show. The
  /// app itself has a history only of what a device reported while it ran,
  /// one report a second; a staged frame cannot wait two minutes for one.
  @MainActor static func stageHistory(of device: DeviceModel, in root: AppRoot) {
    guard let live = device.live else { return }
    for sample in 0..<SensorHistory.capacity {
      let temperatures = historyTemperatures(now: live.temperatures, sample: sample)
      guard let report = statusReport(live, temperatures: temperatures) else { continue }
      root.history.append(report, serial: device.id)
    }
  }

  /// The temperatures of sample `sample` of a staged history, 0 being the
  /// oldest and the last being `now` itself: a sine of 0.3 °C from its
  /// lowest to its highest that ends at the reading, each sensor at its own
  /// phase, two and a half waves across the history. A sensor that is not connected stays so.
  static func historyTemperatures(now: [Int?], sample: Int) -> [Int?] {
    let last = SensorHistory.capacity - 1
    let turn = 2 * Double.pi * 2.5 / Double(last)
    return now.enumerated().map { sensor, reading in
      guard let reading else { return nil }
      let phase = Double(sensor) * 1.3
      let wave = sin(Double(sample - last) * turn + phase) - sin(phase)
      return reading + Int((wave * 15).rounded())
    }
  }

  /// `report` with other temperatures, ×0.01 °C; `nil` when it cannot be
  /// made. The four inputs are signed 16-bit values, high byte first, from
  /// byte 0x34 of a status report, and 0x7FFF stands for an input with
  /// nothing connected.
  static func statusReport(_ report: StatusReport, temperatures: [Int?]) -> StatusReport? {
    var bytes = report.bytes
    for (sensor, temperature) in temperatures.enumerated() {
      let offset = 0x34 + 2 * sensor
      guard bytes.indices.contains(offset + 1) else { return nil }
      let raw = temperature.map { Int16(clamping: $0) } ?? 0x7FFF
      bytes[offset] = UInt8(truncatingIfNeeded: raw >> 8)
      bytes[offset + 1] = UInt8(truncatingIfNeeded: raw)
    }
    return try? StatusReport(validating: bytes)
  }
}
