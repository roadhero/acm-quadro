import QuadroAppCore
import QuadroKit
import SwiftUI

// MARK: - What the table shows

/// The stored backups as the table lists them.
struct BackupsModel: Equatable {
  struct Row: Equatable, Identifiable {
    var id: Backup.ID
    var date: String
    var time: String
    var firmware: String
    var source: String
    /// What each of the four cells says: "23 November 2026", "14:02:11",
    /// "firmware 1034", "automatic, before a write".
    var spokenCells: [String]

    /// The row as it is read out, cell after cell: "23 November 2026,
    /// 14:02:11, firmware 1034, automatic, before a write".
    var spoken: String { spokenCells.joined(separator: ", ") }
  }

  /// Newest first, the backups of every unit.
  var rows: [Row]
  /// "4 backups"; `nil` with none, where the table says so itself.
  var count: String?

  /// A write of settings and names has two passes and saves two.
  static let heading = "Backups — one is saved automatically before each part of a write"
  static let spokenLabel = "Backups, newest first"
  static let empty = "No backups yet. One is saved automatically before the first write."

  /// `serial` is the unit whose page shows: a backup of another unit says
  /// whose it is. A date is shown as it is stored, in `locale` and
  /// `timeZone`, with seconds; a backup that had to take a later stamp than
  /// the clock's is listed under that stamp.
  static func make(
    backups: [Backup], serial: String, locale: Locale, timeZone: TimeZone
  ) -> BackupsModel {
    let newestFirst = backups.sorted { a, b in
      a.date != b.date ? a.date > b.date : a.serial < b.serial
    }
    func date(_ backup: Backup, _ style: Date.FormatStyle.DateStyle) -> String {
      backup.date.formatted(
        Date.FormatStyle(date: style, time: .omitted, locale: locale, timeZone: timeZone))
    }
    let rows = newestFirst.map { backup in
      let time = SubtitleCopy.clockTime(backup.date, locale: locale, timeZone: timeZone)
      let firmware = String(backup.firmware)
      return Row(
        id: backup.id, date: date(backup, .abbreviated), time: time, firmware: firmware,
        source: BackupActions.source(of: backup, on: serial),
        spokenCells: [
          date(backup, .long), time, "firmware \(firmware)",
          BackupActions.source(of: backup, on: serial, isSpoken: true),
        ])
    }
    return BackupsModel(rows: rows, count: count(rows.count))
  }

  private static func count(_ count: Int) -> String? {
    switch count {
    case 0: nil
    case 1: "1 backup"
    default: "\(count) backups"
    }
  }
}

// MARK: - Views

/// The stored backups and what can be done with one: a table that is as
/// high as its rows, and under it the actions.
struct BackupsTable: View {
  private let device: DeviceModel
  private let isPaused: Bool
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @FocusState private var isFocused: Bool
  /// Puts up the panel to choose what to import; `nil` is the app's own.
  private let chooseBackup: (@MainActor (@escaping @MainActor (URL?) -> Void) -> Bool)?

  /// The system's heights of a table's header and of one row, and the room
  /// it leaves above the first row and below the last.
  nonisolated static let headerHeight: CGFloat = 28
  nonisolated static let rowHeight: CGFloat = 24
  nonisolated static let rowsPadding: CGFloat = 15

  /// The height at which the table shows `rows` rows and has nothing to
  /// scroll. With none it keeps the room of one row, for the sentence that
  /// says so.
  nonisolated static func height(rows: Int) -> CGFloat {
    headerHeight + CGFloat(max(rows, 1)) * rowHeight + rowsPadding
  }

  /// `isPaused` is whether a write is running, during which nothing here
  /// takes input. A device that is disconnected does not pause it: only
  /// restoring needs the device.
  init(
    device: DeviceModel, isPaused: Bool = false,
    chooseBackup: (@MainActor (@escaping @MainActor (URL?) -> Void) -> Bool)? = nil
  ) {
    self.device = device
    self.isPaused = isPaused
    self.chooseBackup = chooseBackup
  }

  private var actions: BackupActions { BackupActions(root: root) }
  private var stored: [Backup] { root.model.backups.backups }

  /// The marked backup, while it is still stored.
  private var selected: Backup? {
    guard let id = root.window.selectedBackup else { return nil }
    return stored.first { $0.id == id }
  }

  private func availability(of backup: Backup?) -> BackupAvailability {
    BackupAvailability.make(
      hasSelection: backup != nil,
      hasFile: backup.map { root.model.backups.fileURL(for: $0) != nil } ?? false,
      state: device.state, isAttached: device.isAttached, isPaused: isPaused,
      isReadOnly: device.isReadOnly)
  }

  var body: some View {
    let model = BackupsModel.make(
      backups: stored, serial: device.id, locale: locale,
      timeZone: root.environment.timeZone)
    VStack(alignment: .leading, spacing: Metrics.groupTitleGap) {
      Text(BackupsModel.heading)
        .font(Typography.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.leading, FormRowMetrics.horizontalPadding)
        .accessibilityAddTraits(.isHeader)
      Card {
        VStack(spacing: 0) {
          table(model)
          Divider()
          actionBar(model)
        }
      }
    }
    .onChange(of: root.window.pendingFocus, initial: true) { _, target in
      if target == .backups { isFocused = true }
    }
  }

  /// A time of the table, in figures of one width.
  nonisolated static func timeText(_ time: String) -> Text {
    Text(verbatim: time).monospacedDigit()
  }

  private func table(_ model: BackupsModel) -> some View {
    Table(model.rows, selection: marked) {
      // Each cell says its part of the row's description, so a row read
      // out cell after cell is that description.
      TableColumn("Date") { row in
        Text(verbatim: row.date).accessibilityLabel(row.spokenCells[0])
      }
      .width(Metrics.backupsColumns[0] ?? 128)
      // The system writes an hour before ten with one digit: the times end
      // on the right, in figures of one width, so "9:41:55" lines up with
      // "14:02:11" under it.
      TableColumn("Time") { row in
        // The cell alone ends on the right: the column's own alignment
        // would take its head there too, away from the other heads.
        Self.timeText(row.time)
          .frame(maxWidth: .infinity, alignment: .trailing)
          .accessibilityLabel(row.spokenCells[1])
      }
      .width(Metrics.backupsColumns[1] ?? 96)
      TableColumn("Firmware") { row in
        Text(verbatim: row.firmware).accessibilityLabel(row.spokenCells[2])
      }
      .width(Metrics.backupsColumns[2] ?? 88)
      TableColumn("Source") { row in
        // On the selection the secondary colour is too faint to read.
        Text(verbatim: row.source)
          .foregroundStyle(row.id == selected?.id ? .primary : .secondary)
          .accessibilityLabel(row.spokenCells[3])
      }
    }
    .alternatingRowBackgrounds(.disabled)
    .scrollContentBackground(.hidden)
    // Return and a double click restore; nothing is written before the
    // review is confirmed.
    // The system's table goes on taking keys and clicks inside a disabled
    // view, so what a paused page may do is asked here, of the same
    // availability as the buttons. Return and a double click ask the flows
    // also for a device that is away, which then say why in the status row.
    .contextMenu(forSelectionType: Backup.ID.self) { ids in
      if let backup = stored.first(where: { ids.contains($0.id) }) {
        let available = availability(of: backup)
        Button("Restore…") { root.flows.requestRestore(backup, onto: device) }
          .disabled(!available.canRestore)
        Button("Reveal in Finder") { actions.reveal(backup) }
          .disabled(!available.canReveal)
        Divider()
        Button("Delete…") { actions.delete(backup) }
          .disabled(!available.canDelete)
      }
    } primaryAction: { ids in
      guard !isPaused, let backup = stored.first(where: { ids.contains($0.id) }) else { return }
      root.flows.requestRestore(backup, onto: device)
    }
    .onDeleteCommand {
      if let selected, availability(of: selected).canDelete { actions.delete(selected) }
    }
    .focused($isFocused)
    .frame(height: Self.height(rows: model.rows.count))
    .overlay(alignment: .bottomLeading) {
      if model.rows.isEmpty {
        Text(BackupsModel.empty)
          .foregroundStyle(.secondary)
          .padding(.horizontal, FormRowMetrics.horizontalPadding)
          .frame(height: Self.rowHeight + Self.rowsPadding)
      }
    }
    .accessibilityLabel(BackupsModel.spokenLabel)
  }

  private func actionBar(_ model: BackupsModel) -> some View {
    let available = availability(of: selected)
    return HStack(spacing: Metrics.gap) {
      Button("Restore…") {
        if let selected { root.flows.requestRestore(selected, onto: device) }
      }
      .disabled(!available.canRestore)
      .help(available.restoreHelp ?? "")
      Button("Reveal in Finder") {
        if let selected { actions.reveal(selected) }
      }
      .disabled(!available.canReveal)
      Button("Delete…") {
        if let selected { actions.delete(selected) }
      }
      .disabled(!available.canDelete)
      Spacer(minLength: Metrics.gap)
      if let count = model.count {
        Text(count)
          .font(Typography.caption)
          .foregroundStyle(.secondary)
      }
      Button("Import Backup…") { importBackup() }
        .disabled(!available.canImport)
    }
    .padding(Metrics.gap)
  }

  /// What File ▸ Import Backup… does, through the same runner: one panel,
  /// which the window knows of, so the menus, the shortcuts and Quit wait
  /// for it as they do under a sheet.
  private func importBackup() {
    var commands = CommandRunner(root: root)
    if let chooseBackup { commands.chooseBackup = chooseBackup }
    commands.perform(.importBackup)
  }

  /// One row at a time; a backup that is no longer stored is not marked.
  private var marked: Binding<Backup.ID?> {
    Binding(
      get: { selected?.id },
      set: { root.window.selectedBackup = $0 })
  }
}
