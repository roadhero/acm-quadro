import Foundation
import Synchronization

public enum BackupError: Error, Equatable {
  case alreadyExists(id: String)
  case notFound(id: String)
  /// The payload names what could not be used: a field, or the path of a stored backup.
  case malformed(String)
}

/// How a backup came into the store.
public enum BackupOrigin: String, Codable, Sendable {
  /// Taken by a session before it wrote to the device.
  case automatic
  /// A folder in the store's own layout, imported.
  case importedBackup
  /// An aquasuite XML export, imported.
  case windowsExport
  /// A bare config report, imported with the names of the selected device.
  case rawFile
}

/// The config and name table of one device at one moment.
///
/// Two backups are equal when they hold the same reports of the same device
/// at the same time and firmware. `origin` does not count: it says how the
/// backup got into the store, not what it is. So a backup whose origin alone
/// changed is equal to what it was: whoever compares backups to find out
/// whether to show them again does not see that change, and has to compare
/// `origin` as well.
public struct Backup: Equatable, Sendable, Identifiable {
  /// `"<serial>/<stamp>"`.
  public let id: String
  public let serial: String
  /// Whole seconds: the stamp, and so the identity, has no finer resolution.
  /// For a backup a session took it is the time of the write, or up to 59
  /// seconds later when backups of other settings had the stamps before it.
  public let date: Date
  /// `date` as `yyyyMMdd'T'HHmmss'Z'` in UTC.
  public let stamp: String
  public var firmware: Int
  public var config: ConfigBlob
  public var names: NameTable
  /// `nil` for a backup stored before origins were recorded, and for one
  /// that was given none.
  public var origin: BackupOrigin?

  public init(
    serial: String, date: Date, firmware: Int, config: ConfigBlob, names: NameTable,
    origin: BackupOrigin? = nil
  ) {
    let wholeSeconds = Date(
      timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down))
    self.serial = serial
    self.date = wholeSeconds
    self.stamp = wholeSeconds.formatted(Self.stampStyle)
    self.id = "\(serial)/\(stamp)"
    self.firmware = firmware
    self.config = config
    self.names = names
    self.origin = origin
  }

  public static func == (a: Backup, b: Backup) -> Bool {
    a.id == b.id && a.serial == b.serial && a.date == b.date && a.stamp == b.stamp
      && a.firmware == b.firmware && a.config == b.config && a.names == b.names
  }

  private static let stampStyle = Date.ISO8601FormatStyle(
    dateSeparator: .omitted,
    dateTimeSeparator: .standard,
    timeSeparator: .omitted,
    timeZoneSeparator: .omitted,
    includingFractionalSeconds: false,
    timeZone: .gmt
  )

  /// A serial reaches this code from a device or a file and is used as a
  /// directory name, so only the exact printed form `NNNNN-NNNNN` is accepted.
  internal static func validate(serial: String) throws(BackupError) {
    let characters = Array(serial.utf8)
    let separator = 5
    guard characters.count == 11,
      characters.indices.allSatisfy({ index in
        index == separator
          ? characters[index] == UInt8(ascii: "-")
          : (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(characters[index])
      })
    else {
      throw .malformed("serial")
    }
  }

  /// Newest first; backups of the same second are ordered by serial.
  internal static func newestFirst(_ a: Backup, _ b: Backup) -> Bool {
    a.date != b.date ? a.date > b.date : a.serial < b.serial
  }
}

public protocol BackupStore: Sendable {
  /// Throws `BackupError.alreadyExists` rather than replace a backup.
  func save(_ backup: Backup) throws
  /// The backups of one device, newest first.
  func list(serial: String) throws -> [Backup]
  /// The backups of every device, newest first.
  func listAll() throws -> [Backup]
  /// Throws `BackupError.notFound` if the backup is not in the store.
  func delete(_ backup: Backup) throws
}

/// Backups as files: `<directory>/<serial>/<stamp>/` holding `config.bin`,
/// `names.bin` and `info.json`.
public struct FileBackupStore: BackupStore {
  private static let configFile = "config.bin"
  private static let namesFile = "names.bin"
  private static let infoFile = "info.json"
  private static let format = 1

  private struct Info: Codable {
    var serial: String
    var firmware: Int
    var date: String
    var format: Int
    /// A `BackupOrigin`. Left out for a backup without one, and absent from
    /// every backup stored before origins were recorded. Kept as text, so a
    /// value this version does not know costs the origin, not the backup.
    var origin: String?

    init(serial: String, firmware: Int, date: String, format: Int, origin: String?) {
      self.serial = serial
      self.firmware = firmware
      self.date = date
      self.format = format
      self.origin = origin
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      serial = try container.decode(String.self, forKey: .serial)
      firmware = try container.decode(Int.self, forKey: .firmware)
      date = try container.decode(String.self, forKey: .date)
      format = try container.decode(Int.self, forKey: .format)
      // Nor does a value that is not text: the reports are what a backup
      // is kept for.
      origin = (try? container.decodeIfPresent(String.self, forKey: .origin)) ?? nil
    }
  }

  /// What a walk through stored backups found: the ones that load, and the
  /// entries that are not a usable backup.
  private struct Scan {
    var backups: [Backup] = []
    var damaged: [URL] = []
  }

  private let directory: URL

  public init(directory: URL) {
    self.directory = directory
  }

  public func save(_ backup: Backup) throws {
    try Backup.validate(serial: backup.serial)
    let files = FileManager.default
    let serialDirectory = self.serialDirectory(backup.serial)
    let destination = serialDirectory.appendingPathComponent(backup.stamp, isDirectory: true)
    guard !files.fileExists(atPath: destination.path) else {
      throw BackupError.alreadyExists(id: backup.id)
    }

    // The backup is written next to its destination and renamed into place,
    // so a crash leaves either a complete backup or a hidden directory that
    // listing ignores.
    let staging = serialDirectory.appendingPathComponent(
      ".\(backup.stamp).\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: staging, withIntermediateDirectories: true)
    do {
      let info = Info(
        serial: backup.serial,
        firmware: backup.firmware,
        date: backup.date.formatted(.iso8601),
        format: Self.format,
        origin: backup.origin?.rawValue
      )
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try Data(backup.config.bytes).write(to: staging.appendingPathComponent(Self.configFile))
      try Data(backup.names.bytes).write(to: staging.appendingPathComponent(Self.namesFile))
      try encoder.encode(info).write(to: staging.appendingPathComponent(Self.infoFile))
      try files.moveItem(at: staging, to: destination)
    } catch {
      try? files.removeItem(at: staging)
      // Another writer may have created the same stamp since the check above.
      if files.fileExists(atPath: destination.path) {
        throw BackupError.alreadyExists(id: backup.id)
      }
      throw error
    }
  }

  /// The backups of one device that load, newest first. A damaged one is
  /// left out and reported by `damagedEntries()`.
  public func list(serial: String) throws -> [Backup] {
    try Backup.validate(serial: serial)
    return try scan(serial: serial).backups.sorted(by: Backup.newestFirst)
  }

  /// The backups of every device that load, newest first. Damaged ones are
  /// left out and reported by `damagedEntries()`.
  public func listAll() throws -> [Backup] {
    try scanAll().backups.sorted(by: Backup.newestFirst)
  }

  /// The stored backups that do not load, and any other visible entry that
  /// is not a backup, sorted by path. `list` and `listAll` skip these.
  public func damagedEntries() throws -> [URL] {
    try scanAll().damaged.sorted { $0.path < $1.path }
  }

  public func delete(_ backup: Backup) throws {
    try Backup.validate(serial: backup.serial)
    let stampDirectory = serialDirectory(backup.serial)
      .appendingPathComponent(backup.stamp, isDirectory: true)
    guard FileManager.default.fileExists(atPath: stampDirectory.path) else {
      throw BackupError.notFound(id: backup.id)
    }
    try FileManager.default.removeItem(at: stampDirectory)
  }

  private func serialDirectory(_ serial: String) -> URL {
    directory.appendingPathComponent(serial, isDirectory: true)
  }

  private func scanAll() throws -> Scan {
    var all = Scan()
    for entry in try entries(of: directory) {
      let url = directory.appendingPathComponent(entry)
      var isDirectory: ObjCBool = false
      guard (try? Backup.validate(serial: entry)) != nil,
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
        isDirectory.boolValue
      else {
        all.damaged.append(url)
        continue
      }
      let found = try scan(serial: entry)
      all.backups += found.backups
      all.damaged += found.damaged
    }
    return all
  }

  /// `serial` must already be validated.
  private func scan(serial: String) throws -> Scan {
    let serialDirectory = self.serialDirectory(serial)
    var found = Scan()
    for stamp in try entries(of: serialDirectory) {
      let stampDirectory = serialDirectory.appendingPathComponent(stamp, isDirectory: true)
      do {
        found.backups.append(try load(stampDirectory, serial: serial))
      } catch is BackupError {
        // `load` reports anything it cannot use as `.malformed`.
        found.damaged.append(stampDirectory)
      }
    }
    return found
  }

  /// The visible entries of `directory`; none if it does not exist. Hidden
  /// entries are staging directories of interrupted saves and Finder metadata.
  private func entries(of directory: URL) throws -> [String] {
    guard FileManager.default.fileExists(atPath: directory.path) else {
      return []
    }
    return try FileManager.default.contentsOfDirectory(atPath: directory.path)
      .filter { !$0.hasPrefix(".") }
  }

  private func load(_ stampDirectory: URL, serial: String) throws -> Backup {
    let backup: Backup
    do {
      let info = try JSONDecoder().decode(
        Info.self, from: Data(contentsOf: stampDirectory.appendingPathComponent(Self.infoFile)))
      guard info.format == Self.format, info.serial == serial else {
        throw BackupError.malformed(stampDirectory.path)
      }
      backup = Backup(
        serial: info.serial,
        date: try Date(info.date, strategy: .iso8601),
        firmware: info.firmware,
        config: try ConfigBlob(
          validating: [UInt8](
            Data(contentsOf: stampDirectory.appendingPathComponent(Self.configFile)))),
        names: try NameTable(
          validating: [UInt8](
            Data(contentsOf: stampDirectory.appendingPathComponent(Self.namesFile)))),
        origin: info.origin.flatMap(BackupOrigin.init(rawValue:))
      )
    } catch {
      // Whatever is wrong with it (a missing file, bad JSON, a failed
      // checksum), the caller needs to know which backup it was.
      throw BackupError.malformed(stampDirectory.path)
    }
    guard backup.stamp == stampDirectory.lastPathComponent else {
      throw BackupError.malformed(stampDirectory.path)
    }
    return backup
  }
}

/// Backups held in memory, for a test and for the app on a simulator.
public final class MemoryBackupStore: BackupStore {
  private let backups = Mutex<[Backup]>([])

  public init() {}

  public func save(_ backup: Backup) throws {
    try Backup.validate(serial: backup.serial)
    try backups.withLock { backups throws(BackupError) in
      guard !backups.contains(where: { $0.id == backup.id }) else {
        throw .alreadyExists(id: backup.id)
      }
      backups.append(backup)
    }
  }

  public func list(serial: String) throws -> [Backup] {
    try Backup.validate(serial: serial)
    return try listAll().filter { $0.serial == serial }
  }

  public func listAll() throws -> [Backup] {
    backups.withLock { $0 }.sorted(by: Backup.newestFirst)
  }

  public func delete(_ backup: Backup) throws {
    try Backup.validate(serial: backup.serial)
    try backups.withLock { backups throws(BackupError) in
      guard let index = backups.firstIndex(where: { $0.id == backup.id }) else {
        throw .notFound(id: backup.id)
      }
      backups.remove(at: index)
    }
  }
}

public enum BackupImport {
  /// The `settings` item is report 0x03 followed by zero padding up to this size.
  private static let settingsSize = 1013
  private static let deviceType = "quadro"

  /// Reads a backup exported by aquasuite. Its `Hash` is not checked (the
  /// algorithm is unknown); the checksums of the two reports are.
  ///
  /// Throws `BackupError.malformed` naming the element that is missing or
  /// unusable, or the `ReportError` of a report that fails validation.
  public static func aquasuiteXML(_ data: Data) throws -> Backup {
    let collector = ElementCollector()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.delegate = collector
    guard parser.parse() else {
      throw BackupError.malformed("xml")
    }

    guard try collector.field("DeviceType") == deviceType else {
      throw BackupError.malformed("DeviceType")
    }
    let serial = try collector.field("DeviceSerial")
    do {
      try Backup.validate(serial: serial)
    } catch {
      throw BackupError.malformed("DeviceSerial")
    }
    // The firmware is a 16-bit field of the status report.
    guard let firmware = Int(try collector.field("Software")), (0...65535).contains(firmware)
    else {
      throw BackupError.malformed("Software")
    }
    let date = try parseTime(try collector.field("Time"))

    let settings = try collector.item("settings")
    guard settings.count == settingsSize,
      settings[ConfigBlob.size...].allSatisfy({ $0 == 0 })
    else {
      throw BackupError.malformed("settings")
    }
    return Backup(
      serial: serial,
      date: date,
      firmware: firmware,
      config: try ConfigBlob(validating: Array(settings[..<ConfigBlob.size])),
      names: try NameTable(validating: try collector.item("flash"))
    )
  }

  /// A backup from reports read by other means, such as files read earlier.
  ///
  /// Throws the `ReportError` of a report that fails validation, or
  /// `BackupError.malformed` for a serial that is not `NNNNN-NNNNN`.
  public static func raw(
    config: [UInt8], names: [UInt8], serial: String, firmware: Int, date: Date
  ) throws -> Backup {
    try Backup.validate(serial: serial)
    return Backup(
      serial: serial,
      date: date,
      firmware: firmware,
      config: try ConfigBlob(validating: config),
      names: try NameTable(validating: names)
    )
  }

  /// An aquasuite XML export holds .NET round-trip times: UTC with up to
  /// seven fractional digits, which are dropped here.
  private static func parseTime(_ text: String) throws(BackupError) -> Date {
    guard text.hasSuffix("Z") else {
      throw .malformed("Time")
    }
    let parts = text.dropLast().split(separator: ".", omittingEmptySubsequences: false)
    let hasValidFraction =
      parts.count == 1
      || (parts.count == 2 && !parts[1].isEmpty
        && parts[1].utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) })
    guard hasValidFraction, let date = try? Date("\(parts[0])Z", strategy: .iso8601) else {
      throw .malformed("Time")
    }
    return date
  }
}

/// Gathers the text of the elements a backup is read from. Elements are
/// matched by their full path, so the `Data` list and an item's `Data`
/// payload cannot be confused.
private final class ElementCollector: NSObject, XMLParserDelegate {
  private static let root = "DeviceBackup"
  private static let itemPath = "DeviceBackup/Data/DeviceDataItem"

  private var path: [String] = []
  private var text = ""
  private var fields: [String: [String]] = [:]
  private var currentItem: [String: String] = [:]
  private var items: [[String: String]] = []

  /// The text of the one `name` element directly below the root.
  func field(_ name: String) throws(BackupError) -> String {
    guard let values = fields["\(Self.root)/\(name)"], values.count == 1 else {
      throw .malformed(name)
    }
    return values[0].trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The decoded bytes of the one data item called `name`.
  func item(_ name: String) throws(BackupError) -> [UInt8] {
    let matching = items.filter {
      $0["Name"]?.trimmingCharacters(in: .whitespacesAndNewlines) == name
    }
    guard matching.count == 1, let encoded = matching[0]["Data"],
      let decoded = Data(base64Encoded: String(encoded.filter { !$0.isWhitespace }))
    else {
      throw .malformed(name)
    }
    return [UInt8](decoded)
  }

  func parser(
    _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]
  ) {
    path.append(elementName)
    text = ""
    if path.joined(separator: "/") == Self.itemPath {
      currentItem = [:]
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    text += string
  }

  func parser(
    _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    let joined = path.joined(separator: "/")
    if joined == Self.itemPath {
      items.append(currentItem)
    } else if path.dropLast().joined(separator: "/") == Self.itemPath {
      currentItem[elementName] = text
    } else {
      fields[joined, default: []].append(text)
    }
    path.removeLast()
    text = ""
  }
}
