import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

// MARK: - What a sheet holds

/// What the open preset sheet holds of the person's: the name as typed and
/// the preset picked. The window keeps it (`WindowState.presetEntry`).
public struct PresetEntry: Equatable, Sendable {
  /// The name as typed. `nil` until the field is typed in: Rename then
  /// shows the picked preset's name, and Save an empty field.
  public var name: String?
  /// The preset picked in Rename and Delete. `nil`, and one that is no
  /// longer stored, stand for the first of the list.
  public var preset: FanPreset.ID?
  /// Why the last press stored nothing, as a sentence.
  public var refusal: String?

  public init(name: String? = nil, preset: FanPreset.ID? = nil, refusal: String? = nil) {
    self.name = name
    self.preset = preset
    self.refusal = refusal
  }
}

/// The rule for a preset's name, as `FanPresetLibrary` enforces it: said
/// here so that a button can be disabled before it is pressed.
public enum PresetNames {
  /// What the library refuses `name` for, as the new name of `preset` or,
  /// with none, as the name of a new preset; `nil` for a name it takes.
  /// A name is judged as it is stored (`FanPresetLibrary.storedName`): on
  /// one line and trimmed. It holds at most `longestName` characters, is
  /// compared without regard to case, and a preset does not stand in the
  /// way of its own name.
  public static func refusal(
    of name: String, for preset: FanPreset?, among presets: [FanPreset]
  ) -> StoreError? {
    let trimmed = FanPresetLibrary.storedName(name)
    guard !trimmed.isEmpty else { return .nameEmpty }
    guard trimmed.count <= FanPresetLibrary.longestName else { return .nameTooLong }
    let key = trimmed.lowercased()
    let isTaken = presets.contains { $0.id != preset?.id && $0.name.lowercased() == key }
    return isTaken ? .nameTaken(trimmed) : nil
  }

  /// Whether `preset` can be renamed to `name`: a name the library takes
  /// that is not, as it is stored, the one the preset has.
  public static func canRename(
    _ preset: FanPreset, to name: String, among presets: [FanPreset]
  ) -> Bool {
    FanPresetLibrary.storedName(name) != preset.name
      && refusal(of: name, for: preset, among: presets) == nil
  }
}

/// The words of the Presets menu and its three sheets.
public enum PresetCopy {
  public enum Action: Equatable, Sendable { case save, rename, delete }

  public static let menuTitle = "Presets"
  public static let menuHelp =
    "Apply a saved fan preset to this fan, or save this fan as one"
  public static let applyHeading = "Apply to this fan"
  public static let noPresets = "No Presets"
  public static let saveCommand = "Save This Fan as Preset…"
  public static let renameCommand = "Rename Preset…"
  public static let deleteCommand = "Delete Preset…"

  static let presetLabel = "Preset"
  static let nameLabel = "Name"
  static let cancel = "Cancel"

  static func saveTitle(fan: Int) -> String {
    "Save \(FieldLabels.page(.fan(fan)))’s setup as a preset"
  }
  static let saveText =
    "Saves the mode, curve, controller values and fan setup, not the name."
    + " Presets are kept by this app and can be applied to any fan."
  static let renameTitle = "Rename a preset"
  static let renameText = "Presets are kept by this app. Renaming one does not change any device."
  static let deleteTitle = "Delete a preset"
  static let deleteText =
    "The preset is removed from this app. Fans it was applied to keep their settings."

  static func saved(_ name: String) -> String { "Preset “\(name)” saved." }
  static func renamed(to name: String) -> String { "Preset renamed to “\(name)”." }
  static func deleted(_ name: String) -> String { "Preset “\(name)” deleted." }

  static let nameEmpty = "Enter a name for the preset."
  static let nameTooLong =
    "A preset name can have at most \(FanPresetLibrary.longestName) characters."
  /// What the store calls a value that does not fit its file is its own
  /// business: the person is told in plain words.
  static let doesNotFit = "one of the fan’s settings has a value a preset cannot save"
  static let notStored = "This preset no longer exists."
  static let notApplied = "Not applied"

  /// "A preset named “Silent” already exists. Choose another name."
  static func nameTaken(_ name: String) -> String {
    "A preset named “\(name)” already exists. Choose another name."
  }

  /// Why the library did not do `action`, as the line under the field. A
  /// name that is taken is said as the preset that has it is stored.
  static func refusal(
    _ error: StoreError, of action: Action, among presets: [FanPreset]
  ) -> String {
    let head =
      switch action {
      case .save: "The preset was not saved"
      case .rename: "The preset was not renamed"
      case .delete: "The preset was not deleted"
      }
    switch error {
    case .nameEmpty: return nameEmpty
    case .nameTooLong: return nameTooLong
    case .nameTaken(let name):
      let key = name.lowercased()
      return nameTaken(presets.first { $0.name.lowercased() == key }?.name ?? name)
    case .notFound: return notStored
    case .io(let reason): return BackupActions.because(head, reason)
    case .malformed: return BackupActions.because(head, doesNotFit)
    // Not raised by the preset library.
    case .invalidSerial: return head + "."
    }
  }

  /// Why a preset was not applied to the draft.
  static func refusal(_ rejection: EditRejection) -> String {
    switch rejection {
    case .locked: BackupActions.because(notApplied, "the device is being written")
    case .noDevice: BackupActions.because(notApplied, "the device’s settings were not read")
    // A stored preset has a device's sixteen points, and none of the
    // others is raised by an edit of the whole config.
    case .wrongShape, .wrongKind, .followsLeader, .name, .parse, .notEditable, .carriedWhole:
      notApplied + "."
    }
  }

  static let notAppliedWhileDisconnected =
    BackupActions.because(notApplied, "the device is not connected")
}

/// One of the three sheets as values: what it says, what its controls
/// hold, and whether its confirming button can be pressed.
struct PresetSheetModel: Equatable {
  enum Kind: Equatable {
    /// The fan whose draft values are saved, 0-based.
    case save(fan: Int)
    case rename, delete
    /// The same three for the lighting presets (`LightPresetActions`).
    case saveLighting, renameLighting, deleteLighting

    /// The sheet of `route`; `nil` for a route that is no preset sheet.
    init?(_ route: SheetRoute) {
      switch route {
      case .savePreset(_, let fan): self = .save(fan: fan)
      case .renamePreset: self = .rename
      case .deletePreset: self = .delete
      case .saveLightPreset: self = .saveLighting
      case .renameLightPreset: self = .renameLighting
      case .deleteLightPreset: self = .deleteLighting
      case .review, .writing, .firstWriteNotice: return nil
      }
    }

    var action: PresetCopy.Action {
      switch self {
      case .save, .saveLighting: .save
      case .rename, .renameLighting: .rename
      case .delete, .deleteLighting: .delete
      }
    }
  }

  /// One entry of the preset picker.
  struct Choice: Equatable, Identifiable {
    var id: FanPreset.ID
    var name: String
  }

  var kind: Kind
  var title: String
  var paragraph: String
  /// The presets to pick from; empty in Save, which has no picker.
  var choices: [Choice]
  /// The preset Rename and Delete are about; `nil` in Save, and with none stored.
  var picked: FanPreset?
  var showsName: Bool
  /// What the name field holds.
  var name: String
  /// The sentence under the controls: why the last press stored nothing,
  /// or why Rename cannot be pressed: another preset has the name, or it
  /// is too long.
  var line: String?
  var confirmTitle: String
  var canConfirm: Bool
  /// Return presses Cancel: only where confirming removes something.
  var cancelIsDefault: Bool
  /// The symbol beside the title.
  var symbol = Symbols.fan

  /// Rename and Delete pick a preset; Save makes one.
  var showsPicker: Bool {
    switch kind {
    case .save, .saveLighting: false
    case .rename, .delete, .renameLighting, .deleteLighting: true
    }
  }

  static func make(_ kind: Kind, entry: PresetEntry, presets: [FanPreset]) -> PresetSheetModel {
    let choices = presets.map { Choice(id: $0.id, name: $0.name) }
    let picked = presets.first { $0.id == entry.preset } ?? presets.first
    switch kind {
    case .save(let fan):
      // Save can always be pressed: the library's refusal of an empty or
      // a taken name is said under the field, and the sheet stays.
      return PresetSheetModel(
        kind: kind, title: PresetCopy.saveTitle(fan: fan), paragraph: PresetCopy.saveText,
        choices: [], picked: nil, showsName: true, name: entry.name ?? "", line: entry.refusal,
        confirmTitle: "Save", canConfirm: true, cancelIsDefault: false)
    case .rename:
      let name = entry.name ?? picked?.name ?? ""
      // Why Rename cannot be pressed, where the name itself does not show it.
      var unusable: String?
      if let picked, let refusal = PresetNames.refusal(of: name, for: picked, among: presets),
        refusal != .nameEmpty
      {
        unusable = PresetCopy.refusal(refusal, of: .rename, among: presets)
      }
      return PresetSheetModel(
        kind: kind, title: PresetCopy.renameTitle, paragraph: PresetCopy.renameText,
        choices: choices, picked: picked, showsName: true, name: name,
        line: entry.refusal ?? unusable, confirmTitle: "Rename",
        canConfirm: picked.map { PresetNames.canRename($0, to: name, among: presets) } ?? false,
        cancelIsDefault: false)
    case .delete:
      return PresetSheetModel(
        kind: kind, title: PresetCopy.deleteTitle, paragraph: PresetCopy.deleteText,
        choices: choices, picked: picked, showsName: false, name: "", line: entry.refusal,
        confirmTitle: "Delete", canConfirm: picked != nil, cancelIsDefault: true)
    case .saveLighting, .renameLighting, .deleteLighting:
      // Made from the lighting presets, by `LightPresetSheet.model`.
      return LightPresetSheet.model(kind, entry: entry, saved: [], all: [])
    }
  }
}

// MARK: - What the menu and the sheets do

/// Applying a fan preset to a draft, and saving, renaming and deleting
/// presets. The Presets menu, the three sheets and the Curve menu's
/// commands all go through here.
///
/// Nothing here reaches a device. Applying changes the draft alone, as one
/// undo step; the other three change the presets this app keeps on disk.
@MainActor public struct PresetActions {
  private let root: AppRoot

  public init(root: AppRoot) {
    self.root = root
  }

  private var window: WindowState { root.window }
  private var library: FanPresetLibrary { root.model.presets }

  // MARK: Applying

  /// Makes the settings of fan `fan` (0-based) in `device`'s draft those
  /// of `preset`: setup and controller whole, as one undo step named after
  /// the preset. The fan's name is no part of a preset and stays. Text
  /// typed into a field is entered first, as a step of its own. A draft
  /// that takes no edit now is left alone, and the status row says why:
  /// first that the device could not be read, when it could not. Under a
  /// sheet nothing is applied.
  public func apply(_ preset: FanPreset, toFan fan: Int, of device: DeviceModel) {
    guard window.sheet == nil, !saysUnreadable(device), entersPendingEdit() else { return }
    // Offline the draft is kept and editing is paused.
    guard device.isAttached else {
      window.notice = .refused(PresetCopy.notAppliedWhileDisconnected)
      return
    }
    do {
      try device.draft.edit(.applyPreset(fan: fan, name: preset.name)) { config in
        guard config.fans.indices.contains(fan) else { return }
        config.fans[fan] = preset.channel
      }
    } catch {
      window.notice = .refused(PresetCopy.refusal(error))
    }
  }

  // MARK: Asking

  /// Opens "Save Fan N’s setup as a preset" for fan `fan` (0-based) of
  /// `device`. Text typed into a field is entered first: a preset saves
  /// the draft's values. For a device that could not be read nothing
  /// opens, and the status row says so.
  public func askToSave(fan: Int, of device: DeviceModel) {
    open(.savePreset(serial: device.id, fan: fan), on: device)
  }

  /// Opens "Rename a preset"; with no preset stored there is none to
  /// rename. On the page of a device that could not be read nothing
  /// opens, and the status row says so.
  public func askToRename() {
    guard !library.presets.isEmpty else { return }
    open(.renamePreset, on: shownDevice)
  }

  /// Opens "Delete a preset"; with no preset stored there is none to
  /// delete. On the page of a device that could not be read nothing
  /// opens, and the status row says so.
  public func askToDelete() {
    guard !library.presets.isEmpty else { return }
    open(.deletePreset, on: shownDevice)
  }

  /// What an entry of the Presets menu does for fan `fan` of `device`.
  func perform(_ item: PresetsMenuModel.Item, fan: Int, of device: DeviceModel) {
    guard item.isEnabled else { return }
    switch item.action {
    case .apply(let preset): apply(preset, toFan: fan, of: device)
    case .save: askToSave(fan: fan, of: device)
    case .rename: askToRename()
    case .delete: askToDelete()
    case nil: break
    }
  }

  // MARK: In a sheet

  /// The name field's text changed. A name is one line: a line break
  /// that was pasted is a space. What the last press was refused for is
  /// no longer said of it.
  func type(_ name: String) {
    window.presetEntry.name = String(name.map { $0.isNewline ? " " : $0 })
    window.presetEntry.refusal = nil
  }

  /// Another preset was picked: the name field shows that preset's name.
  func pick(_ preset: FanPreset.ID?) {
    window.presetEntry = PresetEntry(preset: preset)
  }

  /// Cancel, and the sheet's own dismissal by Escape: the sheet goes,
  /// nothing is stored, and what was entered is forgotten.
  func cancel() {
    guard isShowingPresetSheet else { return }
    window.sheet = nil
    forgetEntry()
  }

  /// The confirming button of the open sheet: saves the draft's values of
  /// the sheet's fan of `device`, renames the picked preset, or deletes
  /// it. Done, the sheet goes and the status row says what was done. What
  /// the library refuses is said under the field, and the sheet stays.
  func confirm(on device: DeviceModel?) {
    guard let kind = window.sheet.flatMap(PresetSheetModel.Kind.init) else { return }
    let entry = window.presetEntry
    let model = PresetSheetModel.make(kind, entry: entry, presets: library.presets)
    guard model.canConfirm else { return }
    do throws(StoreError) {
      let done: String
      switch kind {
      case .save(let fan):
        guard let fans = device?.draft.content?.config.fans, fans.indices.contains(fan) else {
          return
        }
        done = PresetCopy.saved(try library.save(name: model.name, channel: fans[fan]).name)
      case .rename:
        guard let preset = model.picked else { return }
        try library.rename(preset, to: model.name)
        done = PresetCopy.renamed(
          to: library.presets.first { $0.id == preset.id }?.name ?? model.name)
      case .delete:
        guard let preset = model.picked else { return }
        try library.delete(preset)
        done = PresetCopy.deleted(preset.name)
      case .saveLighting, .renameLighting, .deleteLighting:
        // The lighting presets' sheets confirm through `LightPresetActions`.
        return
      }
      window.sheet = nil
      forgetEntry()
      window.notice = .info(done)
    } catch {
      window.presetEntry.refusal = PresetCopy.refusal(
        error, of: kind.action, among: library.presets)
    }
  }

  // MARK: Private

  private var isShowingPresetSheet: Bool {
    window.sheet.flatMap(PresetSheetModel.Kind.init) != nil
  }

  private func forgetEntry() {
    window.presetEntry = PresetEntry()
  }

  /// The device whose page the window shows, if the app lists it.
  private var shownDevice: DeviceModel? {
    window.route.flatMap { root.model.device(serial: $0.serial) }
  }

  /// Whether `device` could not be read, which the status row then says.
  /// Its draft takes no edit either, as during a write: this is asked
  /// first, so that what is said is what is the matter.
  private func saysUnreadable(_ device: DeviceModel?) -> Bool {
    guard let device, case .unreadable = device.state else { return false }
    window.notice = .refused(BackupAvailability.unreadable)
    return true
  }

  /// One sheet at a time, over a draft that holds what was typed, and
  /// none on the page of a device that could not be read.
  private func open(_ route: SheetRoute, on device: DeviceModel?) {
    guard window.sheet == nil, !saysUnreadable(device), entersPendingEdit() else { return }
    forgetEntry()
    window.sheet = route
  }

  /// Enters the text a field holds. `false` when that was refused just
  /// now: the person then reads the refusal, and what was asked for is
  /// called off, as a change of page is.
  private func entersPendingEdit() -> Bool {
    let noticeBefore = window.notice
    window.commitPendingEdit()
    if case .refused = window.notice, window.notice != noticeBefore { return false }
    return true
  }
}

// MARK: - Views

/// Saving, renaming and deleting a fan preset.
struct PresetSheets: View {
  private let route: SheetRoute
  @Environment(AppRoot.self) private var root

  init(route: SheetRoute) {
    self.route = route
  }

  var body: some View {
    if let kind = PresetSheetModel.Kind(route) {
      switch route {
      case .savePreset(let serial, _):
        // A device the app no longer lists has no sheet: the window closes it.
        if let device = root.model.device(serial: serial) {
          PresetSheetContent(kind: kind, device: device)
        }
      case .renamePreset, .deletePreset, .review, .writing, .firstWriteNotice, .saveLightPreset,
        .renameLightPreset, .deleteLightPreset:
        PresetSheetContent(kind: kind, device: nil)
      }
    }
  }
}

/// One preset sheet, bound to the window and the library. `device` is the
/// one whose fan is saved; Rename and Delete are about no device.
struct PresetSheetContent: View {
  private let kind: PresetSheetModel.Kind
  private let device: DeviceModel?
  @Environment(AppRoot.self) private var root

  init(kind: PresetSheetModel.Kind, device: DeviceModel?) {
    self.kind = kind
    self.device = device
  }

  var body: some View {
    let actions = PresetActions(root: root)
    let model = PresetSheetModel.make(
      kind, entry: root.window.presetEntry, presets: root.model.presets.presets)
    let controls = Self.controls(of: model, actions: actions)
    PresetSheetBody(
      model: model, name: controls.name, picked: controls.picked,
      confirm: { actions.confirm(on: device) }, cancel: { actions.cancel() }
    )
  }

  /// What the name field and the picker of a sheet are bound to: they
  /// show the model's values and hand what is typed and picked to
  /// `actions`, which keeps it in the window.
  static func controls(
    of model: PresetSheetModel, actions: PresetActions
  ) -> (name: Binding<String>, picked: Binding<FanPreset.ID?>) {
    (
      name: Binding(get: { model.name }, set: { actions.type($0) }),
      picked: Binding(get: { model.picked?.id }, set: { actions.pick($0) })
    )
  }
}

/// A preset sheet as drawn, from a model: the fan symbol beside the title
/// and its text, the picker and the name field under them, the buttons at
/// the bottom.
struct PresetSheetBody: View {
  enum Focus: Hashable { case name, cancel, confirm }

  private nonisolated static let sidePadding: CGFloat = 24
  /// The column of "Preset" and "Name", so the picker and the field align.
  private nonisolated static let labelColumn: CGFloat = 48

  private let model: PresetSheetModel
  private let confirm: () -> Void
  private let cancel: () -> Void
  @Binding private var name: String
  @Binding private var picked: FanPreset.ID?
  @FocusState private var focus: Focus?
  @Environment(\.accessibilitySettings) private var settings

  init(
    model: PresetSheetModel, name: Binding<String>, picked: Binding<FanPreset.ID?>,
    confirm: @escaping () -> Void, cancel: @escaping () -> Void
  ) {
    self.model = model
    self._name = name
    self._picked = picked
    self.confirm = confirm
    self.cancel = cancel
  }

  /// Where the keyboard starts: in the name field, and on Cancel where
  /// Return presses it.
  nonisolated static func defaultFocus(_ model: PresetSheetModel) -> Focus {
    model.cancelIsDefault ? .cancel : model.showsName ? .name : .confirm
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .top, spacing: 12) {
        Image(symbol: model.symbol)
          .font(.system(size: 18))
          .foregroundStyle(.secondary)
          .frame(width: 24, height: 24)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 6) {
          Text(model.title)
            .font(Typography.title)
            .accessibilityAddTraits(.isHeader)
          Text(model.paragraph)
            .font(Typography.secondary)
            .foregroundStyle(.secondary)
          controls
            .padding(.top, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      buttons
    }
    .padding(.horizontal, Self.sidePadding)
    .padding(.top, 20)
    .padding(.bottom, 16)
    .frame(width: Metrics.presetSheet)
    .defaultFocus($focus, Self.defaultFocus(model))
  }

  private var controls: some View {
    VStack(alignment: .leading, spacing: Metrics.gap) {
      if model.showsPicker {
        row(PresetCopy.presetLabel) {
          Picker(PresetCopy.presetLabel, selection: $picked) {
            ForEach(model.choices) { choice in
              Text(choice.name).tag(Optional(choice.id))
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          // As wide as the name field under it, whatever its entry.
          .buttonSizing(.flexible)
        }
      }
      if model.showsName {
        row(PresetCopy.nameLabel) {
          TextField(PresetCopy.nameLabel, text: $name)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            // The label before the field is not read out by itself.
            .accessibilityLabel(PresetCopy.nameLabel)
            .focused($focus, equals: .name)
        }
      }
      if let line = model.line {
        Text(line)
          .font(Typography.caption)
          .foregroundStyle(Theme.blocked(settings))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.leading, Self.labelColumn + Metrics.gap)
      }
    }
  }

  /// A control with its label before it. The control speaks the label.
  private func row(_ label: String, @ViewBuilder control: () -> some View) -> some View {
    HStack(spacing: Metrics.gap) {
      Text(label)
        .frame(width: Self.labelColumn, alignment: .leading)
        .accessibilityHidden(true)
      control()
    }
  }

  private var buttons: some View {
    HStack(spacing: Metrics.gap) {
      Spacer(minLength: 0)
      Button(PresetCopy.cancel, action: cancel)
        .keyboardShortcut(ReviewKeys.cancel(cancelIsDefault: model.cancelIsDefault))
        .focused($focus, equals: .cancel)
      Button(model.confirmTitle, action: confirm)
        .keyboardShortcut(ReviewKeys.confirm(cancelIsDefault: model.cancelIsDefault))
        .help(ReviewKeys.confirmHelp(cancelIsDefault: model.cancelIsDefault) ?? "")
        .disabled(!model.canConfirm)
        .focused($focus, equals: .confirm)
    }
  }
}
