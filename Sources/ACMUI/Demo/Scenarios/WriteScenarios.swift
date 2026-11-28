import CoreGraphics
import Foundation
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// The write of the frames' draft and every way it ends: running, written
  /// and verified, and each failure with its alert. Every one is the app's
  /// own write, asked for and confirmed as the person does, on a unit with
  /// a fault armed; nothing sets a sheet, an alert or a state directly.
  static let write: [DemoScenario] = [
    writeFrame(
      "3ap", "Writing: waiting before saving, pass 1 · Dark", dark: true,
      state: .writing(WriteProgress(report: .config, step: .waiting)), showsSheet: true,
      waitsForOutcome: false,
      prepare: { rig, _ in rig.parkSaveDelay(atPass: 1) }),
    // The frame draws pass 2 at "Writing", a step no write stays at: this
    // is pass 2 at the pause it does stay at.
    writeFrame(
      "3aq", "Writing: waiting before saving, pass 2 · Dark", dark: true,
      state: .writing(WriteProgress(report: .names, step: .waiting)), showsSheet: true,
      waitsForOutcome: false,
      prepare: { rig, _ in rig.parkSaveDelay(atPass: 2) }),
    writeFrame("3ar", "Written and verified", state: .inSync, showsSheet: true),
    writeFrame(
      "3as", "Verification failed: names", state: .verifyFailed,
      alert: .verifyFailed(serial: serial),
      prepare: { rig, serial in try await rig.arm(.namesPassFailed, on: serial) }),
    writeFrame(
      "3at", "Verification failed: settings not accepted · Dark", dark: true,
      state: .verifyFailed, alert: .verifyFailed(serial: serial),
      prepare: { rig, serial in try await rig.arm(.verifyFailedBeforeSave, on: serial) }),
    writeFrame(
      "3au", "Disconnected during the write · Dark", dark: true, state: .offline,
      alert: .disconnected(serial: serial),
      prepare: { rig, serial in try await rig.arm(.disconnectedMidWrite, on: serial) },
      then: { _, rig, device in try await rig.detach(device.id) }),
    writeFrame(
      "3av", "Reconnected: the device lost the new settings", state: .writeIncomplete,
      alert: .reconnected(serial: serial, holdsNewSettings: false),
      prepare: { rig, serial in try await rig.arm(.disconnectedMidWrite, on: serial) },
      then: { root, rig, device in
        try await reconnect(device, afterPowerLoss: true, root: root, rig: rig)
      }),
    writeFrame(
      "3aw", "The backup could not be saved", state: .draftPending,
      alert: .backupFailed(backupFailureReason),
      prepare: { rig, serial in try await rig.arm(.backupFailed, on: serial) }),
    writeFrame(
      "3bl", "Verification failed: settings read back differently", state: .verifyFailed,
      alert: .verifyFailed(serial: serial),
      prepare: { rig, serial in try await rig.arm(.verifyFailedAfterSave, on: serial) }),
    writeFrame(
      "3bm", "Reconnected: new settings, save not confirmed · Dark", dark: true,
      state: .writeIncomplete, alert: .reconnected(serial: serial, holdsNewSettings: true),
      prepare: { rig, serial in try await rig.arm(.disconnectedMidWrite, on: serial) },
      then: { root, rig, device in
        try await reconnect(device, afterPowerLoss: false, root: root, rig: rig)
      }),
  ]

  /// What the frames' draft sends: a settings pass and a names pass.
  static let writePlan = WritePlan(passes: [.config, .names], isRestore: false)

  /// Why the rig's store takes no backup once it is told to fail: the
  /// system's own sentence for a full disk, in the system's language.
  static let backupFailureReason = (CocoaError(.fileWriteOutOfSpace) as NSError)
    .localizedDescription

  private static let serial = DemoFixtures.workstation.serial

  /// Fan 1's page of the workstation with the frames' draft, its write
  /// asked for and confirmed after `prepare`, and `then` once the write
  /// has ended. With `waitsForOutcome` off the write is left running: it
  /// stays where `prepare` parked it.
  private static func writeFrame(
    _ id: String, _ caption: String, dark: Bool = false, state: DeviceState,
    showsSheet: Bool = false, alert: AlertRoute? = nil, waitsForOutcome: Bool = true,
    prepare: @escaping @MainActor @Sendable (DemoRig, String) async throws -> Void = { _, _ in },
    then: @escaping @MainActor @Sendable (AppRoot, DemoRig, DeviceModel) async throws -> Void = {
      _, _, _ in
    }
  ) -> DemoScenario {
    DemoScenario(
      id: id, caption: caption, size: CGSize(width: 1180, height: 780), dark: dark,
      units: [DemoFixtures.workstation],
      expected: Expected(
        state: state, sheet: showsSheet ? .writing(serial: serial, writePlan) : nil,
        alert: alert),
      arrange: { root, rig in
        guard let device = root.model.device(serial: serial) else {
          throw DemoRigError.unknownUnit(serial)
        }
        try DemoFixtures.applyFrameEdits(to: device.draft)
        root.window.show(.fan(0), on: serial)
        try await prepare(rig, serial)
        root.flows.requestWrite(on: device)
        if waitsForOutcome {
          await root.flows.confirm(.draft, on: device)
          try await then(root, rig, device)
        } else {
          Task { await root.flows.confirm(.draft, on: device) }
        }
      })
  }

  /// After a write that the device left: OK on the alert about it, the
  /// device off the list, and then back on it, with or without what it was
  /// sent and had not saved. The flows are told of each change of state,
  /// as the view that follows a device tells them.
  @MainActor private static func reconnect(
    _ device: DeviceModel, afterPowerLoss: Bool, root: AppRoot, rig: DemoRig
  ) async throws {
    let disconnected = AlertRoute.disconnected(serial: device.id)
    guard root.window.alert == disconnected else {
      throw DemoRigError.expectedNotReached(scenario: "disconnected during the write")
    }
    await root.flows.resolve(.dismiss, on: nil, alert: disconnected)
    root.window.dismissAlert()

    var before = device.state
    try await rig.detach(device.id)
    root.flows.deviceChanged(device, from: before, to: device.state)
    before = device.state
    try await rig.reconnect(device.id, afterPowerLoss: afterPowerLoss)
    root.flows.deviceChanged(device, from: before, to: .connecting)
    root.flows.deviceChanged(device, from: .connecting, to: device.state)
  }
}
