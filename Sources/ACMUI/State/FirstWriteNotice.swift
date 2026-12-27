import Foundation

/// The units the notice before a write to hardware was accepted for
/// (`FirstWriteNoticeCopy`), each on the firmware it ran then, and those
/// it was accepted for before a write that changes the lighting: one small
/// file among the app's own, for every device. It is asked before a
/// confirmed write is sent, so what it does not know reads as not
/// accepted: a file that is missing, cannot be read or is no record shows
/// the notice again. So does a file of a format this version does not
/// know, a newer one too: what a later version took as accepted may be
/// more than this one asks. One entry that cannot be read, or that names
/// no unit, makes the whole file no record: every unit is then asked
/// again, which is the safe side to err on.
public struct FirstWriteNoticeRecord: Sendable {
  public var file: URL

  public init(file: URL) {
    self.file = file
  }

  /// In the app's directory `root`, beside its other state.
  public init(in root: URL) {
    self.init(file: root.appendingPathComponent("first-write-notice.json", isDirectory: false))
  }

  /// What the notice is accepted for: one unit, by its serial, on one
  /// firmware. The same unit on another firmware is asked again, and so is
  /// another unit on the same firmware.
  public struct Unit: Hashable, Sendable {
    public var serial: String
    public var firmware: Int

    public init(serial: String, firmware: Int) {
      self.serial = serial
      self.firmware = firmware
    }
  }

  private struct Stored: Codable {
    var format: Int
    var units: [Entry]
  }

  private struct Entry: Codable {
    var serial: String
    var firmware: Int
    /// Accepted before a write that changes the lighting too.
    var lighting: Bool
  }

  /// Formats 1 and 2 are lists of firmware versions and name no unit:
  /// nothing is read from them, so each unit is asked once more. Whatever
  /// is written is format 3.
  private static let format = 3

  private struct Accepted {
    var units: Set<Unit> = []
    var lighting: Set<Unit> = []
  }

  private func accepted() -> Accepted {
    guard let data = try? Data(contentsOf: file),
      let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.format == Self.format
    else { return Accepted() }
    // An entry without a serial names no unit: the file is not what this
    // app wrote.
    guard !stored.units.contains(where: { $0.serial.isEmpty }) else { return Accepted() }
    var accepted = Accepted()
    for entry in stored.units {
      let unit = Unit(serial: entry.serial, firmware: entry.firmware)
      accepted.units.insert(unit)
      // One entry that says so is enough: nothing takes it back.
      if entry.lighting { accepted.lighting.insert(unit) }
    }
    return accepted
  }

  /// The units on record; none for a record that is not there or not
  /// readable as one.
  public func acceptedUnits() -> Set<Unit> {
    accepted().units
  }

  /// The units the notice was accepted for before a write that changes
  /// the lighting.
  public func acceptedForLighting() -> Set<Unit> {
    accepted().lighting
  }

  /// The file is a record of a format after this version's: a later
  /// version wrote it and may run again.
  public struct NewerFormat: Error, Equatable {
    public var format: Int
  }

  /// The format of the file, when it is a record of a later version.
  private func newerFormat() -> Int? {
    struct Header: Decodable { var format: Int }
    guard let data = try? Data(contentsOf: file),
      let header = try? JSONDecoder().decode(Header.self, from: data), header.format > Self.format
    else { return nil }
    return header.format
  }

  /// Adds `unit` to the record, in place of a file that was no record or
  /// one of an earlier format: accepted for writes and, with `lighting`,
  /// for writes that change the lighting.
  ///
  /// A record of a later version is left as it is, and `NewerFormat` is
  /// thrown: what that version has on record is not this one's to replace,
  /// and the caller holds the acceptance for the run.
  public func accept(_ unit: Unit, lighting: Bool = false) throws {
    if let format = newerFormat() { throw NewerFormat(format: format) }
    var accepted = accepted()
    accepted.units.insert(unit)
    if lighting { accepted.lighting.insert(unit) }
    let entries = accepted.units
      .sorted { ($0.serial, $0.firmware) < ($1.serial, $1.firmware) }
      .map {
        Entry(serial: $0.serial, firmware: $0.firmware, lighting: accepted.lighting.contains($0))
      }
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(Stored(format: Self.format, units: entries))
      .write(to: file, options: .atomic)
  }
}
