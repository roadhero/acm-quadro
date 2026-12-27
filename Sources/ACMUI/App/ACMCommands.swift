import AppKit
import QuadroAppCore
import QuadroKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - What the menus hold

/// Every item the app adds to the menu bar: its title, its shortcut and
/// whether it can be chosen now. The menus are drawn from this value and
/// from nothing else.
public struct CommandAvailability: Equatable, Sendable {
  enum Command: Hashable, Sendable {
    case writeToDevice, revertToDevice, importBackup
    case undo, redo
    case page(Page)
    case showChanges
    case autoSetup, nextPoint, previousPoint, firstPoint, lastPoint
    /// The submenu "Apply Preset", and what it holds: a preset by its name,
    /// or the line that says there is none.
    case presets
    case applyPreset(String)
    case noPresets
    case savePreset, renamePreset, deletePreset
    /// The Lighting menu: the preview, the selected zone, and the lighting
    /// presets with their submenu.
    case playPreview, nextZone, previousZone, moveZoneUp, moveZoneDown, setUpZone, removeZone
    case lightPresets
    case applyLightPreset(String)
    case saveLightPreset, renameLightPreset, deleteLightPreset
    case readAgain, restoreBackup, revealBackup, deleteBackup, showBackupFolder
  }

  /// The menus the app adds items to, in the menu bar's order.
  enum Menu: String, CaseIterable, Sendable {
    case file = "File"
    case edit = "Edit"
    case view = "View"
    case curve = "Curve"
    /// Only where the Lighting page is offered.
    case lighting = "Lighting"
    case device = "Device"
  }

  struct Shortcut: Equatable, Sendable {
    var key: Character
    var modifiers: EventModifiers

    init(_ key: Character, _ modifiers: EventModifiers = .command) {
      self.key = key
      self.modifiers = modifiers
    }

    static let space: Character = " "
    static let home: Character = "\u{F729}"
    static let end: Character = "\u{F72B}"
    static let up: Character = "\u{F700}"
    static let down: Character = "\u{F701}"

    /// The shortcut as a menu draws it: "⇧⌘Z", "⌥⌘A", "Space", "Home".
    var drawn: String {
      var text = ""
      if modifiers.contains(.control) { text += "⌃" }
      if modifiers.contains(.option) { text += "⌥" }
      if modifiers.contains(.shift) { text += "⇧" }
      if modifiers.contains(.command) { text += "⌘" }
      switch key {
      case Self.space: return text + "Space"
      case Self.home: return text + "Home"
      case Self.end: return text + "End"
      case Self.up: return text + "↑"
      case Self.down: return text + "↓"
      case "\r": return text + "↩"
      default: return text + key.uppercased()
      }
    }
  }

  struct Item: Equatable, Sendable, Identifiable {
    var command: Command
    var title: String
    var shortcut: Shortcut?
    var isEnabled: Bool
    /// Not empty for an item that opens a submenu.
    var submenu: [Item] = []

    var id: Command { command }
  }

  /// The items of each menu, in groups that a separator parts.
  var sections: [Menu: [[Item]]]
  /// Where Undo and Redo go now: decided once, for the items and for
  /// whoever carries them out.
  var undoRoute: UndoRoute
  /// Where Redo goes: see `redoRoute(undo:editing:)`.
  var redoRoute: UndoRoute

  func sections(of menu: Menu) -> [[Item]] {
    sections[menu] ?? []
  }

  /// Every item, those of submenus after the item that opens them.
  var items: [Item] {
    Menu.allCases.flatMap { sections(of: $0).flatMap { $0 } }.flatMap { [$0] + $0.submenu }
  }

  func item(_ command: Command) -> Item? {
    items.first { $0.command == command }
  }

  func isEnabled(_ command: Command) -> Bool {
    item(command)?.isEnabled ?? false
  }

  /// The submenu of presets. Its entries and the three commands after it
  /// are titled as in the header's menu (`PresetCopy`).
  static let applyPreset = "Apply Preset"

  /// What the Lighting menu is drawn from: the preview, the selected
  /// zone's buttons as the Zones card has them, and the lighting presets.
  public struct Lighting: Equatable, Sendable {
    public var isPlaying: Bool
    /// Not while the strip is off.
    public var canPlay: Bool
    /// The selected zone, counted from 0, and how many there are.
    public var zone: Int
    public var zoneCount: Int
    public var canSetUp: Bool
    public var canRemove: Bool
    public var canMoveUp: Bool
    public var canMoveDown: Bool
    /// Every lighting preset by name, the app's own first.
    public var presets: [String]
    /// Whether there is a saved one, to rename or delete.
    public var hasSaved: Bool

    public init(
      isPlaying: Bool, canPlay: Bool, zone: Int, zoneCount: Int, canSetUp: Bool,
      canRemove: Bool, canMoveUp: Bool, canMoveDown: Bool, presets: [String], hasSaved: Bool
    ) {
      self.isPlaying = isPlaying
      self.canPlay = canPlay
      self.zone = zone
      self.zoneCount = zoneCount
      self.canSetUp = canSetUp
      self.canRemove = canRemove
      self.canMoveUp = canMoveUp
      self.canMoveDown = canMoveDown
      self.presets = presets
      self.hasSaved = hasSaved
    }
  }

  static let playPreview = "Play Preview"
  static let pausePreview = "Pause Preview"

  /// What is known of the text being edited, if any.
  public struct Editing: Equatable, Sendable {
    /// A text editor has the keyboard, in the window, a sheet or a popover.
    public var hasEditor: Bool
    /// A field of the window is registered as the one being edited
    /// (`WindowState.registerEdit`).
    public var isRegistered: Bool
    /// That field holds typed text the draft lacks.
    public var hasTypedText: Bool
    /// That field keeps its own undo: its text is no part of the draft.
    public var ownsUndo: Bool
    /// The last thing done to that field was an Undo of what was typed
    /// into it (`WindowState.fieldHoldsRedo`).
    public var holdsRedo: Bool

    public init(
      hasEditor: Bool, isRegistered: Bool, hasTypedText: Bool, ownsUndo: Bool,
      holdsRedo: Bool = false
    ) {
      self.hasEditor = hasEditor
      self.isRegistered = isRegistered
      self.hasTypedText = hasTypedText
      self.ownsUndo = ownsUndo
      self.holdsRedo = holdsRedo
    }

    public static let none = Editing(
      hasEditor: false, isRegistered: false, hasTypedText: false, ownsUndo: false)
  }

  /// Where Undo and Redo go.
  enum UndoRoute: Equatable, Sendable { case draft, field, nowhere }

  /// Undo and Redo go to the draft only when no text is being edited, or
  /// the field being edited is a field of the draft that holds no typed
  /// text. Any other text editor that has the keyboard gets them itself: a
  /// draft field with typed text, a field that owns its undo, a field of a
  /// sheet or of Auto Setup, a field the window does not know.
  ///
  /// `isOverWindow` is whether a sheet, an alert or the Auto Setup preview
  /// is up: the draft is never stepped under one, and what the window
  /// knows of its own field says nothing of an editor in one. `isPaused` is
  /// whether the draft takes no edits.
  static func undoRoute(editing: Editing, isOverWindow: Bool, isPaused: Bool) -> UndoRoute {
    let isDraftFieldAtRest =
      editing.isRegistered && !editing.ownsUndo && !editing.hasTypedText && !isOverWindow
    if editing.hasEditor, !isDraftFieldAtRest { return .field }
    // Typed text is a field's, also when nothing says an editor has it.
    if editing.isRegistered, editing.hasTypedText, !isOverWindow { return .field }
    return isOverWindow || isPaused ? .nowhere : .draft
  }

  /// Where Redo goes, given where Undo goes (`route`). The same place, but
  /// for one case. A draft field whose typed text was just undone holds
  /// the draft's text again, and so is a field at rest, whose Undo is the
  /// draft's. Its Redo is still the field's: it brings the text back,
  /// where a step of the draft would be redone over it.
  static func redoRoute(undo route: UndoRoute, editing: Editing) -> UndoRoute {
    let fieldHoldsIt =
      editing.hasEditor && editing.isRegistered && !editing.ownsUndo && editing.holdsRedo
    return route == .draft && fieldHoldsIt ? .field : route
  }

  /// `facts`, `page` and `draft` are those of the device whose page the
  /// window shows; `draft` is `nil` for a device whose settings were never
  /// read. `chartFocused` is whether the curve chart has the keyboard,
  /// `hasSheet` whether a sheet, an alert or the file panel is up,
  /// `selectedBackup` whether a stored backup is marked and `backupHasFile`
  /// whether it lies on disk. `presets` are the names of the saved fan
  /// presets, `editing` what is known of the text being edited, `popover`
  /// the window's popover and `showsCurve` whether the page shows the curve
  /// editor.
  ///
  /// Under a sheet, an alert or the file panel nothing can be chosen but
  /// Undo and Redo, and those only while a text editor has the keyboard,
  /// whose own they then are. The four point items have keys a text field
  /// needs (Space, Home, End), so they can be chosen only while the chart
  /// has the keyboard and no popover is open.
  public static func make(
    facts: DeviceFacts?, page: Page?, draft: DraftFacts?, chartFocused: Bool, hasSheet: Bool,
    selectedBackup: Bool, presets: [String], editing: Editing, backupHasFile: Bool,
    showsCurve: Bool, popover: PopoverRoute?, offersLighting: Bool = LightingPageOffer.isOn,
    lighting: Lighting? = nil
  ) -> CommandAvailability {
    // A device whose settings were read has pages, a draft and a header.
    // One that is being read has them when it was read before: its draft
    // facts are given only for a draft that holds settings.
    var read: (facts: DeviceFacts, page: Page, draft: DraftFacts)?
    if let facts, let page, let draft {
      switch facts.state {
      case .unreadable: break
      case .connecting, .inSync, .draftPending, .writing, .verifyFailed, .writeIncomplete,
        .offline:
        read = (facts, page, draft)
      }
    }
    let free = !hasSheet
    var isWriting = false
    if case .writing = facts?.state { isWriting = true }
    // As the window has it: the page of a device that is away or being
    // written takes no edits, and the draft is kept.
    let isPaused =
      read.map { $0.draft.isLocked || !$0.facts.isAttached || $0.facts.state == .offline } ?? true
    let edits = free && !isPaused
    var fan: Int?
    if case .fan(let index) = read?.page { fan = index }

    func item(
      _ command: Command, _ title: String, _ shortcut: Shortcut? = nil, _ isEnabled: Bool,
      submenu: [Item] = []
    ) -> Item {
      Item(
        command: command, title: title, shortcut: shortcut, isEnabled: isEnabled,
        submenu: submenu)
    }

    // File. "Write to Device…" opens the review, so it can be chosen only
    // when a review would open. Text typed into a field and not yet entered
    // counts as a change: asking for the write enters it first.
    let hasWork =
      read.map { $0.draft.isDirty || editing.hasTypedText || $0.facts.saveNotConfirmed } ?? false
    // Read-only no review of a write or a restore opens: the two items
    // that ask for one cannot be chosen. Everything else is as ever.
    let isReadOnly = facts?.isReadOnly ?? false
    // No review opens while the device is read again.
    let canWrite =
      edits && !isWriting && !(read?.draft.hasBlocks ?? true) && hasWork && !isReadOnly
      && facts?.state != .connecting && !(facts?.isReadingAgain ?? false)
      // Nor for a draft set against readings that stopped arriving.
      && !(read.map {
        $0.facts.readingsHoldTheDraftsWrite(
          draftIsDirty: $0.draft.isDirty, hasPendingEdit: editing.hasTypedText)
      } ?? false)
    // The Device page's own rules: only restoring needs the device, and
    // while a write runs nothing there takes input.
    let backups = BackupAvailability.make(
      hasSelection: selectedBackup, hasFile: backupHasFile, state: facts?.state ?? .offline,
      isAttached: facts?.isAttached ?? false,
      isPaused: DevicePagePause.isPaused(
        pagePaused: isPaused, state: facts?.state ?? .offline,
        draftIsLocked: read?.draft.isLocked ?? false),
      isReadOnly: isReadOnly)
    let hasPage = free && read != nil
    let file = [
      [
        item(.writeToDevice, "Write to Device…", Shortcut("\r"), canWrite),
        item(.revertToDevice, "Revert to Device", nil, edits && (read?.draft.isDirty ?? false)),
      ],
      [item(.importBackup, "Import Backup…", Shortcut("i"), hasPage && backups.canImport)],
    ]

    // Edit. While the two items are a field's own undo and redo they do not
    // name a step of the draft.
    let route = undoRoute(
      editing: editing, isOverWindow: hasSheet || popover == .autoSetup, isPaused: isPaused)
    let redoRoute = redoRoute(undo: route, editing: editing)
    let stepsOfDraft = route == .field ? nil : read?.draft
    func steps(_ canStep: Bool?, by route: UndoRoute) -> Bool {
      switch route {
      case .field: true
      case .draft: canStep ?? false
      case .nowhere: false
      }
    }
    let edit = [
      [
        item(
          .undo, EditCopy.menuTitle(undo: stepsOfDraft?.undoLabel), Shortcut("z"),
          steps(read?.draft.canUndo, by: route)),
        item(
          .redo, EditCopy.menuTitle(redo: redoRoute == .field ? nil : read?.draft.redoLabel),
          Shortcut("z", [.command, .shift]), steps(read?.draft.canRedo, by: redoRoute)),
      ]
    ]

    // View: the pages of the device showing, in the sidebar's order.
    let view = [
      SidebarModel.pages(offersLighting: offersLighting).enumerated().map { index, page in
        item(.page(page), FieldLabels.page(page), Shortcut(Character(String(index + 1))), hasPage)
      },
      [
        item(
          .showChanges, "Show Unwritten Changes", Shortcut("d", [.command, .shift]),
          hasPage && (read?.facts.changeCount ?? 0) > 0)
      ],
    ]

    // Curve.
    let onFan = edits && fan != nil
    // Space, Home and End are a text field's keys everywhere else, and a
    // popover may hold one.
    let movesPoints = free && chartFocused && popover == nil
    let applies =
      presets.isEmpty
      ? [item(.noPresets, PresetCopy.noPresets, nil, false)]
      : presets.map { item(.applyPreset($0), $0, nil, onFan) }
    let curve = [
      [
        item(
          .autoSetup, CurveCardModel.autoSetup, Shortcut("a", [.command, .option]),
          onFan && showsCurve)
      ],
      [
        item(.nextPoint, "Next Point", Shortcut(Shortcut.space, []), movesPoints),
        item(.previousPoint, "Previous Point", Shortcut(Shortcut.space, .shift), movesPoints),
        item(.firstPoint, "First Point", Shortcut(Shortcut.home, []), movesPoints),
        item(.lastPoint, "Last Point", Shortcut(Shortcut.end, []), movesPoints),
      ],
      [
        item(.presets, applyPreset, nil, onFan, submenu: applies),
        item(.savePreset, PresetCopy.saveCommand, nil, onFan),
        item(.renamePreset, PresetCopy.renameCommand, nil, onFan && !presets.isEmpty),
        item(.deletePreset, PresetCopy.deleteCommand, nil, onFan && !presets.isEmpty),
      ],
    ]

    // Lighting: what the page's own controls do, each enabled as its
    // control is, and only while the page shows.
    var lightingMenu: [[Item]] = []
    if offersLighting {
      let onPage = hasPage && read?.page == .lighting
      let facts = onPage ? lighting : nil
      let editsZones = edits && facts != nil
      lightingMenu = [
        [
          item(
            .playPreview, facts?.isPlaying ?? false ? pausePreview : playPreview,
            Shortcut("p", [.command, .option]), facts?.canPlay ?? false)
        ],
        [
          item(
            .nextZone, "Next Zone", Shortcut("]"),
            facts.map { $0.zone < $0.zoneCount - 1 } ?? false),
          item(.previousZone, "Previous Zone", Shortcut("["), facts.map { $0.zone > 0 } ?? false),
        ],
        [
          item(
            .moveZoneUp, LightingCopy.moveZoneUp, Shortcut(Shortcut.up, [.command, .option]),
            editsZones && (facts?.canMoveUp ?? false)),
          item(
            .moveZoneDown, LightingCopy.moveZoneDown,
            Shortcut(Shortcut.down, [.command, .option]),
            editsZones && (facts?.canMoveDown ?? false)),
          item(.setUpZone, LightingCopy.setUpZone, nil, editsZones && (facts?.canSetUp ?? false)),
          item(.removeZone, "Remove Zone", nil, editsZones && (facts?.canRemove ?? false)),
        ],
        [
          item(
            .lightPresets, applyPreset, nil, editsZones,
            submenu: (facts?.presets ?? []).map { item(.applyLightPreset($0), $0, nil, editsZones) }
          ),
          item(.saveLightPreset, LightPresetCopy.saveCommand, nil, editsZones),
          item(
            .renameLightPreset, PresetCopy.renameCommand, nil,
            editsZones && (facts?.hasSaved ?? false)),
          item(
            .deleteLightPreset, PresetCopy.deleteCommand, nil,
            editsZones && (facts?.hasSaved ?? false)),
        ],
      ]
    }

    // Device. A device that could not be read is asked again from here too.
    var canRead = false
    if let facts, facts.isAttached {
      switch facts.state {
      case .inSync, .draftPending, .verifyFailed, .writeIncomplete, .unreadable: canRead = true
      case .connecting, .writing, .offline: break
      }
    }
    // A backup is marked in the table of the Device page: off that page
    // nothing shows which one a command would act on.
    let onDevicePage = hasPage && read?.page == .device
    let device = [
      [item(.readAgain, "Read Again", Shortcut("r"), free && canRead)],
      [
        item(.restoreBackup, "Restore Backup…", nil, onDevicePage && backups.canRestore),
        item(.revealBackup, "Reveal Backup in Finder", nil, onDevicePage && backups.canReveal),
        item(.deleteBackup, "Delete Backup…", nil, onDevicePage && backups.canDelete),
      ],
      [item(.showBackupFolder, "Show Backup Folder", nil, free)],
    ]

    return CommandAvailability(
      sections: [
        .file: file, .edit: edit, .view: view, .curve: curve, .lighting: lightingMenu,
        .device: device,
      ],
      undoRoute: route, redoRoute: redoRoute)
  }
}

// MARK: - What the items do

/// Carries out a command on the device whose page the window shows.
///
/// Nothing here sends anything to a device: a write and a restore are asked
/// of `FlowController`, which opens the review. Presets are `PresetActions`'.
@MainActor struct CommandRunner {
  let root: AppRoot
  /// The chart's point commands, while the chart has the keyboard.
  var navigator: CurveNavigator?
  /// Sends an action to whatever has the keyboard: the field being edited.
  var sendToFirstResponder: @MainActor (Selector) -> Void = { action in
    NSApplication.shared.sendAction(action, to: nil, from: nil)
  }
  /// Whether a text editor has the keyboard, in any window of the app.
  var hasTextEditor: @MainActor () -> Bool = { KeyboardWatch.shared.isEditingText }
  /// Puts up the panel for a file or a folder to import, and calls back
  /// once when it closes: with what was chosen, or `nil`. `false` when
  /// there is no window to put it on, and then it does not call back.
  var chooseBackup: @MainActor (@escaping @MainActor (URL?) -> Void) -> Bool = Self.openPanel

  /// The device whose page the window shows.
  var device: DeviceModel? {
    RootView.shown(root.window.route, among: root.model.devices)
  }

  /// The fan whose page the window shows, 0-based.
  private var fan: Int? {
    if case .fan(let fan) = root.window.route?.page { fan } else { nil }
  }

  /// The marked backup, while it is still stored.
  private var selectedBackup: Backup? {
    guard let id = root.window.selectedBackup else { return nil }
    return root.model.backups.backups.first { $0.id == id }
  }

  /// Whether the page showing has the curve editor on it.
  private var showsCurve: Bool {
    guard let device, let fan,
      case .mode(let mode) = device.draft.value(of: .fan(fan, .mode))
    else { return false }
    return ModeSegment(mode) == .curve
  }

  /// What is known of the text being edited, asked now.
  private var editing: CommandAvailability.Editing {
    let window = root.window
    return CommandAvailability.Editing(
      hasEditor: hasTextEditor(), isRegistered: window.hasRegisteredEdit,
      // Both: the first is what a view is drawn anew for, the second is
      // asked of the field this moment.
      hasTypedText: window.hasPendingEdit || window.hasTypedText,
      ownsUndo: window.registeredEditOwnsUndo, holdsRedo: window.fieldHoldsRedo)
  }

  /// A sheet, an alert or the file panel is up over the window.
  private var hasSheet: Bool {
    root.window.sheet != nil || root.window.alert != nil || root.window.isChoosingFile
  }

  /// Where Undo and Redo go now, for a draft that takes edits: what the
  /// header's two buttons show. Whether the draft does take edits is the
  /// asker's to add; a field's own undo does not depend on it.
  var undoRoute: CommandAvailability.UndoRoute {
    CommandAvailability.undoRoute(
      editing: editing, isOverWindow: hasSheet || root.window.popover == .autoSetup,
      isPaused: false)
  }

  /// The same for Redo: see `CommandAvailability.redoRoute`.
  var redoRoute: CommandAvailability.UndoRoute {
    CommandAvailability.redoRoute(undo: undoRoute, editing: editing)
  }

  /// What the Lighting menu is drawn from, for the device showing.
  private var lighting: CommandAvailability.Lighting? {
    guard let device, let content = device.draft.content,
      let lighting = content.config.lighting
    else { return nil }
    let selection = root.window.lightingSelection(of: device.id)
    let zones = ZonesModel.make(
      content: content, selected: selection.zone,
      onTheStrip: root.model.stripLengths.length(for: device.id),
      isEditable: !device.draft.isLocked && device.isAttached)
    let library = root.model.lightPresets
    return CommandAvailability.Lighting(
      // What the preview does, the hold of Reduce Motion counted: the item
      // says "Play Preview" over a preview that stands still.
      isPlaying: PreviewPlay(of: device.id, in: root.window).isPlaying,
      canPlay: !lighting.strip.isOff, zone: zones.selected,
      zoneCount: zones.rows.count, canSetUp: zones.canSetUp, canRemove: zones.canRemove,
      canMoveUp: zones.canMoveUp, canMoveDown: zones.canMoveDown,
      presets: library.all.map(\.name), hasSaved: !library.presets.isEmpty)
  }

  var availability: CommandAvailability {
    let device = device
    let backup = selectedBackup
    return CommandAvailability.make(
      facts: device.map { DeviceFacts($0, in: root.model) },
      page: device == nil ? nil : root.window.route?.page,
      draft: device.flatMap { $0.draft.content == nil ? nil : DraftFacts($0.draft) },
      chartFocused: navigator != nil,
      hasSheet: hasSheet,
      selectedBackup: backup != nil, presets: root.model.presets.presets.map(\.name),
      editing: editing,
      backupHasFile: backup.map { root.model.backups.fileURL(for: $0) != nil } ?? false,
      showsCurve: showsCurve, popover: root.window.popover, lighting: lighting)
  }

  /// Does what the item of `command` does. An item that cannot be chosen
  /// now does nothing, however it was reached.
  func perform(_ command: CommandAvailability.Command) {
    guard availability.isEnabled(command) else { return }
    performUnchecked(command)
  }

  /// What `command` does, not asked whether its item can be chosen: for
  /// `perform`, and for a test of a menu that is not offered yet.
  func performUnchecked(_ command: CommandAvailability.Command) {
    let window = root.window
    let say = root.environment.announce
    switch command {
    case .writeToDevice:
      if let device { root.flows.requestWrite(on: device) }
    case .revertToDevice:
      // What is typed and not yet entered goes into the step that is
      // undone, so undoing the revert brings it back.
      window.commitPendingEdit()
      if let device { ZoneActions.revert(device, in: window) }
    case .importBackup:
      importBackup()
    case .undo:
      let route = availability.undoRoute
      step(Selector(("undo:")), by: route) { $0.undo() }
      // After the field has taken it: its Redo brings the text back.
      if route == .field { window.noteFieldUndo() }
    case .redo:
      step(Selector(("redo:")), by: availability.redoRoute) { $0.redo() }
    case .page(let page):
      window.show(page)
    case .showChanges:
      window.commitPendingEdit()
      window.popover = .changes
    case .autoSetup:
      window.commitPendingEdit()
      window.popover = window.popover == .autoSetup ? nil : .autoSetup
    case .nextPoint: navigator?.next()
    case .previousPoint: navigator?.previous()
    case .firstPoint: navigator?.first()
    case .lastPoint: navigator?.last()
    case .presets, .noPresets:
      break
    case .applyPreset(let name):
      // By name, as the menu lists them: the library holds each name once.
      guard let device, let fan,
        let preset = root.model.presets.presets.first(where: { $0.name == name })
      else { return }
      PresetActions(root: root).apply(preset, toFan: fan, of: device)
    case .savePreset:
      if let device, let fan { PresetActions(root: root).askToSave(fan: fan, of: device) }
    case .renamePreset:
      PresetActions(root: root).askToRename()
    case .deletePreset:
      PresetActions(root: root).askToDelete()
    case .lightPresets:
      break
    case .playPreview:
      guard let device else { return }
      // As the card's button: Play lets go of the hold of Reduce Motion.
      PreviewPlay.press(on: device.id, in: window)
    case .nextZone, .previousZone:
      guard let device else { return }
      let zone = window.lightingSelection(of: device.id).zone
      ZoneActions.select(command == .nextZone ? zone + 1 : zone - 1, of: device, in: window)
    case .moveZoneUp:
      if let device { ZoneActions.move(.up, device, in: window, saying: say) }
    case .moveZoneDown:
      if let device { ZoneActions.move(.down, device, in: window, saying: say) }
    case .setUpZone:
      if let device { ZoneActions.setUp(device, in: window, saying: say) }
    case .removeZone:
      if let device { ZoneActions.remove(device, in: window, saying: say) }
    case .applyLightPreset(let name):
      // By name, as the menu lists them: the library holds each name once.
      guard let device, let preset = root.model.lightPresets.all.first(where: { $0.name == name })
      else { return }
      LightPresetActions(root: root).apply(preset, to: device)
    case .saveLightPreset:
      if let device { LightPresetActions(root: root).askToSave(of: device) }
    case .renameLightPreset:
      LightPresetActions(root: root).askToRename()
    case .deleteLightPreset:
      LightPresetActions(root: root).askToDelete()
    case .readAgain:
      guard let device else { return }
      window.commitPendingEdit()
      Task { await device.reload() }
    case .restoreBackup:
      if let device, let backup = selectedBackup {
        root.flows.requestRestore(backup, onto: device)
      }
    case .revealBackup:
      if let backup = selectedBackup { BackupActions(root: root).reveal(backup) }
    case .deleteBackup:
      if let backup = selectedBackup { BackupActions(root: root).delete(backup) }
    case .showBackupFolder:
      root.environment.reveal(root.environment.directories.backups)
    }
  }

  /// Undo or redo, where the menus' own rule sends it: to the text editor
  /// that has the keyboard, as the system's action, or to the draft, after
  /// what its field holds is entered.
  private func step(
    _ action: Selector, by route: CommandAvailability.UndoRoute, _ change: (Draft) -> Void
  ) {
    switch route {
    case .field:
      sendToFirstResponder(action)
    case .draft:
      root.window.commitPendingEdit()
      if let device {
        let before = device.draft.content
        change(device.draft)
        // A zone move that is undone or redone takes the selection along.
        ZoneActions.follow(from: before, to: device.draft.content, device, in: root.window)
      }
    case .nowhere:
      break
    }
  }

  /// While the panel is up the menus behave as under a sheet, so a second
  /// Import Backup… does nothing.
  private func importBackup() {
    guard let device else { return }
    let window = root.window
    window.commitPendingEdit()
    let actions = BackupActions(root: root)
    let page = Route(serial: device.id, page: .device)
    window.isChoosingFile = true
    let isUp = chooseBackup { url in
      window.isChoosingFile = false
      // A panel that is closed without a choice is no import.
      guard let url else { return }
      Task { await actions.importAndTell(at: url, into: device, askedOn: page) }
    }
    if !isUp {
      window.isChoosingFile = false
      window.notice = .refused(CommandCopy.importNeedsAWindow)
    }
  }

  /// The system's panel, as a sheet on the app's window.
  private static func openPanel(_ closed: @escaping @MainActor (URL?) -> Void) -> Bool {
    guard let window = NSApplication.shared.mainWindow else { return false }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.folder, .data]
    panel.prompt = "Import"
    panel.beginSheetModal(for: window) { response in
      closed(response == .OK ? panel.url : nil)
    }
    return true
  }
}

/// Whether a text editor has the keyboard in the app's key window.
///
/// Observable, so the menus are drawn anew when it changes: what has the
/// keyboard is otherwise nothing a view is told of.
@MainActor @Observable final class KeyboardWatch {
  static let shared = KeyboardWatch()

  private(set) var isEditingText = false
  @ObservationIgnored private var observation: NSKeyValueObservation?
  @ObservationIgnored private var isStarted = false

  /// Follows the app's key window from now on. Called once, by the menus.
  func start() {
    guard !isStarted else { return }
    isStarted = true
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in
        // Posted on the main thread, where a window changes its key state.
        MainActor.assumeIsolated { self?.follow(NSApplication.shared.keyWindow) }
      }
    }
    follow(NSApplication.shared.keyWindow)
  }

  /// Follows what has the keyboard in `window`; with `nil`, nothing has it.
  func follow(_ window: NSWindow?) {
    observation = window?.observe(\.firstResponder, options: [.initial]) { [weak self] window, _ in
      // A window's first responder changes on the main thread only.
      MainActor.assumeIsolated { self?.note(window.firstResponder is NSText) }
    }
    if window == nil { note(false) }
  }

  private func note(_ isEditing: Bool) {
    if isEditing != isEditingText { isEditingText = isEditing }
  }
}

// MARK: - The menu bar

/// The menu bar: File, Edit, View, Curve, Lighting where its page is
/// offered, and Device.
///
/// The app menu, Window and Help are the system's, and so are Close Window,
/// the pasteboard items of Edit and, through `SidebarCommands`, Hide
/// Sidebar on ⌃⌘S: without it the system's item is on ⌥⌘S. The app menu's
/// About item opens the system's panel with one line added (`AboutPanel`).
/// Help has one item of the app's (`HelpItems`).
public struct ACMCommands: Commands {
  private let root: AppRoot

  public init(root: AppRoot) {
    self.root = root
    KeyboardWatch.shared.start()
  }

  public var body: some Commands {
    CommandGroup(replacing: .appInfo) {
      Button(AboutPanel.menuTitle) {
        NSApplication.shared.orderFrontStandardAboutPanel(options: AboutPanel.options)
      }
    }
    CommandGroup(replacing: .newItem) {
      FocusedCommandItems(menu: .file, root: root)
    }
    CommandGroup(replacing: .undoRedo) {
      FocusedCommandItems(menu: .edit, root: root)
    }
    CommandGroup(before: .toolbar) {
      FocusedCommandItems(menu: .view, root: root)
      Divider()
    }
    SidebarCommands()
    CommandMenu(CommandAvailability.Menu.curve.rawValue) {
      FocusedCommandItems(menu: .curve, root: root)
    }
    if LightingPageOffer.isOn {
      CommandMenu(CommandAvailability.Menu.lighting.rawValue) {
        FocusedCommandItems(menu: .lighting, root: root)
      }
    }
    CommandMenu(CommandAvailability.Menu.device.rawValue) {
      FocusedCommandItems(menu: .device, root: root)
    }
    // No help book, and no second item for the sidebar there: one item,
    // which opens the README.
    CommandGroup(replacing: .help) {
      HelpItems(environment: root.environment)
    }
  }
}

/// The Help menu's one item: it opens the published README in the browser.
struct HelpItems: View {
  let environment: UIEnvironment

  var body: some View {
    Button(HelpCopy.item) {
      if let page = URL(string: HelpCopy.page) { environment.openLink(page) }
    }
  }
}

/// The system's About panel, with one line under the name and version:
/// that the app is unofficial. Everything else in it is the system's, from
/// the bundle.
enum AboutPanel {
  static let menuTitle = "About \(HeaderModel.appName)"

  /// What the panel is given beyond the bundle's own: the line, as its
  /// credits, drawn like the panel's other small text.
  @MainActor static var options: [NSApplication.AboutPanelOptionKey: Any] {
    let centred = NSMutableParagraphStyle()
    centred.alignment = .center
    return [
      .credits: NSAttributedString(
        string: FirstWriteNoticeCopy.about,
        attributes: [
          .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
          .foregroundColor: NSColor.labelColor,
          .paragraphStyle: centred,
        ])
    ]
  }
}

/// The app's items of one menu, with the chart's point commands while the
/// chart has the keyboard.
private struct FocusedCommandItems: View {
  let menu: CommandAvailability.Menu
  let root: AppRoot
  /// Set only while the chart has the keyboard. The point items hang on
  /// this and on nothing weaker: an item that can be chosen takes Home and
  /// End from a text field.
  @FocusedValue(\.curveNavigator) private var navigator

  var body: some View {
    CommandItems(menu: menu, runner: CommandRunner(root: root, navigator: navigator))
  }
}

/// The app's items of one menu as `runner` has them now. A view, so that
/// it is drawn anew when what it reads of the models changes.
struct CommandItems: View {
  let menu: CommandAvailability.Menu
  let runner: CommandRunner

  var body: some View {
    let sections = runner.availability.sections(of: menu)
    ForEach(Array(sections.enumerated()), id: \.offset) { index, items in
      if index > 0 { Divider() }
      ForEach(items) { item in
        entry(item)
      }
    }
  }

  @ViewBuilder private func entry(_ item: CommandAvailability.Item) -> some View {
    if item.submenu.isEmpty {
      button(item)
    } else if item.isEnabled {
      Menu(item.title) {
        ForEach(item.submenu) { button($0) }
      }
    } else {
      // A menu cannot be disabled as a whole: one that cannot be opened is
      // drawn as an item that cannot be chosen.
      Button(item.title) {}
        .disabled(true)
    }
  }

  @ViewBuilder private func button(_ item: CommandAvailability.Item) -> some View {
    if let shortcut = item.shortcut {
      Button(item.title) { runner.perform(item.command) }
        .keyboardShortcut(KeyEquivalent(shortcut.key), modifiers: shortcut.modifiers)
        .disabled(!item.isEnabled)
    } else {
      Button(item.title) { runner.perform(item.command) }
        .disabled(!item.isEnabled)
    }
  }
}
