import CoreGraphics
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// The Device page of the workstation with the four backups of the
  /// fixture: as it opens, with the menu of a backup's row, and asked
  /// whether to delete that backup.
  static let device: [DemoScenario] =
    [
      devicePage("3ay", "Device and backups · Dark", dark: true, selecting: 0),
      // An open menu cannot be photographed: staged up to the marked row.
      devicePage("3az", "Menu of a backup", capture: .manual, selecting: 1),
    ]
    + deletedBackup.map { backup in
      devicePage(
        "3bp", "Delete a backup?", selecting: 1,
        alert: .deleteBackup(backup, permanently: false)
      ) { root, _, marked in
        BackupActions(root: root).delete(marked)
      }
    }
    + [
      // Not a frame of the design: the device is disconnected, and the
      // label and the stored backups are still there to work with.
      devicePage("device-offline", "Device page, offline", selecting: 1, state: .offline) {
        _, rig, _ in
        try await rig.detach(DemoFixtures.workstation.serial)
      }
    ]

  /// The second backup of the fixture, of 21 Nov 2026, 09:41:55. A fixture
  /// that cannot be built leaves the scenario out; no scenario is staged
  /// without it.
  private static let deletedBackup: [Backup] =
    Array(((try? DemoFixtures.backups()) ?? []).dropFirst().prefix(1))

  /// The Device page of the workstation with the backup at `index` of the
  /// list, newest first, marked, and `arrange` applied to that backup.
  private static func devicePage(
    _ id: String, _ caption: String, dark: Bool = false, capture: Capture = .snapshot,
    selecting index: Int, alert: AlertRoute? = nil, state: DeviceState = .inSync,
    arrange: (@MainActor @Sendable (AppRoot, DemoRig, Backup) async throws -> Void)? = nil
  ) -> DemoScenario {
    let unit = DemoFixtures.workstation
    return DemoScenario(
      id: id, caption: caption, size: CGSize(width: 1180, height: 780), dark: dark,
      units: [unit], capture: capture, expected: Expected(state: state, alert: alert),
      arrange: { root, rig in
        let stored = root.model.backups.backups
        guard stored.indices.contains(index) else {
          throw DemoRigError.expectedNotReached(scenario: id)
        }
        root.window.show(.device, on: unit.serial)
        root.window.selectedBackup = stored[index].id
        // The table has the keyboard, as after a click on the row.
        root.window.pendingFocus = .backups
        try await arrange?(root, rig, stored[index])
      })
  }
}
