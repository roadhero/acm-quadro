import Foundation

/// The firmware versions the notice before a write to hardware was
/// accepted for (`FirstWriteNoticeCopy`), and those it was accepted for
/// before a write that changes the lighting: one small file among the
/// app's own, for every device. It is asked before a confirmed write is
/// sent, so what it does not know reads as not accepted: a file that is
/// missing, cannot be read or is no record shows the notice again. So does
/// a file of a format this version does not know, a newer one too: what a
/// later version took as accepted may be more than this one asks.
public struct FirstWriteNoticeRecord: Sendable {
  public var file: URL

  public init(file: URL) {
    self.file = file
  }

  /// In the app's directory `root`, beside its other state.
  public init(in root: URL) {
    self.init(file: root.appendingPathComponent("first-write-notice.json", isDirectory: false))
  }

  private struct Stored: Codable {
    var format: Int
    var firmware: [Int]
    /// Format 2. Format 1 has no such list, and none is read from it.
    var lighting: [Int]?
  }

  /// Format 1 is the firmware list alone and is read as accepted for
  /// writes and not for lighting. Whatever is written is format 2.
  private static let format = 2

  private struct Accepted {
    var firmware: Set<Int> = []
    var lighting: Set<Int> = []
  }

  private func accepted() -> Accepted {
    guard let data = try? Data(contentsOf: file),
      let stored = try? JSONDecoder().decode(Stored.self, from: data)
    else { return Accepted() }
    switch stored.format {
    case 1: return Accepted(firmware: Set(stored.firmware))
    case 2:
      guard let lighting = stored.lighting else { return Accepted() }
      let firmware = Set(stored.firmware)
      // Lighting is accepted only where writing is.
      return Accepted(firmware: firmware, lighting: firmware.intersection(lighting))
    default: return Accepted()
    }
  }

  /// The versions on record; none for a record that is not there or not
  /// readable as one.
  public func acceptedFirmware() -> Set<Int> {
    accepted().firmware
  }

  /// The versions the notice was accepted for before a write that changes
  /// the lighting.
  public func acceptedForLighting() -> Set<Int> {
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

  /// Adds `firmware` to the record, in place of a file that was no record:
  /// accepted for writes and, with `lighting`, for writes that change the
  /// lighting.
  ///
  /// A record of a later version is left as it is, and `NewerFormat` is
  /// thrown: what that version has on record is not this one's to replace,
  /// and the caller holds the acceptance for the run.
  public func accept(_ firmware: Int, lighting: Bool = false) throws {
    if let format = newerFormat() { throw NewerFormat(format: format) }
    var accepted = accepted()
    accepted.firmware.insert(firmware)
    if lighting { accepted.lighting.insert(firmware) }
    let stored = Stored(
      format: Self.format, firmware: accepted.firmware.sorted(),
      lighting: accepted.lighting.sorted())
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(stored).write(to: file, options: .atomic)
  }
}
