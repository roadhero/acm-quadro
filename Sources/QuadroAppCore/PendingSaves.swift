import Foundation
import QuadroKit
import Synchronization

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

  /// When the backup was taken, as its stamp says; `nil` for a stamp that
  /// is not one.
  public var date: Date? {
    guard let date = try? Self.stampStyle.parse(stamp), date.formatted(Self.stampStyle) == stamp
    else { return nil }
    return date
  }

  /// Whether the record names the stored backup `backup`.
  public func names(_ backup: Backup) -> Bool {
    backup.serial == backupSerial && backup.stamp == stamp
  }

  /// Whether the serial is in printed form and the stamp is a stamp.
  var isWellFormed: Bool { SerialNumber.isPrinted(backupSerial) && date != nil }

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
  func record(_ reports: Set<WriteStage>, for serial: String) throws(StoreError)
  /// The restore recorded for `serial`; `nil` when none is, and while the
  /// record `isDamaged`: what it held cannot be named then.
  func unfinishedRestore(for serial: String) -> RestoreRecord?
  /// Replaces the restore recorded for `serial`; `nil` removes it. The
  /// entry is apart from the reports of `serial`: it stays when they are
  /// all saved, and `record(_:for:)` does not touch it.
  func recordRestore(_ restore: RestoreRecord?, for serial: String) throws(StoreError)
}

/// The record as one small JSON file, written whole each time.
///
/// The file is of format 2. A file of format 1, which had no restores, is
/// read as one with none; whatever is written is format 2. A file of any
/// other format does not load, and neither does one with an entry that is
/// not as described here.
public final class FilePendingSaves: PendingSaves {
  private static let format = 2
  /// The format before restores were recorded: `pending` alone.
  private static let formatWithoutRestores = 1
  /// The stages in the order they are written, with their names in the file.
  private static let stageNames: [(stage: WriteStage, name: String)] = [
    (.config, "config"), (.names, "names"),
  ]

  /// `{"format":2,"pending":{"09090-10101":["config","names"]},"restores":
  /// {"09090-10101":{"backupSerial":"09090-10101","crossUnitConfirmed":false,
  /// "stamp":"20261123T000000Z"}}}`
  private struct File: Codable {
    struct Restore: Codable {
      var backupSerial: String
      var stamp: String
      /// Read as `false` when the key is absent.
      var crossUnitConfirmed: Bool?
    }

    var format: Int
    var pending: [String: [String]]
    /// Absent from a file of format 1.
    var restores: [String: Restore]?
  }

  /// What the file records, by device serial.
  private struct Record {
    var pending: [String: Set<WriteStage>] = [:]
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
      return record.pending[serial] ?? []
    }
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
  public func record(_ reports: Set<WriteStage>, for serial: String) throws(StoreError) {
    try change(serial) { record in
      record.pending[serial] = reports.isEmpty ? nil : reports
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
            pending: record.pending.mapValues { stages in
              Self.stageNames.filter { stages.contains($0.stage) }.map(\.name)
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
    let decoded: File
    do {
      decoded = try JSONDecoder().decode(File.self, from: data)
    } catch {
      throw .malformed(String(describing: error))
    }
    // A file of the format before restores has none, whatever else it holds.
    let restores: [String: File.Restore]
    switch decoded.format {
    case formatWithoutRestores: restores = [:]
    case format:
      guard let recorded = decoded.restores else { throw .malformed("restores") }
      restores = recorded
    default: throw .malformed("format \(decoded.format)")
    }
    var record = Record()
    for (serial, names) in decoded.pending {
      guard SerialNumber.isPrinted(serial) else { throw .malformed("serial \(serial)") }
      var stages: Set<WriteStage> = []
      for name in names {
        guard let known = stageNames.first(where: { $0.name == name }) else {
          throw .malformed("report \(name)")
        }
        stages.insert(known.stage)
      }
      if !stages.isEmpty { record.pending[serial] = stages }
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
  private let restores = Mutex<[String: RestoreRecord]>([:])

  public init() {}

  public var isDamaged: Bool { false }

  public func reports(for serial: String) -> Set<WriteStage> {
    pending.withLock { $0[serial] ?? [] }
  }

  public func record(_ reports: Set<WriteStage>, for serial: String) {
    pending.withLock { $0[serial] = reports.isEmpty ? nil : reports }
  }

  public func unfinishedRestore(for serial: String) -> RestoreRecord? {
    restores.withLock { $0[serial] }
  }

  public func recordRestore(_ restore: RestoreRecord?, for serial: String) {
    restores.withLock { $0[serial] = restore }
  }
}
