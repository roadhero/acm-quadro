import Foundation
import Observation
import QuadroKit

/// One fan's setup and controller, saved under a name to be applied to any
/// fan of any device. The fan's device name is not part of it.
public struct FanPreset: Equatable, Sendable, Identifiable {
  public let id: UUID
  public var name: String
  public var savedAt: Date
  public var channel: FanChannel

  public init(id: UUID, name: String, savedAt: Date, channel: FanChannel) {
    self.id = id
    self.name = name
    self.savedAt = savedAt
    self.channel = channel
  }
}

/// The saved fan presets: one `<uuid>.json` per preset in one directory.
/// Files are read and written on the main actor: each is under a kilobyte.
@MainActor @Observable public final class FanPresetLibrary {
  private static let fileExtension = "json"

  /// The most characters a preset's name has.
  public nonisolated static let longestName = 64

  /// `name` as it is stored: on one line, a line break being a space, and
  /// without the white space around it.
  public nonisolated static func storedName(_ name: String) -> String {
    String(name.map { $0.isNewline ? " " : $0 }).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private let directory: URL
  private let now: @Sendable () -> Date
  private let makeID: @Sendable () -> UUID

  /// Ordered by name without regard to case.
  public private(set) var presets: [FanPreset] = []
  /// The `.json` files in the directory that are not a usable preset, left
  /// as they are; the directory itself when it exists but cannot be listed.
  public private(set) var damaged: [URL] = []

  /// Loads `directory` at once; a missing directory is no presets.
  public init(
    directory: URL, now: @escaping @Sendable () -> Date,
    makeID: @escaping @Sendable () -> UUID = { UUID() }
  ) {
    self.directory = directory
    self.now = now
    self.makeID = makeID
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
    var loaded: [FanPreset] = []
    var unusable: [URL] = []
    for name in names.sorted() {
      let url = directory.appendingPathComponent(name, isDirectory: false)
      guard url.pathExtension == Self.fileExtension else { continue }
      if let preset = Self.load(url) {
        loaded.append(preset)
      } else {
        unusable.append(url)
      }
    }
    presets = Self.ordered(loaded)
    damaged = unusable
  }

  /// Saves `channel` under `name`, as `storedName` gives it. The preset returned is what a
  /// reload gives: its time is cut to whole seconds, and a mode or source
  /// is the one its raw value names.
  @discardableResult
  public func save(name: String, channel: FanChannel) throws(StoreError) -> FanPreset {
    let name = try freeName(name, except: nil)
    let file = try PresetFile(name: name, savedAt: now(), channel: channel)
    let id = makeID()
    try write(file, id: id)
    let preset = try file.preset(id: id)
    presets = Self.ordered(presets + [preset])
    return preset
  }

  public func rename(_ preset: FanPreset, to name: String) throws(StoreError) {
    guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { throw .notFound }
    let name = try freeName(name, except: preset.id)
    var renamed = presets[index]
    renamed.name = name
    try write(
      try PresetFile(name: name, savedAt: renamed.savedAt, channel: renamed.channel),
      id: renamed.id)
    var updated = presets
    updated[index] = renamed
    presets = Self.ordered(updated)
  }

  public func delete(_ preset: FanPreset) throws(StoreError) {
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
  /// may be, and no preset other than `except` has it.
  private func freeName(_ name: String, except id: UUID?) throws(StoreError) -> String {
    let trimmed = Self.storedName(name)
    guard !trimmed.isEmpty else { throw .nameEmpty }
    guard trimmed.count <= Self.longestName else { throw .nameTooLong }
    let key = trimmed.lowercased()
    guard !presets.contains(where: { $0.id != id && $0.name.lowercased() == key }) else {
      throw .nameTaken(trimmed)
    }
    return trimmed
  }

  private func write(_ file: PresetFile, id: UUID) throws(StoreError) {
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
  private static func load(_ url: URL) -> FanPreset? {
    guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
      let data = try? Data(contentsOf: url),
      let file = try? JSONDecoder().decode(PresetFile.self, from: data)
    else { return nil }
    return try? file.preset(id: id)
  }

  private static func ordered(_ presets: [FanPreset]) -> [FanPreset] {
    presets.sorted {
      ($0.name.lowercased(), $0.name, $0.id.uuidString)
        < ($1.name.lowercased(), $1.name, $1.id.uuidString)
    }
  }
}

/// A preset as it lies on disk. Every number is a raw device integer in the
/// width of its field, so a value that does not fit fails to decode.
private struct PresetFile: Codable {
  static let format = 1
  static let curvePoints = 16

  struct Setup: Codable {
    var holdMinPower: Bool
    var startBoost: Bool
    var minPower: UInt16
    var maxPower: UInt16
    var fallbackPower: UInt16
    var chartMaxRPM: UInt16
  }

  struct Controller: Codable {
    /// The raw mode byte and source word, so values with no named case survive.
    var mode: UInt8
    var presetPower: UInt16
    var source: UInt16
    var targetTemperature: UInt16
    var p: UInt16
    var i: UInt16
    var d: UInt16
    var resetTime: UInt16
    var hysteresis: UInt16
    var startupTemperature: Int16
    var curveTemperatures: [Int16]
    var curveOutputs: [UInt16]
  }

  var format: Int
  var name: String
  /// ISO 8601 in UTC, whole seconds: `2026-11-23T10:00:00Z`.
  var savedAt: String
  var setup: Setup
  var controller: Controller

  init(name: String, savedAt: Date, channel: FanChannel) throws(StoreError) {
    func unsigned(_ value: Int, _ field: String) throws(StoreError) -> UInt16 {
      guard let raw = UInt16(exactly: value) else {
        throw .malformed("\(field) \(value) does not fit its field")
      }
      return raw
    }
    func signed(_ value: Int, _ field: String) throws(StoreError) -> Int16 {
      guard let raw = Int16(exactly: value) else {
        throw .malformed("\(field) \(value) does not fit its field")
      }
      return raw
    }
    let setup = channel.setup
    let controller = channel.controller
    try Self.checkCount(controller.curve.temperatures, "curveTemperatures")
    try Self.checkCount(controller.curve.outputs, "curveOutputs")

    var temperatures: [Int16] = []
    for value in controller.curve.temperatures {
      temperatures.append(try signed(value, "curveTemperatures"))
    }
    var outputs: [UInt16] = []
    for value in controller.curve.outputs {
      outputs.append(try unsigned(value, "curveOutputs"))
    }

    self.format = Self.format
    self.name = name
    self.savedAt = savedAt.formatted(.iso8601)
    self.setup = Setup(
      holdMinPower: setup.holdMinPower,
      startBoost: setup.startBoost,
      minPower: try unsigned(setup.minPower, "minPower"),
      maxPower: try unsigned(setup.maxPower, "maxPower"),
      fallbackPower: try unsigned(setup.fallbackPower, "fallbackPower"),
      chartMaxRPM: try unsigned(setup.chartMaxRPM, "chartMaxRPM"))
    self.controller = Controller(
      mode: controller.mode.raw,
      presetPower: try unsigned(controller.presetPower, "presetPower"),
      source: controller.source.raw,
      targetTemperature: try unsigned(controller.targetTemperature, "targetTemperature"),
      p: try unsigned(controller.p, "p"),
      i: try unsigned(controller.i, "i"),
      d: try unsigned(controller.d, "d"),
      resetTime: try unsigned(controller.resetTime, "resetTime"),
      hysteresis: try unsigned(controller.hysteresis, "hysteresis"),
      startupTemperature: try signed(controller.startupTemperature, "startupTemperature"),
      curveTemperatures: temperatures,
      curveOutputs: outputs)
  }

  /// The preset this file holds, checked: format, name, date and curve counts.
  func preset(id: UUID) throws(StoreError) -> FanPreset {
    guard format == Self.format else { throw .malformed("format \(format)") }
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw .malformed("name")
    }
    guard let date = try? Date(savedAt, strategy: .iso8601) else {
      throw .malformed("savedAt \(savedAt)")
    }
    try Self.checkCount(controller.curveTemperatures, "curveTemperatures")
    try Self.checkCount(controller.curveOutputs, "curveOutputs")
    return FanPreset(
      id: id, name: name, savedAt: date,
      channel: FanChannel(
        setup: FanSetup(
          holdMinPower: setup.holdMinPower,
          startBoost: setup.startBoost,
          minPower: Int(setup.minPower),
          maxPower: Int(setup.maxPower),
          fallbackPower: Int(setup.fallbackPower),
          chartMaxRPM: Int(setup.chartMaxRPM)),
        controller: QuadroKit.Controller(
          mode: FanMode(raw: controller.mode),
          presetPower: Int(controller.presetPower),
          source: ControllerSource(raw: controller.source),
          targetTemperature: Int(controller.targetTemperature),
          p: Int(controller.p),
          i: Int(controller.i),
          d: Int(controller.d),
          resetTime: Int(controller.resetTime),
          hysteresis: Int(controller.hysteresis),
          startupTemperature: Int(controller.startupTemperature),
          curve: Curve(
            temperatures: controller.curveTemperatures.map(Int.init),
            outputs: controller.curveOutputs.map(Int.init)))))
  }

  private static func checkCount<T>(_ values: [T], _ field: String) throws(StoreError) {
    guard values.count == curvePoints else {
      throw .malformed("\(field) has \(values.count) values, not \(curvePoints)")
    }
  }
}
