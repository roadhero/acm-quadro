import QuadroAppCore
import SwiftUI

/// The Presets menu as values: the presets to apply, then the three
/// commands.
struct PresetsMenuModel: Equatable {
  enum Action: Equatable {
    case apply(FanPreset)
    case save, rename, delete
  }

  /// One entry. `action` is `nil` for the entry that only says there are
  /// no presets.
  struct Item: Equatable {
    var title: String
    var isEnabled: Bool
    var action: Action?
  }

  /// The title over the presets.
  var heading: String
  /// The stored presets by name, as the library lists them; with none, one
  /// entry that says so and cannot be chosen.
  var presets: [Item]
  /// Save, Rename and Delete. With no preset there is none to rename or
  /// delete.
  var commands: [Item]

  static func make(presets: [FanPreset]) -> PresetsMenuModel {
    let hasPresets = !presets.isEmpty
    return PresetsMenuModel(
      heading: PresetCopy.applyHeading,
      presets: hasPresets
        ? presets.map { Item(title: $0.name, isEnabled: true, action: .apply($0)) }
        : [Item(title: PresetCopy.noPresets, isEnabled: false, action: nil)],
      commands: [
        Item(title: PresetCopy.saveCommand, isEnabled: true, action: .save),
        Item(title: PresetCopy.renameCommand, isEnabled: hasPresets, action: .rename),
        Item(title: PresetCopy.deleteCommand, isEnabled: hasPresets, action: .delete),
      ])
  }
}

/// The menu of fan presets in the header: apply one to this fan's draft,
/// save this fan as one, rename or delete one.
struct PresetsMenu: View {
  /// The button's width. The system would make it as wide as its title,
  /// which is no whole number of points, and the header's other controls
  /// would then stand between pixels.
  nonisolated static let width: CGFloat = 92

  private let fan: Int
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root

  init(fan: Int, device: DeviceModel) {
    self.fan = fan
    self.device = device
  }

  var body: some View {
    let model = PresetsMenuModel.make(presets: root.model.presets.presets)
    Menu(PresetCopy.menuTitle) {
      Section(model.heading) {
        items(model.presets)
      }
      Section {
        items(model.commands)
      }
    }
    .buttonSizing(.flexible)
    .frame(width: Self.width)
    .help(PresetCopy.menuHelp)
  }

  private func items(_ items: [PresetsMenuModel.Item]) -> some View {
    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
      Button(item.title) {
        PresetActions(root: root).perform(item, fan: fan, of: device)
      }
      .disabled(!item.isEnabled)
    }
  }
}
