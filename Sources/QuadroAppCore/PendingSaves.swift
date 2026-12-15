import Foundation
import QuadroKit
import Synchronization

/// Names a backup in the store without holding any of it: the unit it was
/// taken from and its stamp, which together are its id there.
public struct BackupReference: Equatable, Sendable {
  /// The unit the backup was taken from.
  public var serial: String
  /// The backup's stamp, `yyyyMMdd'T'HHmmss'Z'`.
  public var stamp: String

  public init(serial: String, stamp: String) {
    self.serial = serial
    self.stamp = stamp
  }

  public init(_ backup: Backup) {
    self.init(serial: backup.serial, stamp: backup.stamp)
  }

  /// When the backup was taken, as its stamp says; `nil` for a stamp that
  /// is not one.
  public var date: Date? {
    guard let date = try? Self.stampStyle.parse(stamp), date.formatted(Self.stampStyle) == stamp
    else { return nil }
    return date
  }

  /// Whether this names the stored backup `backup`.
  public func names(_ backup: Backup) -> Bool {
    backup.serial == serial && backup.stamp == stamp
  }

  /// Whether the serial is in printed form and the stamp is a stamp.
  var isWellFormed: Bool { SerialNumber.isPrinted(serial) && date != nil }

  /// The style of `Backup.stamp`.
  private static let stampStyle = Date.ISO8601FormatStyle(
    dateSeparator: .omitted,
    dateTimeSeparator: .standard,
    timeSeparator: .omitted,
    timeZoneSeparator: .omitted,
    includingFractionalSeconds: false,
    timeZone: .gmt
  )
}

/// A restore that was begun on a device and is not known to have ended:
/// which backup it was of. It names the backup and holds none of it.
public struct RestoreRecord: Equatable, Sendable {
  /// The unit the backup was taken from: the device's own serial, or
  /// another unit's.
  public var backupSerial: String
  /// The backup's stamp, `yyyyMMdd'T'HHmmss'Z'`. With `backupSerial` it is
  /// the backup's id in the store.
  public var stamp: String
  /// The restore was started from a confirmation for a backup of another
  /// unit (`RestoreConfirmation.isCrossUnit`). `false` for a backup of the
  /// same unit, and for a record that does not say.
  public var crossUnitConfirmed: Bool

  public init(backupSerial: String, stamp: String, crossUnitConfirmed: Bool) {
    self.backupSerial = backupSerial
    self.stamp = stamp
    self.crossUnitConfirmed = crossUnitConfirmed
  }

  /// The backup the restore was begun with.
  public var backup: BackupReference { BackupReference(serial: backupSerial, stamp: stamp) }

  /// When the backup was taken, as its stamp says; `nil` for a stamp that
  /// is not one.
  public var date: Date? { backup.date }

  /// Whether the record names the stored backup `backup`.
  public func names(_ backup: Backup) -> Bool { self.backup.names(backup) }

  /// Whether the serial is in printed form and the stamp is a stamp.
  var isWellFormed: Bool { backup.isWellFormed }
}

/// Remembers, for each device, the reports that were set without a save
/// that is known to have stored them, and the restore that was begun on it
/// and not finished. It outlives the app, so a relaunch still knows that a
/// device may hold settings it will lose at the next power loss, and that
/// it may hold part of a backup.
public protocol PendingSaves: Sendable {
  /// The reports recorded for `serial`; none when nothing is recorded. While
  /// the record `isDamaged` that is both reports, for every serial: what it
  /// held is not known, and a device with an unconfirmed save must not be
  /// taken for one in sync.
  func reports(for serial: String) -> Set<WriteStage>
  /// There is a record and it cannot be read, or whether there is one
  /// cannot be told. It stays so until the next `record` that succeeds.
  var isDamaged: Bool { get }
  /// Replaces the reports recorded for `serial`; no reports removes their
  /// entry. The restore recorded for `serial` is left as it is.
  ///
  /// `backup` is the backup taken before the write that leaves `reports`
  /// unsaved. It is kept with the entry when the entry is new: one that
  /// has reports already keeps what it has, a reference or none, since a
  /// backup taken later is of a device that was written half already.
  /// With the entry the reference goes.
  func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, for serial: String
  ) throws(StoreError)
  /// The backup taken before the write that left the reports of `serial`
  /// unsaved; `nil` when none is on record, when nothing is unsaved, and
  /// while the record `isDamaged`.
  func backupBeforeUnsaved(for serial: String) -> BackupReference?
  /// As `record(_:before:for:)`, and says whether the write that leaves
  /// `reports` unsaved changes the lighting. That is kept with the entry
  /// once it was said, while the settings are among its reports: a later
  /// write of the same device, which stores again what the first left,
  /// does not take it back. The lighting is in the settings, so an entry
  /// with the names alone says it of no write. With the entry it goes.
  func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, changesLighting: Bool,
    for serial: String
  ) throws(StoreError)
  /// Whether a write that left the reports of `serial` unsaved changed the
  /// lighting; `false` when none is on record to have done so, when
  /// nothing is unsaved, and while the record `isDamaged`.
  func unsavedChangedLighting(for serial: String) -> Bool
  /// The restore recorded for `serial`; `nil` when none is, and while the
  /// record `isDamaged`: what it held cannot be named then.
  func unfinishedRestore(for serial: String) -> RestoreRecord?
  /// Replaces the restore recorded for `serial`; `nil` removes it. The
  /// entry is apart from the reports of `serial`: it stays when they are
  /// all saved, and `record(_:for:)` does not touch it.
  func recordRestore(_ restore: RestoreRecord?, for serial: String) throws(StoreError)
}

extension PendingSaves {
  /// `record(_:before:for:)` without a backup to name.
  public func record(_ reports: Set<WriteStage>, for serial: String) throws(StoreError) {
    try record(reports, before: nil, for: serial)
  }

  /// A record that does not keep what a write changed: the reports and
  /// the backup alone.
  public func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, changesLighting: Bool,
    for serial: String
  ) throws(StoreError) {
    try record(reports, before: backup, for: serial)
  }

  public func unsavedChangedLighting(for serial: String) -> Bool { false }
}

/// The record as one small JSON file, written whole each time.
///
/// The file is of format 3. A file of format 1, which had no restores,
/// and one of format 2, whose entries were the reports alone, are read as
/// what they say, with no backup named; whatever is written is format 3.
/// An entry's `lighting` came later within format 3 and is written only
/// when it is true: a file without it says of no write that it changed the
/// lighting, and a version that does not know the key reads the rest.
/// A file of any other format does not load, and neither does one with an
/// entry that is not as described here.
public final class FilePendingSaves: PendingSaves {
  private static let format = 3
  /// The format before a write's backup was recorded: an entry of
  /// `pending` is the list of its reports.
  private static let formatWithoutBackups = 2
  /// The format before restores were recorded: `pending` alone.
  private static let formatWithoutRestores = 1
  /// The stages in the order they are written, with their names in the file.
  private static let stageNames: [(stage: WriteStage, name: String)] = [
    (.config, "config"), (.names, "names"),
  ]

  /// `{"format":3,"pending":{"01234-56789":{"backup":{"serial":"01234-56789",
  /// "stamp":"20261123T000000Z"},"reports":["config","names"]}},"restores":
  /// {"01234-56789":{"backupSerial":"01234-56789","crossUnitConfirmed":false,
  /// "stamp":"20261123T000000Z"}}}`
  private struct File: Codable {
    struct Entry: Codable {
      struct Backup: Codable {
        var serial: String
        var stamp: String
      }

      var reports: [String]
      /// The write that left the reports unsaved changed the lighting.
      /// Absent when it did not, and from a file written before the key.
      var lighting: Bool?
      /// Absent when no backup is named.
      var backup: Backup?
    }

    struct Restore: Codable {
      var backupSerial: String
      var stamp: String
      /// Read as `false` when the key is absent.
      var crossUnitConfirmed: Bool?
    }

    var format: Int
    var pending: [String: Entry]
    var restores: [String: Restore]
  }

  /// What every format has: which one it is.
  private struct Header: Decodable {
    var format: Int
  }

  /// A file of format 1 or 2.
  private struct EarlierFile: Decodable {
    var pending: [String: [String]]
    /// Absent from a file of format 1.
    var restores: [String: File.Restore]?
  }

  /// What is on record for one device as unsaved.
  private struct Unsaved {
    var reports: Set<WriteStage>
    var backup: BackupReference?
    var changedLighting = false
  }

  /// What the file records, by device serial.
  private struct Record {
    var pending: [String: Unsaved] = [:]
    var restores: [String: RestoreRecord] = [:]
  }

  private let file: URL
  /// A change reads the file and writes it back: one at a time.
  private let lock = Mutex(())

  public init(file: URL) {
    self.file = file
  }

  public func reports(for serial: String) -> Set<WriteStage> {
    lock.withLock { _ in
      // A file that does not load stays where it is until the next `record`
      // sets it aside. Until then nothing is known to be saved.
      guard let record = try? Self.load(file) else { return [.config, .names] }
      return record.pending[serial]?.reports ?? []
    }
  }

  public func backupBeforeUnsaved(for serial: String) -> BackupReference? {
    lock.withLock { _ in (try? Self.load(file))?.pending[serial]?.backup }
  }

  public func unsavedChangedLighting(for serial: String) -> Bool {
    lock.withLock { _ in (try? Self.load(file))?.pending[serial]?.changedLighting ?? false }
  }

  public func unfinishedRestore(for serial: String) -> RestoreRecord? {
    lock.withLock { _ in (try? Self.load(file))?.restores[serial] }
  }

  /// The file does not load, or cannot be told to be missing. Only a file
  /// known to be missing is nothing pending.
  public var isDamaged: Bool {
    lock.withLock { _ in (try? Self.load(file)) == nil }
  }

  /// A file that does not load is moved aside first, never overwritten.
  /// A backup whose serial or stamp is not in its printed form is refused
  /// as `.malformed`, and nothing is written.
  public func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, for serial: String
  ) throws(StoreError) {
    try record(reports, before: backup, changesLighting: false, for: serial)
  }

  public func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, changesLighting: Bool,
    for serial: String
  ) throws(StoreError) {
    if let backup, !backup.isWellFormed { throw .malformed("backup of \(backup.stamp)") }
    try change(serial) { record in
      guard !reports.isEmpty else {
        record.pending[serial] = nil
        return
      }
      // An entry that is there keeps what it names, also when that is
      // nothing, and what it says of the lighting once that was said.
      let named = record.pending[serial].map(\.backup) ?? backup
      // The lighting is in the settings: with the names alone unsaved,
      // nothing of it is.
      let lighting =
        reports.contains(.config)
        && (changesLighting || record.pending[serial]?.changedLighting == true)
      record.pending[serial] = Unsaved(reports: reports, backup: named, changedLighting: lighting)
    }
  }

  /// A file that does not load is moved aside first, never overwritten.
  /// A restore whose serial or stamp is not in its printed form is refused
  /// as `.malformed`, and nothing is written.
  public func recordRestore(
    _ restore: RestoreRecord?, for serial: String
  ) throws(StoreError) {
    if let restore, !restore.isWellFormed { throw .malformed("restore of \(restore.stamp)") }
    try change(serial) { record in
      record.restores[serial] = restore
    }
  }

  // MARK: - Private

  /// Reads the file, lets `body` change what it records, and writes it
  /// back whole, one change at a time. A file that does not load counts as
  /// recording nothing and is moved aside before the new one is written.
  private func change(
    _ serial: String, _ body: (inout Record) -> Void
  ) throws(StoreError) {
    guard SerialNumber.isPrinted(serial) else { throw .invalidSerial }
    try lock.withLock { _ throws(StoreError) in
      var record = Record()
      var isDamaged = false
      do {
        record = try Self.load(file)
      } catch {
        isDamaged = true
      }
      body(&record)

      let data: Data
      do {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        data = try encoder.encode(
          File(
            format: Self.format,
            pending: record.pending.mapValues { unsaved in
              File.Entry(
                reports: Self.stageNames.filter { unsaved.reports.contains($0.stage) }
                  .map(\.name),
                lighting: unsaved.changedLighting ? true : nil,
                backup: unsaved.backup.map { File.Entry.Backup(serial: $0.serial, stamp: $0.stamp) })
            },
            restores: record.restores.mapValues { restore in
              File.Restore(
                backupSerial: restore.backupSerial, stamp: restore.stamp,
                crossUnitConfirmed: restore.crossUnitConfirmed)
            }))
      } catch {
        throw .malformed(String(describing: error))
      }
      do {
        try FileManager.default.createDirectory(
          at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if isDamaged { try Self.setAside(file) }
        try data.write(to: file, options: .atomic)
      } catch {
        throw .io(error.localizedDescription)
      }
    }
  }

  /// What the file records; nothing when the file is known to be missing.
  /// A file that cannot be read for any other reason throws: a record that
  /// cannot be seen may hold anything.
  private static func load(_ file: URL) throws(StoreError) -> Record {
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch {
      if isNoSuchFile(error), isKnownMissing(file) { return Record() }
      throw .io(error.localizedDescription)
    }
    // Each format in its own shape: an entry of `pending` is a list of
    // reports up to format 2, and an object from format 3 on.
    var pending: [String: (reports: [String], backup: BackupReference?, lighting: Bool)] = [:]
    let restores: [String: File.Restore]
    do {
      switch try JSONDecoder().decode(Header.self, from: data).format {
      case formatWithoutRestores:
        // Whatever else it holds, a file of this format has no restores.
        pending = try JSONDecoder().decode(EarlierFile.self, from: data).pending
          .mapValues { ($0, nil, false) }
        restores = [:]
      case formatWithoutBackups:
        let decoded = try JSONDecoder().decode(EarlierFile.self, from: data)
        guard let recorded = decoded.restores else { throw StoreError.malformed("restores") }
        pending = decoded.pending.mapValues { ($0, nil, false) }
        restores = recorded
      case format:
        let decoded = try JSONDecoder().decode(File.self, from: data)
        pending = decoded.pending.mapValues { entry in
          (
            entry.reports,
            entry.backup.map { BackupReference(serial: $0.serial, stamp: $0.stamp) },
            entry.lighting ?? false
          )
        }
        restores = decoded.restores
      case let other:
        throw StoreError.malformed("format \(other)")
      }
    } catch let error as StoreError {
      throw error
    } catch {
      throw .malformed(String(describing: error))
    }
    var record = Record()
    for (serial, entry) in pending {
      guard SerialNumber.isPrinted(serial) else { throw .malformed("serial \(serial)") }
      var stages: Set<WriteStage> = []
      for name in entry.reports {
        guard let known = stageNames.first(where: { $0.name == name }) else {
          throw .malformed("part \(name)")
        }
        stages.insert(known.stage)
      }
      if let backup = entry.backup, !backup.isWellFormed {
        throw .malformed("backup of \(serial)")
      }
      if !stages.isEmpty {
        record.pending[serial] = Unsaved(
          reports: stages, backup: entry.backup,
          changedLighting: entry.lighting && stages.contains(.config))
      }
    }
    for (serial, entry) in restores {
      guard SerialNumber.isPrinted(serial) else { throw .malformed("serial \(serial)") }
      let restore = RestoreRecord(
        backupSerial: entry.backupSerial, stamp: entry.stamp,
        crossUnitConfirmed: entry.crossUnitConfirmed ?? false)
      guard restore.isWellFormed else { throw .malformed("restore of \(serial)") }
      record.restores[serial] = restore
    }
    return record
  }

  /// Whether "no such file" for `file` can be believed: its directory lists,
  /// or does not exist either, as before the first `record`. A directory
  /// that can be searched and not listed answers "no such file" as well,
  /// and so does not count.
  private static func isKnownMissing(_ file: URL) -> Bool {
    do {
      _ = try FileManager.default.contentsOfDirectory(
        atPath: file.deletingLastPathComponent().path)
      return true
    } catch {
      return isNoSuchFile(error)
    }
  }

  /// Whether `error` says that the path does not exist, and nothing else:
  /// not that it may not be read, nor that reading it failed.
  private static func isNoSuchFile(_ error: any Error) -> Bool {
    if let error = error as? CocoaError { return error.code == .fileReadNoSuchFile }
    if let error = error as? POSIXError { return error.code == .ENOENT }
    return false
  }

  /// Moves the file that did not load to `pending.damaged.json` beside it,
  /// or to the first free `pending.damaged-N.json`.
  private static func setAside(_ file: URL) throws {
    guard FileManager.default.fileExists(atPath: file.path) else { return }
    let directory = file.deletingLastPathComponent()
    let stem = file.deletingPathExtension().lastPathComponent
    let pathExtension = file.pathExtension
    func candidate(_ suffix: String) -> URL {
      directory.appendingPathComponent("\(stem).damaged\(suffix)")
        .appendingPathExtension(pathExtension)
    }
    var aside = candidate("")
    var number = 2
    while FileManager.default.fileExists(atPath: aside.path) {
      aside = candidate("-\(number)")
      number += 1
    }
    try FileManager.default.moveItem(at: file, to: aside)
  }
}

/// The record held in memory, for a test or a preview: it ends with the process.
public final class MemoryPendingSaves: PendingSaves {
  private let pending = Mutex<[String: Set<WriteStage>]>([:])
  private let backups = Mutex<[String: BackupReference]>([:])
  private let lighting = Mutex<Set<String>>([])
  private let restores = Mutex<[String: RestoreRecord]>([:])

  public init() {}

  public var isDamaged: Bool { false }

  public func reports(for serial: String) -> Set<WriteStage> {
    pending.withLock { $0[serial] ?? [] }
  }

  public func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, for serial: String
  ) {
    let isNew = pending.withLock { pending in
      let isNew = pending[serial] == nil
      pending[serial] = reports.isEmpty ? nil : reports
      return isNew
    }
    backups.withLock { backups in
      if reports.isEmpty {
        backups[serial] = nil
      } else if isNew {
        backups[serial] = backup
      }
    }
    if !reports.contains(.config) { lighting.withLock { _ = $0.remove(serial) } }
  }

  public func backupBeforeUnsaved(for serial: String) -> BackupReference? {
    backups.withLock { $0[serial] }
  }

  public func record(
    _ reports: Set<WriteStage>, before backup: BackupReference?, changesLighting: Bool,
    for serial: String
  ) {
    record(reports, before: backup, for: serial)
    lighting.withLock { lighting in
      if !reports.contains(.config) {
        lighting.remove(serial)
      } else if changesLighting {
        lighting.insert(serial)
      }
    }
  }

  public func unsavedChangedLighting(for serial: String) -> Bool {
    lighting.withLock { $0.contains(serial) }
  }

  /// As the protocol's, and it cannot fail here.
  public func record(_ reports: Set<WriteStage>, for serial: String) {
    record(reports, before: nil, for: serial)
  }

  public func unfinishedRestore(for serial: String) -> RestoreRecord? {
    restores.withLock { $0[serial] }
  }

  public func recordRestore(_ restore: RestoreRecord?, for serial: String) {
    restores.withLock { $0[serial] = restore }
  }
}
