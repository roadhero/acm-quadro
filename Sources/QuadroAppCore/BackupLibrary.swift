import Foundation
import Observation
import QuadroKit

/// What the user agrees to before a backup is written to a device: which
/// backup, onto which unit, and what is lost. Only `DeviceModel` makes one,
/// so a restore cannot be started without the question having been built
/// for that device.
public struct RestoreConfirmation: Equatable, Sendable {
  public let backup: Backup
  public let targetSerial: String
  public let targetFirmware: Int
  /// The pending draft of the target device is thrown away by the restore.
  public let discardsDraft: Bool

  /// The unit the backup was taken from.
  public var sourceSerial: String { backup.serial }
  public var isCrossUnit: Bool { sourceSerial != targetSerial }
  public var firmwareDiffers: Bool { backup.firmware != targetFirmware }

  init(backup: Backup, targetSerial: String, targetFirmware: Int, discardsDraft: Bool) {
    self.backup = backup
    self.targetSerial = targetSerial
    self.targetFirmware = targetFirmware
    self.discardsDraft = discardsDraft
  }
}

public enum BackupImportError: Error, Equatable, Sendable {
  /// Neither XML, a 961-byte config, nor a backup folder.
  case unrecognised
  /// A bare config with no device selected to take names from.
  case namesRequired
  /// A report or file that cannot be used, or a store failure, described.
  case invalid(String)
  /// The store holds this backup: the same unit, second, firmware and
  /// reports.
  case alreadyImported(id: String)
  /// The store holds another backup of the same unit and second, `id`:
  /// its firmware, settings or names are not the file's. A backup is
  /// named by its unit and second, so the file's cannot be stored beside
  /// it.
  case sameSecond(id: String)
}

/// Where a bare config gets what it lacks: the selected device.
public struct RawImportContext: Sendable {
  public var serial: String
  public var firmware: Int
  public var names: NameTable

  public init(serial: String, firmware: Int, names: NameTable) {
    self.serial = serial
    self.firmware = firmware
    self.names = names
  }
}

extension Backup {
  /// Whether the serial, the firmware and the names of this backup are not
  /// its file's own: it was imported from a bare config report, which
  /// carries none of them, and was given those of the device selected at
  /// the import (`RawImportContext`). Nothing says which unit the config
  /// was read from. The store keeps this with the backup (`origin`), so it
  /// holds after a relaunch as well.
  public var identityIsOfTheImportingDevice: Bool { origin == .rawFile }
}

/// The stored backups of every device. It lists, imports and deletes;
/// writing one to a device is `DeviceModel`'s job.
@MainActor @Observable public final class BackupLibrary {
  /// Newest first, every serial.
  public private(set) var backups: [Backup] = []
  /// Stored entries that do not load as a backup.
  public private(set) var damaged: [URL] = []
  /// Why the last `refresh()` could not read the store; `nil` after one that did.
  public private(set) var lastError: String?

  private let environment: AppEnvironment
  /// Who is told of a backup this library deleted, each under the number
  /// it was given.
  @ObservationIgnored private var deletionListeners: [Int: @MainActor (Backup) -> Void] = [:]
  @ObservationIgnored private var listenersGiven = 0
  private var refreshesStarted = 0
  private var refreshApplied = 0

  public init(environment: AppEnvironment) {
    self.environment = environment
  }

  /// Reads the store again. When it cannot be read, the list stays as it
  /// was and `lastError` says why.
  public func refresh() async {
    refreshesStarted += 1
    let started = refreshesStarted
    let result = await Self.readStore(environment)
    // Overlapping refreshes can finish out of order; an older reading never
    // replaces a newer one.
    guard started > refreshApplied else { return }
    refreshApplied = started
    switch result {
    case .success(let contents):
      backups = contents.backups
      damaged = contents.damaged
      lastError = nil
    case .failure(let failure):
      lastError = failure.description
    }
  }

  public func backups(for serial: String) -> [Backup] {
    backups.filter { $0.serial == serial }
  }

  /// Where the backup lies on disk; `nil` when the store has no files.
  public func fileURL(for backup: Backup) -> URL? {
    environment.backupURL(backup)
  }

  /// Copies a backup into the store. What `url` holds is decided by its
  /// content: an aquasuite XML export, a folder in the store's own layout,
  /// or a bare 961-byte config, which takes names, serial and firmware from
  /// `context`. Nothing at `url` is changed. The backup's `origin` says
  /// which of the three it was, whatever origin an imported folder records.
  ///
  /// A backup the store already holds throws `.alreadyImported`. Another
  /// backup of the same unit and second, one that differs in its firmware,
  /// settings or names, throws `.sameSecond` and is not stored.
  ///
  /// A bare config carries no date and is stamped with the time of the
  /// import, so the same file imported later would be stored again. It is
  /// not: when a raw file with the same config and names is stored for the
  /// same serial, this throws `.alreadyImported` with that backup's id.
  @discardableResult
  public func importFile(
    at url: URL, context: RawImportContext?
  ) async throws(BackupImportError) -> Backup {
    let backup: Backup
    do {
      backup = try await Self.importBackup(at: url, context: context, environment: environment)
    } catch .alreadyImported(let id) {
      // It is in the store, so the list should show it.
      await refresh()
      throw .alreadyImported(id: id)
    } catch .sameSecond(let id) {
      // The other backup is in the store, and is said to be in the list.
      await refresh()
      throw .sameSecond(id: id)
    }
    await refresh()
    return backup
  }

  /// Has `body` called with every backup that `delete(_:)` removes from
  /// the store, for whoever holds a backup it read earlier. A backup that
  /// goes from the store any other way is told to nobody.
  /// Returns the number to stop it with (`stopTelling`).
  @discardableResult
  public func whenDeleted(_ body: @escaping @MainActor (Backup) -> Void) -> Int {
    listenersGiven += 1
    deletionListeners[listenersGiven] = body
    return listenersGiven
  }

  /// Ends what `whenDeleted` began: whoever listened is gone. A number
  /// that is not listening any more is no error.
  public func stopTelling(_ listener: Int) {
    deletionListeners[listener] = nil
  }

  /// How many are told of a deletion.
  var deletionListenerCount: Int { deletionListeners.count }

  public func delete(_ backup: Backup) async throws(BackupImportError) {
    let failure = await Self.remove(backup, from: environment.backups)
    if failure == nil {
      // In the order they began to listen.
      for listener in deletionListeners.keys.sorted() { deletionListeners[listener]?(backup) }
    }
    // Also after a failure: a backup that could not be found means the
    // list is out of date.
    await refresh()
    if let failure { throw failure }
  }
}

// MARK: - Store access, off the main actor

extension BackupLibrary {
  fileprivate struct StoreContents: Sendable {
    var backups: [Backup]
    var damaged: [URL]
  }

  fileprivate struct StoreFailure: Error {
    var description: String
  }

  @concurrent nonisolated fileprivate static func readStore(
    _ environment: AppEnvironment
  ) async -> Result<StoreContents, StoreFailure> {
    do {
      return .success(
        StoreContents(
          backups: try environment.backups.listAll(), damaged: try environment.damagedBackups()))
    } catch {
      return .failure(StoreFailure(description: BackupFailure.describe(error)))
    }
  }

  @concurrent nonisolated fileprivate static func importBackup(
    at url: URL, context: RawImportContext?, environment: AppEnvironment
  ) async throws(BackupImportError) -> Backup {
    let backup = try BackupFile.read(url, context: context, now: environment.now)
    do {
      if backup.origin == .rawFile,
        let stored = try environment.backups.list(serial: backup.serial).first(where: {
          $0.origin == .rawFile && $0.config == backup.config && $0.names == backup.names
        })
      {
        throw BackupImportError.alreadyImported(id: stored.id)
      }
      try environment.backups.save(backup)
    } catch BackupError.alreadyExists(let id) {
      // The store names a backup by its unit and second. What it holds
      // under that name is the file's backup only when it holds the same.
      // A store that cannot be read has not said which it is.
      let held: [Backup]
      do {
        held = try environment.backups.list(serial: backup.serial)
      } catch {
        throw .invalid(BackupFailure.describe(error))
      }
      if let stored = held.first(where: { $0.id == id }), stored != backup {
        throw .sameSecond(id: id)
      }
      throw .alreadyImported(id: id)
    } catch let error as BackupImportError {
      throw error
    } catch {
      throw .invalid(BackupFailure.describe(error))
    }
    return backup
  }

  @concurrent nonisolated fileprivate static func remove(
    _ backup: Backup, from store: any BackupStore
  ) async -> BackupImportError? {
    do {
      try store.delete(backup)
      return nil
    } catch {
      return .invalid(BackupFailure.describe(error))
    }
  }
}

// MARK: - Reading what is being imported

/// Turns a file or folder chosen by the user into a backup. Read-only.
private enum BackupFile {
  private static let configFile = "config.bin"
  private static let namesFile = "names.bin"
  private static let infoFile = "info.json"
  private static let folderFormat = 1
  private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
  private static let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]

  /// `info.json` as `FileBackupStore` writes it.
  private struct Info: Decodable {
    var serial: String
    var firmware: Int
    var date: String
    var format: Int
  }

  /// The backup at `url`, with the origin of what `url` was recognised as.
  static func read(
    _ url: URL, context: RawImportContext?, now: @Sendable () -> Date
  ) throws(BackupImportError) -> Backup {
    let (origin, found) = try recognise(url, context: context, now: now)
    var backup = found
    backup.origin = origin
    return backup
  }

  private static func recognise(
    _ url: URL, context: RawImportContext?, now: @Sendable () -> Date
  ) throws(BackupImportError) -> (origin: BackupOrigin, backup: Backup) {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
      throw .invalid("cannot read \(url.lastPathComponent)")
    }
    if isDirectory.boolValue {
      return (.importedBackup, try readFolder(url))
    }

    let data = try contents(of: url)
    if startsLikeXML(data) {
      return (.windowsExport, try validated { try BackupImport.aquasuiteXML(data) })
    }
    guard data.count == ConfigBlob.size else {
      throw .unrecognised
    }
    guard let context else {
      throw .namesRequired
    }
    let backup = try validated {
      try BackupImport.raw(
        config: [UInt8](data), names: context.names.bytes, serial: context.serial,
        firmware: context.firmware, date: now())
    }
    return (.rawFile, backup)
  }

  /// A folder as `FileBackupStore` lays one backup out, wherever it lies
  /// and whatever it is called.
  private static func readFolder(_ folder: URL) throws(BackupImportError) -> Backup {
    let files = [configFile, namesFile, infoFile].map { folder.appendingPathComponent($0) }
    guard files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
      throw .unrecognised
    }
    let config = try contents(of: files[0])
    let names = try contents(of: files[1])
    let infoData = try contents(of: files[2])

    let info: Info
    do {
      info = try JSONDecoder().decode(Info.self, from: infoData)
    } catch {
      throw .invalid("\(infoFile) is not a backup description")
    }
    guard info.format == folderFormat else {
      throw .invalid("backup format \(info.format) is not supported")
    }
    guard let date = try? Date(info.date, strategy: .iso8601) else {
      throw .invalid("\(infoFile) has no usable date")
    }
    return try validated {
      try BackupImport.raw(
        config: [UInt8](config), names: [UInt8](names), serial: info.serial,
        firmware: info.firmware, date: date)
    }
  }

  private static func contents(of file: URL) throws(BackupImportError) -> Data {
    do {
      return try Data(contentsOf: file)
    } catch {
      throw .invalid("cannot read \(file.lastPathComponent)")
    }
  }

  /// Whether the first byte after an optional byte order mark and
  /// whitespace is `<`. An aquasuite XML export begins with the mark.
  private static func startsLikeXML(_ data: Data) -> Bool {
    var bytes = data[...]
    if bytes.starts(with: byteOrderMark) {
      bytes = bytes.dropFirst(byteOrderMark.count)
    }
    return bytes.first { !whitespace.contains($0) } == UInt8(ascii: "<")
  }

  /// Runs a kit import, turning what it throws into `.invalid`.
  private static func validated(
    _ make: () throws -> Backup
  ) throws(BackupImportError) -> Backup {
    do {
      return try make()
    } catch {
      throw .invalid(BackupFailure.describe(error))
    }
  }
}

/// What the kit and a store throw, in words a person can read: a clause
/// that stands after "Not imported: " or "The backup was not deleted: ",
/// so it has no colon of its own, or what the system says of its error.
private enum BackupFailure {
  static func describe(_ error: any Error) -> String {
    switch error {
    case let error as ReportError: describe(error)
    case let error as BackupError: describe(error)
    default: FailureReason.describe(error)
    }
  }

  private static func describe(_ error: ReportError) -> String {
    switch error {
    case .wrongLength(let expected, let actual):
      "the backup is the wrong size (\(actual) bytes, not \(expected))"
    case .wrongReportID(let expected, let actual):
      "the backup is of the wrong kind (ID \(actual), not \(expected))"
    case .badChecksum:
      "the backup is damaged (checksum mismatch)"
    case .unknownStructure:
      "the backup is in a format this app does not know"
    }
  }

  private static func describe(_ error: BackupError) -> String {
    switch error {
    case .alreadyExists(let id): "a backup \(id) is saved already"
    case .notFound(let id): "no backup \(id) is saved"
    // The payload names an entry of an export, or is the path of a stored
    // backup: its last two parts name the device and the backup, and the
    // rest is where the person keeps their files.
    case .malformed(let what):
      what.hasPrefix("/")
        ? "the saved backup "
          + URL(fileURLWithPath: what).pathComponents.suffix(2).joined(separator: "/")
          + " cannot be read"
        : "its \(what) is missing or not usable"
    }
  }
}
