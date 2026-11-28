import Foundation

/// The firmware versions the notice before a write to hardware was
/// accepted for (`FirstWriteNoticeCopy`): one small file among the app's
/// own, for every device. It is asked before a confirmed write is sent,
/// so what it does not know reads as not accepted: a file that is missing,
/// cannot be read or is no record shows the notice again.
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
  }

  private static let format = 1

  /// The versions on record; none for a record that is not there or not
  /// readable as one.
  public func acceptedFirmware() -> Set<Int> {
    guard let data = try? Data(contentsOf: file),
      let stored = try? JSONDecoder().decode(Stored.self, from: data),
      stored.format == Self.format
    else { return [] }
    return Set(stored.firmware)
  }

  /// Adds `firmware` to the record, in place of a file that was no record.
  public func accept(_ firmware: Int) throws {
    let stored = Stored(
      format: Self.format, firmware: acceptedFirmware().union([firmware]).sorted())
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(stored).write(to: file, options: .atomic)
  }
}
