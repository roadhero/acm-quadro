import CoreGraphics
import QuadroAppCore
import QuadroKit

extension DemoScenario {
  /// Restoring a backup over the draft of the frames, asked as the Device
  /// page asks it, and the fan presets: the menu and its three sheets.
  static let restore: [DemoScenario] =
    restoreFrame("3ba", "Restore over a draft: the review of the backup", backup: 1)
    + restoreFrame("3bb", "Restore the backup of another unit: asked first", backup: 2)
    + [
      // An open menu cannot be photographed: staged up to the closed menu.
      presetFrame("3bj", "Presets menu", capture: .manual),
      presetFrame("3bk", "Rename a preset", sheet: .renamePreset) { root, _ in
        let actions = PresetActions(root: root)
        actions.askToRename()
        actions.pick(root.model.presets.presets.first { $0.name == "Balanced" }?.id)
      },
      presetFrame("3bn", "Save a fan as a preset", sheet: .savePreset(serial: unit.serial, fan: 0))
      {
        root, device in
        let actions = PresetActions(root: root)
        actions.askToSave(fan: 0, of: device)
        actions.type("Quiet night")
      },
      presetFrame("3bo", "Delete a preset · Dark", dark: true, sheet: .deletePreset) { root, _ in
        let actions = PresetActions(root: root)
        actions.askToDelete()
        actions.pick(root.model.presets.presets.first { $0.name == "Performance" }?.id)
      },
    ]

  private static let unit = DemoFixtures.workstation
  private static let size = CGSize(width: 1180, height: 780)

  /// The backups of the fixture, newest first. A fixture that cannot be
  /// built leaves the restore scenarios out; no scenario is staged without
  /// its backup.
  private static let storedBackups: [Backup] = (try? DemoFixtures.backups()) ?? []

  /// The Device page with the draft of the frames and the backup at
  /// `index` marked, and Restore… asked for it as the page asks.
  ///
  /// The frame expects the question the model then asks, over a draft
  /// that is discarded: for a backup of this unit in the review, and for
  /// another unit's in the alert that comes before it.
  private static func restoreFrame(
    _ id: String, _ caption: String, backup index: Int
  ) -> [DemoScenario] {
    guard storedBackups.indices.contains(index) else { return [] }
    let backup = storedBackups[index]
    let expected = Expected(
      state: .draftPending,
      restoring: Expected.Restore(
        backup: backup.id, isCrossUnit: backup.serial != unit.serial, discardsDraft: true))
    return [
      DemoScenario(
        id: id, caption: caption, size: size, units: [unit], expected: expected,
        arrange: { root, _ in
          guard let device = root.model.device(serial: unit.serial),
            let marked = root.model.backups.backups.first(where: { $0.id == backup.id })
          else { throw DemoRigError.expectedNotReached(scenario: id) }
          try DemoFixtures.applyFrameEdits(to: device.draft)
          root.window.show(.device, on: unit.serial)
          root.window.selectedBackup = marked.id
          // The table has the keyboard, as after a click on the row.
          root.window.pendingFocus = .backups
          root.flows.requestRestore(marked, onto: device)
        })
    ]
  }

  /// Fan 1's page of a device in sync, with the three presets of the
  /// fixture stored, and `arrange` applied.
  private static func presetFrame(
    _ id: String, _ caption: String, dark: Bool = false, capture: Capture = .snapshot,
    sheet: SheetRoute? = nil,
    arrange: (@MainActor @Sendable (AppRoot, DeviceModel) throws -> Void)? = nil
  ) -> DemoScenario {
    DemoScenario(
      id: id, caption: caption, size: size, dark: dark, units: [unit], capture: capture,
      expected: Expected(state: .inSync, sheet: sheet),
      arrange: { root, _ in
        guard let device = root.model.device(serial: unit.serial) else {
          throw DemoRigError.unknownUnit(unit.serial)
        }
        root.window.show(.fan(0), on: unit.serial)
        try arrange?(root, device)
      })
  }
}
