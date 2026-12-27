import Foundation
import QuadroAppCore
import QuadroKit

/// Which of a backup's actions can be taken now.
struct BackupAvailability: Equatable {
  var canRestore: Bool
  /// Why Restore… cannot be taken though a backup is marked: the help tag
  /// of the disabled button. `nil` when it can, and with no backup marked.
  var restoreHelp: String?
  var canReveal: Bool
  var canDelete: Bool
  var canImport: Bool

  static let notConnected =
    "Connect the QUADRO and wait for it to be read before restoring a backup."
  static let unreadable = "The device could not be read."
  static let writing = DeviceStateCopy.beingWritten

  /// `hasFile` is whether the marked backup lies on disk. Restoring needs
  /// a device that is attached, read and not being written. Revealing,
  /// deleting and importing need no device: they are there while it is
  /// disconnected. While a write runs (`isPaused`) the page takes no input
  /// at all. Read-only (`DeviceModel.isReadOnly`) nothing is restored,
  /// whatever the device's state; the rest is as ever.
  static func make(
    hasSelection: Bool, hasFile: Bool, state: DeviceState, isAttached: Bool, isPaused: Bool,
    isReadOnly: Bool = false
  ) -> BackupAvailability {
    let unavailable: String? =
      if isReadOnly {
        ReadOnlyCopy.banner
      } else if isPaused {
        writing
      } else {
        switch state {
        case .inSync, .draftPending, .verifyFailed, .writeIncomplete:
          isAttached ? nil : notConnected
        case .offline, .connecting: notConnected
        case .unreadable: unreadable
        case .writing: writing
        }
      }
    return BackupAvailability(
      canRestore: hasSelection && unavailable == nil,
      restoreHelp: hasSelection ? unavailable : nil,
      canReveal: hasSelection && hasFile && !isPaused,
      canDelete: hasSelection && !isPaused,
      canImport: !isPaused)
  }
}

/// Importing, revealing and deleting backups.
///
/// Nothing here writes to a device. Restoring a backup is asked of
/// `FlowController.requestRestore(_:onto:)`.
@MainActor public struct BackupActions {
  private let root: AppRoot

  public init(root: AppRoot) {
    self.root = root
  }

  /// Copies what lies at `url` into the store and marks it in the table:
  /// also a backup that was there already. A raw file takes serial,
  /// firmware and names from `device` as it was last read. The result is
  /// the line for the status row of the Device page.
  public func importFile(at url: URL, into device: DeviceModel?) async -> PageNotice {
    Self.importNotice(await importResult(at: url, into: device))
  }

  /// Imports, then says what came of it where the person is now: on the
  /// Device page `page` the import was asked on, or, after they went on to
  /// another page, there, as a line that is not about that page's entries.
  func importAndTell(at url: URL, into device: DeviceModel?, askedOn page: Route) async {
    let result = await importResult(at: url, into: device)
    root.window.notice = Self.importNotice(
      result, isOnDevicePage: root.window.route == page, locale: root.environment.locale,
      timeZone: root.environment.timeZone)
  }

  private func importResult(
    at url: URL, into device: DeviceModel?
  ) async -> Result<Backup, BackupImportError> {
    let context = device.flatMap { device in
      device.snapshot.map { snapshot in
        RawImportContext(
          serial: device.id, firmware: snapshot.status.firmware, names: snapshot.names)
      }
    }
    // A file chosen in the system's panel may lie outside what the app can
    // read by itself.
    let isScoped = url.startAccessingSecurityScopedResource()
    defer {
      if isScoped { url.stopAccessingSecurityScopedResource() }
    }
    do throws(BackupImportError) {
      let backup = try await root.model.backups.importFile(at: url, context: context)
      root.window.selectedBackup = backup.id
      return .success(backup)
    } catch {
      if case .alreadyImported(let id) = error { root.window.selectedBackup = id }
      return .failure(error)
    }
  }

  /// Selects the backup's folder in Finder. A backup without a file has
  /// nothing to show.
  public func reveal(_ backup: Backup) {
    guard let url = root.model.backups.fileURL(for: backup) else { return }
    root.environment.reveal(url)
  }

  /// Asks before deleting. Nothing is deleted here: the alert's button
  /// calls `FlowController.resolve(.deleteBackup, …)`.
  public func delete(_ backup: Backup) {
    root.window.enqueue(
      .deleteBackup(backup, permanently: root.model.backups.fileURL(for: backup) == nil))
  }

  // MARK: - Copy

  /// The Source column: how the backup came into the store, and the unit it
  /// is of when that is not the one with `serial`. A backup stored before
  /// origins were recorded says only whose it is.
  public nonisolated static func source(of backup: Backup, on serial: String) -> String {
    source(of: backup, on: serial, isSpoken: false)
  }

  /// "Backup from 23 Nov 2026 at 14:32:07": a backup is named by its date,
  /// in the system's format with seconds.
  ///
  /// A unit has one backup to the second, so two of one second are of two
  /// units. Where `stored` holds another backup of this one's second, the
  /// name says whose it is: "Backup of 01234-56789 from 23 Nov 2026 at
  /// 14:32:07".
  public nonisolated static func title(
    of backup: Backup, among stored: [Backup] = [], locale: Locale, timeZone: TimeZone
  ) -> String {
    let date = ReviewModel.dateAndTime(backup.date, locale: locale, timeZone: timeZone)
    guard isOneOfSeveral(backup, among: stored) else { return "Backup from \(date)" }
    return "Backup of \(backup.serial) from \(date)"
  }

  /// Whether `stored` holds another backup of the second of `backup`.
  nonisolated static func isOneOfSeveral(_ backup: Backup, among stored: [Backup]) -> Bool {
    stored.contains { $0.id != backup.id && $0.date == backup.date }
  }

  nonisolated static let imported = "Imported 1 backup. Nothing was written to the device."

  /// The line for the status row of the Device page after an import: what
  /// was imported, or the one sentence of what kept it from being imported.
  nonisolated static func importNotice(_ result: Result<Backup, BackupImportError>) -> PageNotice {
    switch result {
    // A file of settings alone names no unit: whose the backup became.
    case .success(let backup) where backup.identityIsOfTheImportingDevice:
      .info(WayOutCopy.importedSettingsOnly(serial: backup.serial, firmware: backup.firmware))
    case .success: .info(imported)
    case .failure(let error): .refused(sentence(for: error))
    }
  }

  /// The same for wherever the person is when the import ends. On another
  /// page than the Device page the line names the backup, and a failure is
  /// said without "Not accepted.", which is about that page's entries.
  nonisolated static func importNotice(
    _ result: Result<Backup, BackupImportError>, isOnDevicePage: Bool, locale: Locale,
    timeZone: TimeZone
  ) -> PageNotice {
    guard !isOnDevicePage else { return importNotice(result) }
    switch result {
    case .success(let backup):
      let date = ReviewModel.dateAndTime(backup.date, locale: locale, timeZone: timeZone)
      let whose =
        backup.identityIsOfTheImportingDevice
        ? " " + WayOutCopy.rawImport(serial: backup.serial, firmware: backup.firmware) : ""
      return .info("Imported the backup from \(date). Nothing was written to the device." + whose)
    case .failure(let error):
      return .info(sentence(for: error))
    }
  }

  nonisolated static func sentence(for error: BackupImportError) -> String {
    switch error {
    case .unrecognised:
      "Not imported: the file is not a backup folder, a Windows software export or a"
        + " \(ConfigBlob.size)-byte settings file."
    case .namesRequired:
      "Not imported: this file has settings but no names. Connect the QUADRO, wait until it"
        + " is read, then import the file again."
    case .invalid(let reason):
      because("Not imported", reason)
    case .alreadyImported:
      "Not imported again: this backup is already in the list."
    case .sameSecond:
      "Not imported: another backup of this QUADRO from the same second is in the list."
    }
  }

  /// `head` with the reason after it. A reason of the app's own is a
  /// fragment and stands after a colon; the system's is a sentence.
  nonisolated static func because(_ head: String, _ reason: String) -> String {
    var reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !reason.isEmpty else { return head + "." }
    if !reason.hasSuffix(".") { reason += "." }
    let isSentence = reason.first?.isUppercase == true
    return head + (isSentence ? ". " : ": ") + reason
  }

  /// The source as the table shows it, or as a row says it.
  nonisolated static func source(of backup: Backup, on serial: String, isSpoken: Bool) -> String {
    let isOtherUnit = backup.serial != serial
    guard let origin = backup.origin else {
      if isOtherUnit { return (isSpoken ? "from " : "From ") + backup.serial }
      return isSpoken ? "this QUADRO" : "This QUADRO"
    }
    let how =
      switch origin {
      case .automatic: isSpoken ? "automatic, before a write" : "Automatic, before a write"
      case .importedBackup: isSpoken ? "imported backup" : "Imported backup"
      case .windowsExport: "Windows software export"
      case .rawFile: isSpoken ? "settings-only file" : "Settings-only file"
      }
    guard isOtherUnit else { return how }
    return how + (isSpoken ? ", " : " · ") + "from \(backup.serial)"
  }
}
