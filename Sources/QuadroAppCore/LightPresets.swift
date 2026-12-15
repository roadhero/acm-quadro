import Foundation
import Observation
import QuadroKit

/// The whole lighting of a device, saved under a name to be applied to any
/// device: the bytes of the strip block and the eight zones as they lie in
/// a config report, and the eight zone names. How many LEDs a strip has is
/// not part of it.
public struct LightPreset: Equatable, Sendable, Identifiable {
  public static let zoneCount = Lighting.recordCount

  public let id: UUID
  public var name: String
  public var savedAt: Date
  /// `Lighting.byteCount` bytes.
  public var bytes: [UInt8]
  /// The names of zones 1 to 8.
  public var zoneNames: [String]

  public init(id: UUID, name: String, savedAt: Date, bytes: [UInt8], zoneNames: [String]) {
    self.id = id
    self.name = name
    self.savedAt = savedAt
    self.bytes = bytes
    self.zoneNames = zoneNames
  }

  /// The lighting the preset holds; `nil` when its bytes are not a
  /// lighting's.
  public var lighting: Lighting? { Lighting(bytes: bytes) }
}

/// The saved lighting presets: one `<uuid>.json` per preset in a directory
/// of their own, apart from the fan presets. Files are read and written on
/// the main actor: each is about a kilobyte.
@MainActor @Observable public final class LightPresetLibrary {
  private static let fileExtension = "json"

  /// The most characters a preset's name has.
  public nonisolated static let longestName = FanPresetLibrary.longestName

  private let directory: URL
  private let now: @Sendable () -> Date
  private let makeID: @Sendable () -> UUID

  /// The presets the app brings: listed first, never renamed or deleted,
  /// and in no file.
  public let builtIn: [LightPreset]
  /// The saved presets, ordered by name without regard to case.
  public private(set) var presets: [LightPreset] = []
  /// The `.json` files in the directory that are not a usable preset, left
  /// as they are; the directory itself when it exists but cannot be listed.
  public private(set) var damaged: [URL] = []

  /// Every preset as a list shows them: the built-in ones, then the saved.
  public var all: [LightPreset] { builtIn + presets }

  /// Loads `directory` at once; a missing directory is no presets.
  public init(
    directory: URL, now: @escaping @Sendable () -> Date,
    makeID: @escaping @Sendable () -> UUID = { UUID() },
    builtIn: [LightPreset] = FactoryLighting.presets
  ) {
    self.directory = directory
    self.now = now
    self.makeID = makeID
    self.builtIn = builtIn
    reload()
  }

  public func reload() {
    guard FileManager.default.fileExists(atPath: directory.path) else {
      presets = []
      damaged = []
      return
    }
    let names: [String]
    do {
      names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    } catch {
      presets = []
      damaged = [directory]
      return
    }
    var loaded: [LightPreset] = []
    var unusable: [URL] = []
    for name in names.sorted() {
      let url = directory.appendingPathComponent(name, isDirectory: false)
      guard url.pathExtension == Self.fileExtension else { continue }
      // A name from a file is held to what the library takes itself: no
      // longer than a name may be, and not the name of a preset the app
      // brings or of one read before it (by file name).
      if let preset = Self.load(url), preset.name.count <= Self.longestName,
        !(builtIn + loaded).contains(where: { $0.name.lowercased() == preset.name.lowercased() })
      {
        loaded.append(preset)
      } else {
        unusable.append(url)
      }
    }
    presets = Self.ordered(loaded)
    damaged = unusable
  }

  /// Saves the lighting and the zone names of `content` under `name`, as
  /// `FanPresetLibrary.storedName` gives it. The preset returned is what a
  /// reload gives: its time is cut to whole seconds.
  @discardableResult
  public func save(name: String, from content: DraftContent) throws(StoreError) -> LightPreset {
    guard let lighting = content.config.lighting else {
      throw .malformed("the settings have no lighting")
    }
    let name = try freeName(name, except: nil)
    let zoneNames = (0..<LightPreset.zoneCount).map {
      content.names.name(slot: NameTable.zoneSlot($0))
    }
    let file = LightPresetFile(
      name: name, savedAt: now(), bytes: lighting.bytes, zoneNames: zoneNames)
    let id = makeID()
    try write(file, id: id)
    let preset = try file.preset(id: id)
    presets = Self.ordered(presets + [preset])
    return preset
  }

  /// Renames a saved preset. A built-in one is not among them: `.notFound`.
  public func rename(_ preset: LightPreset, to name: String) throws(StoreError) {
    guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { throw .notFound }
    let name = try freeName(name, except: preset.id)
    var renamed = presets[index]
    renamed.name = name
    try write(
      LightPresetFile(
        name: name, savedAt: renamed.savedAt, bytes: renamed.bytes, zoneNames: renamed.zoneNames),
      id: renamed.id)
    var updated = presets
    updated[index] = renamed
    presets = Self.ordered(updated)
  }

  /// Deletes a saved preset. A built-in one is not among them: `.notFound`.
  public func delete(_ preset: LightPreset) throws(StoreError) {
    guard presets.contains(where: { $0.id == preset.id }) else { throw .notFound }
    let url = fileURL(preset.id)
    do {
      try FileManager.default.removeItem(at: url)
    } catch {
      // Already gone from disk is the state that was asked for.
      guard !FileManager.default.fileExists(atPath: url.path) else {
        throw .io(error.localizedDescription)
      }
    }
    presets.removeAll { $0.id == preset.id }
  }

  // MARK: - Private

  private func fileURL(_ id: UUID) -> URL {
    directory.appendingPathComponent(id.uuidString, isDirectory: false)
      .appendingPathExtension(Self.fileExtension)
  }

  /// `name` as it is stored, if it is not empty, not longer than a name
  /// may be, and no preset other than `except` has it, built-in or saved.
  private func freeName(_ name: String, except id: UUID?) throws(StoreError) -> String {
    let trimmed = FanPresetLibrary.storedName(name)
    guard !trimmed.isEmpty else { throw .nameEmpty }
    guard trimmed.count <= Self.longestName else { throw .nameTooLong }
    let key = trimmed.lowercased()
    guard !all.contains(where: { $0.id != id && $0.name.lowercased() == key }) else {
      throw .nameTaken(trimmed)
    }
    return trimmed
  }

  private func write(_ file: LightPresetFile, id: UUID) throws(StoreError) {
    let data: Data
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      data = try encoder.encode(file)
    } catch {
      throw .malformed(String(describing: error))
    }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try data.write(to: fileURL(id), options: .atomic)
    } catch {
      throw .io(error.localizedDescription)
    }
  }

  /// The preset in `url`, whose name must be its UUID; `nil` when the file
  /// is not a usable preset for any reason.
  private static func load(_ url: URL) -> LightPreset? {
    guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
      let data = try? Data(contentsOf: url),
      let file = try? JSONDecoder().decode(LightPresetFile.self, from: data)
    else { return nil }
    return try? file.preset(id: id)
  }

  private static func ordered(_ presets: [LightPreset]) -> [LightPreset] {
    presets.sorted {
      ($0.name.lowercased(), $0.name, $0.id.uuidString)
        < ($1.name.lowercased(), $1.name, $1.id.uuidString)
    }
  }
}

/// A lighting preset as it lies on disk.
private struct LightPresetFile: Codable {
  static let format = 1

  var format: Int
  /// What the file holds, so that no other kind of preset reads as one.
  var kind: String
  var name: String
  /// ISO 8601 in UTC, whole seconds: `2026-12-09T10:00:00Z`.
  var savedAt: String
  /// The lighting's bytes, base64.
  var lighting: Data
  var zoneNames: [String]

  static let kind = "lighting"

  init(name: String, savedAt: Date, bytes: [UInt8], zoneNames: [String]) {
    self.format = Self.format
    self.kind = Self.kind
    self.name = name
    self.savedAt = savedAt.formatted(.iso8601)
    self.lighting = Data(bytes)
    self.zoneNames = zoneNames
  }

  /// The preset this file holds, checked: format, kind, name, date, the
  /// count of the bytes and of the names.
  func preset(id: UUID) throws(StoreError) -> LightPreset {
    guard format == Self.format else { throw .malformed("format \(format)") }
    guard kind == Self.kind else { throw .malformed("kind \(kind)") }
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw .malformed("name")
    }
    guard let date = try? Date(savedAt, strategy: .iso8601) else {
      throw .malformed("savedAt \(savedAt)")
    }
    guard lighting.count == Lighting.byteCount else {
      throw .malformed("lighting has \(lighting.count) bytes, not \(Lighting.byteCount)")
    }
    guard zoneNames.count == LightPreset.zoneCount else {
      throw .malformed("zoneNames has \(zoneNames.count) names, not \(LightPreset.zoneCount)")
    }
    return LightPreset(
      id: id, name: name, savedAt: date, bytes: [UInt8](lighting), zoneNames: zoneNames)
  }
}
