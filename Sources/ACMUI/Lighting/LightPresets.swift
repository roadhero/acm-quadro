import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

/// The words of the lighting presets' menu and sheets. What they share
/// with the fan presets' is `PresetCopy`'s.
enum LightPresetCopy {
  static let menuHelp =
    "Apply a saved lighting preset to this QUADRO, or save its lighting as one"
  static let applyHeading = "Apply to this QUADRO’s lighting"
  static let saveCommand = "Save Lighting as Preset…"
  static let factoryHelp = "The lighting a QUADRO is delivered with."

  static let saveTitle = "Save the lighting as a preset"
  static let saveText =
    "Saves the strip’s settings and all eight zones with their names, as shown here,"
    + " unwritten changes included. Presets are kept by this app and can be applied to any"
    + " QUADRO."
  static let deleteText =
    "The preset is removed from this app. A QUADRO it was applied to keeps its lighting."

  /// Why a preset is not applied: it brings a value no field accepts,
  /// which the device does not hold itself.
  static func bringsAValueOutsideItsRange(
    preset: String, zone: Int, setting: String, value: Int, range: ClosedRange<Int>
  ) -> String {
    "Not applied: in “\(preset)”, \(LightingCopy.zone(zone + 1))’s \(setting) is \(value),"
      + " outside \(range.lowerBound)–\(range.upperBound)."
  }

  static func bringsAHueOutsideTheTurn(preset: String, zone: Int, colour: String, hue: Int)
    -> String
  {
    "Not applied: in “\(preset)”, \(LightingCopy.zone(zone + 1))’s \(colour) has hue \(hue),"
      + " outside 0–\(HSV.hueTurn - 1)."
  }

  /// Why a preset is not applied: a zone of it would block the write.
  /// `block` is the sentence of that block, which names the zone.
  static func cannotBeWritten(preset: String, block: String) -> String {
    "Not applied: “\(preset)” cannot be written as it is. \(block)"
  }

  /// Why the lighting is not saved as a preset: the draft has a zone that
  /// blocks a write.
  static func notSaved(block: String) -> String { "The preset was not saved. \(block)" }

  static let notALighting = "Not applied: this app cannot read the preset’s lighting."

  /// Why the library did not do `action`, as the line under the field.
  static func refusal(_ error: StoreError, of action: PresetCopy.Action, among all: [LightPreset])
    -> String
  {
    let head =
      switch action {
      case .save: "The preset was not saved"
      case .rename: "The preset was not renamed"
      case .delete: "The preset was not deleted"
      }
    switch error {
    case .nameEmpty: return PresetCopy.nameEmpty
    case .nameTooLong: return PresetCopy.nameTooLong
    case .nameTaken(let name):
      let key = name.lowercased()
      return PresetCopy.nameTaken(all.first { $0.name.lowercased() == key }?.name ?? name)
    case .notFound: return PresetCopy.notStored
    case .io(let reason): return BackupActions.because(head, reason)
    case .malformed, .invalidSerial: return head + "."
    }
  }
}

/// The rule for a lighting preset's name, as `LightPresetLibrary` enforces
/// it: no preset has it already, a built-in one neither.
enum LightPresetNames {
  static func refusal(of name: String, for preset: LightPreset?, among all: [LightPreset])
    -> StoreError?
  {
    let trimmed = FanPresetLibrary.storedName(name)
    guard !trimmed.isEmpty else { return .nameEmpty }
    guard trimmed.count <= LightPresetLibrary.longestName else { return .nameTooLong }
    let key = trimmed.lowercased()
    let isTaken = all.contains { $0.id != preset?.id && $0.name.lowercased() == key }
    return isTaken ? .nameTaken(trimmed) : nil
  }
}

/// What a preset would bring that no field accepts.
enum LightPresetCheck {
  /// Why `preset` is not applied to a device that holds `device`; `nil`
  /// when it can be. A setting outside its range, or a hue outside the
  /// turn, is kept and said to be "kept as stored" where the device holds
  /// it; one that a preset would bring is not the device's, so the preset
  /// is refused, with the zone and the setting. A value the device holds
  /// in the same place itself is as stored, and passes.
  ///
  /// So is a preset with a zone that would block the write: LEDs past the
  /// last LED or none, an effect that needs a computer or that the app
  /// does not know, a source it does not know. The rules judge the preset
  /// against the device, so a zone the device has so itself passes.
  ///
  /// A value a QUADRO is delivered with passes too, wherever a preset of
  /// `delivered` has it in the same place of the same effect: a preset saved from a unit as
  /// it was delivered carries such a value, and stays the person's own to
  /// apply after the unit's value was changed.
  static func refusal(
    of preset: LightPreset, onto device: DraftContent, delivered: [LightPreset] = [],
    locale: Locale = Locale(identifier: "en")
  ) -> String? {
    guard let lighting = preset.lighting else { return LightPresetCopy.notALighting }
    var applied = device
    applied.config.lighting = lighting
    let asDelivered = delivered.compactMap(\.lighting).map { lighting -> DraftContent in
      var content = device
      content.config.lighting = lighting
      return content
    }
    if let block = lightingBlock(in: applied, device: device, locale: locale) {
      return LightPresetCopy.cannotBeWritten(preset: preset.name, block: block)
    }
    for (field, note) in LightNotes.notes(in: applied) {
      guard applied.value(of: field) != device.value(of: field),
        case .light(let zone, let lightField) = field,
        lighting.records.indices.contains(zone)
      else { continue }
      let kind = lighting.records[zone].kind
      // Delivered there: the same value in the same place of the same
      // effect. Another effect reads that place in its own way.
      let isDelivered = asDelivered.contains {
        let records = $0.config.lighting?.records ?? []
        return records.indices.contains(zone) && records[zone].kind == kind
          && $0.value(of: field) == applied.value(of: field)
      }
      if isDelivered { continue }
      let spec = EffectCatalogue.spec(kind)
      switch (note, lightField) {
      case (.outsideRange(let value, let range), .parameter(let slot)):
        let setting =
          spec?.parameters.first { $0.slot == slot }
          .flatMap { EffectLabels.label($0.parameter, of: kind) } ?? "setting \(slot + 1)"
        return LightPresetCopy.bringsAValueOutsideItsRange(
          preset: preset.name, zone: zone, setting: setting, value: value, range: range)
      case (.hueOutsideTurn(let hue), .hue(let slot)):
        let colour =
          spec.flatMap { $0.colours.indices.contains(slot) ? $0.colours[slot] : nil }
          .flatMap(EffectLabels.label) ?? "colour \(slot + 1)"
        return LightPresetCopy.bringsAHueOutsideTheTurn(
          preset: preset.name, zone: zone, colour: colour, hue: hue)
      default: continue
      }
    }
    return nil
  }
}

extension LightPresetCheck {
  /// The sentence of the first block the rules find in a zone of
  /// `content`, judged against what the device has; `nil` without one.
  static func lightingBlock(in content: DraftContent, device: DraftContent?, locale: Locale)
    -> String?
  {
    DraftIssues.check(content, status: nil, device: device)
      .first { $0.severity == .block && $0.zone != nil }
      .map { IssueCopy.head($0, in: content, locale: locale) }
  }
}

/// The lighting presets' menu as values: the presets to apply, "Factory
/// lighting" first, then the three commands.
struct LightPresetsMenuModel: Equatable {
  enum Action: Equatable {
    case apply(LightPreset)
    case save, rename, delete
  }

  struct Item: Equatable {
    var title: String
    var isEnabled: Bool
    var help = ""
    var action: Action
  }

  var heading: String
  var presets: [Item]
  var commands: [Item]

  /// `builtIn` are the presets the app brings, which are not renamed or
  /// deleted; `saved` the person's.
  static func make(builtIn: [LightPreset], saved: [LightPreset]) -> LightPresetsMenuModel {
    LightPresetsMenuModel(
      heading: LightPresetCopy.applyHeading,
      presets: builtIn.map {
        Item(
          title: $0.name, isEnabled: true, help: LightPresetCopy.factoryHelp, action: .apply($0))
      } + saved.map { Item(title: $0.name, isEnabled: true, action: .apply($0)) },
      commands: [
        Item(title: LightPresetCopy.saveCommand, isEnabled: true, action: .save),
        Item(title: PresetCopy.renameCommand, isEnabled: !saved.isEmpty, action: .rename),
        Item(title: PresetCopy.deleteCommand, isEnabled: !saved.isEmpty, action: .delete),
      ])
  }
}

/// One of the lighting presets' three sheets as values.
enum LightPresetSheet {
  /// `saved` are the presets Rename and Delete pick from; `all` those a
  /// name is held against, the built-in ones too.
  static func model(
    _ kind: PresetSheetModel.Kind, entry: PresetEntry, saved: [LightPreset], all: [LightPreset]
  ) -> PresetSheetModel {
    let choices = saved.map { PresetSheetModel.Choice(id: $0.id, name: $0.name) }
    let picked = saved.first { $0.id == entry.preset } ?? saved.first
    var model: PresetSheetModel
    switch kind {
    case .renameLighting:
      let name = entry.name ?? picked?.name ?? ""
      let refusal = picked.flatMap { LightPresetNames.refusal(of: name, for: $0, among: all) }
      var unusable: String?
      if let refusal, refusal != .nameEmpty {
        unusable = LightPresetCopy.refusal(refusal, of: .rename, among: all)
      }
      model = PresetSheetModel(
        kind: kind, title: PresetCopy.renameTitle, paragraph: PresetCopy.renameText,
        choices: choices, picked: nil, showsName: true, name: name,
        line: entry.refusal ?? unusable, confirmTitle: "Rename",
        canConfirm: picked.map {
          refusal == nil && FanPresetLibrary.storedName(name) != $0.name
        } ?? false,
        cancelIsDefault: false)
    case .deleteLighting:
      model = PresetSheetModel(
        kind: kind, title: PresetCopy.deleteTitle, paragraph: LightPresetCopy.deleteText,
        choices: choices, picked: nil, showsName: false, name: "", line: entry.refusal,
        confirmTitle: "Delete", canConfirm: picked != nil, cancelIsDefault: true)
    case .saveLighting, .save, .rename, .delete:
      model = PresetSheetModel(
        kind: .saveLighting, title: LightPresetCopy.saveTitle,
        paragraph: LightPresetCopy.saveText, choices: [], picked: nil, showsName: true,
        name: entry.name ?? "", line: entry.refusal, confirmTitle: "Save", canConfirm: true,
        cancelIsDefault: false)
    }
    model.symbol = Symbols.lighting
    return model
  }

  /// The preset Rename and Delete are about.
  static func picked(_ entry: PresetEntry, saved: [LightPreset]) -> LightPreset? {
    saved.first { $0.id == entry.preset } ?? saved.first
  }
}

/// Applying a lighting preset to a draft, and saving, renaming and
/// deleting presets. Nothing here reaches a device: applying changes the
/// draft alone, as one undo step; the others change the presets this app
/// keeps on disk.
@MainActor struct LightPresetActions {
  let root: AppRoot

  private var window: WindowState { root.window }
  private var library: LightPresetLibrary { root.model.lightPresets }

  /// Makes the lighting and the zone names of `device`'s draft those of
  /// `preset`. Text typed into a field is entered first. A draft that
  /// takes no edit now is left alone, and so is one the preset would give
  /// a value no field accepts; the page's row says why.
  func apply(_ preset: LightPreset, to device: DeviceModel) {
    guard window.sheet == nil, entersPendingEdit() else { return }
    guard device.isAttached else {
      window.notice = .refused(PresetCopy.notAppliedWhileDisconnected)
      return
    }
    // A preset the app brings holds what a QUADRO is delivered with, as
    // it is delivered.
    if !library.builtIn.contains(where: { $0.id == preset.id }),
      let held = device.draft.device,
      let refusal = LightPresetCheck.refusal(
        of: preset, onto: held, delivered: library.builtIn, locale: root.environment.locale)
    {
      window.notice = .refused(refusal)
      return
    }
    let before = device.draft.content
    do {
      try device.draft.applyLightPreset(preset)
      // Said once, and only of a preset that changed something.
      if device.draft.content != before {
        root.environment.announce(LightingCopy.presetAppliedSpoken(name: preset.name))
      }
    } catch {
      window.notice = .refused(PresetCopy.refusal(error))
    }
  }

  func askToSave(of device: DeviceModel) {
    open(.saveLightPreset(serial: device.id))
  }

  func askToRename() {
    guard !library.presets.isEmpty else { return }
    open(.renameLightPreset)
  }

  func askToDelete() {
    guard !library.presets.isEmpty else { return }
    open(.deleteLightPreset)
  }

  func perform(_ item: LightPresetsMenuModel.Item, of device: DeviceModel) {
    guard item.isEnabled else { return }
    switch item.action {
    case .apply(let preset): apply(preset, to: device)
    case .save: askToSave(of: device)
    case .rename: askToRename()
    case .delete: askToDelete()
    }
  }

  /// The confirming button of the open sheet.
  func confirm(on device: DeviceModel?) {
    guard let kind = window.sheet.flatMap(PresetSheetModel.Kind.init) else { return }
    let entry = window.presetEntry
    let model = LightPresetSheet.model(
      kind, entry: entry, saved: library.presets, all: library.all)
    guard model.canConfirm else { return }
    let picked = LightPresetSheet.picked(entry, saved: library.presets)
    do throws(StoreError) {
      let done: String
      switch kind {
      case .saveLighting:
        guard let device, let content = device.draft.content else { return }
        // A lighting that blocks a write is not saved to be applied
        // elsewhere: the block is said, and the sheet stays.
        if let block = LightPresetCheck.lightingBlock(
          in: content, device: device.draft.device, locale: root.environment.locale)
        {
          window.presetEntry.refusal = LightPresetCopy.notSaved(block: block)
          return
        }
        done = PresetCopy.saved(try library.save(name: model.name, from: content).name)
      case .renameLighting:
        guard let picked else { return }
        try library.rename(picked, to: model.name)
        done = PresetCopy.renamed(
          to: library.presets.first { $0.id == picked.id }?.name ?? model.name)
      case .deleteLighting:
        guard let picked else { return }
        try library.delete(picked)
        done = PresetCopy.deleted(picked.name)
      case .save, .rename, .delete:
        return
      }
      window.sheet = nil
      window.presetEntry = PresetEntry()
      window.notice = .info(done)
    } catch {
      window.presetEntry.refusal = LightPresetCopy.refusal(
        error, of: kind.action, among: library.all)
    }
  }

  private func open(_ route: SheetRoute) {
    guard window.sheet == nil, entersPendingEdit() else { return }
    window.presetEntry = PresetEntry()
    window.sheet = route
  }

  /// Enters the text a field holds. `false` when that was refused just
  /// now: what was asked for is called off, as a change of page is.
  private func entersPendingEdit() -> Bool {
    let noticeBefore = window.notice
    window.commitPendingEdit()
    if case .refused = window.notice, window.notice != noticeBefore { return false }
    return true
  }
}

/// The menu of lighting presets in the header of the Lighting page.
struct LightPresetsMenu: View {
  let device: DeviceModel
  @Environment(AppRoot.self) private var root

  var body: some View {
    let library = root.model.lightPresets
    let model = LightPresetsMenuModel.make(builtIn: library.builtIn, saved: library.presets)
    Menu(PresetCopy.menuTitle) {
      Section(model.heading) { items(model.presets) }
      Section { items(model.commands) }
    }
    .buttonSizing(.flexible)
    .frame(width: PresetsMenu.width)
    .help(LightPresetCopy.menuHelp)
  }

  private func items(_ items: [LightPresetsMenuModel.Item]) -> some View {
    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
      Button(item.title) {
        LightPresetActions(root: root).perform(item, of: device)
      }
      .disabled(!item.isEnabled)
      .help(item.help)
    }
  }
}

/// Saving, renaming and deleting a lighting preset: the fan presets'
/// sheet, with the lighting presets' words and library.
struct LightPresetSheets: View {
  let route: SheetRoute
  @Environment(AppRoot.self) private var root

  var body: some View {
    if let kind = PresetSheetModel.Kind(route) {
      var device: DeviceModel? {
        if case .saveLightPreset(let serial) = route { root.model.device(serial: serial) } else {
          nil
        }
      }
      let library = root.model.lightPresets
      let model = LightPresetSheet.model(
        kind, entry: root.window.presetEntry, saved: library.presets, all: library.all)
      let fan = PresetActions(root: root)
      PresetSheetBody(
        model: model,
        name: Binding(get: { model.name }, set: { fan.type($0) }),
        picked: Binding(
          get: { LightPresetSheet.picked(root.window.presetEntry, saved: library.presets)?.id },
          set: { fan.pick($0) }),
        confirm: { LightPresetActions(root: root).confirm(on: device) },
        cancel: { fan.cancel() })
    }
  }
}
