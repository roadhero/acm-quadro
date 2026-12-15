import Foundation
import Observation
import QuadroKit

/// How many LEDs a person says are on the strip of each device, kept in one
/// small JSON file. The device cannot tell, and nothing is sent: the number
/// is for drawing the strip only.
@MainActor @Observable public final class StripLengths {
  private static let format = 1

  /// What a strip can have, and what one has that nobody has counted.
  public nonisolated static let range = 1...Lighting.ledLimit
  public nonisolated static let standard = Lighting.ledLimit

  /// `{"format":1,"lengths":{"01234-56789":60}}`
  private struct File: Codable {
    var format: Int
    var lengths: [String: Int]
  }

  private let file: URL

  /// Serial to number of LEDs, for the devices that have one stored.
  public private(set) var lengths: [String: Int] = [:]
  /// Why the file was not loaded. While it is set `lengths` is empty and
  /// the file is still on disk; the next save moves it aside first.
  public private(set) var loadError: StoreError?

  /// Loads `file` at once; a missing file is no lengths.
  public init(file: URL) {
    self.file = file
    do {
      lengths = try Self.load(file)
    } catch {
      loadError = error
    }
  }

  /// The number of LEDs on the strip of `serial`: 90 unless another was
  /// stored. The demo device's strip has its own number, which is in no
  /// file.
  public func length(for serial: String) -> Int {
    lengths[serial] ?? Self.standard(for: serial)
  }

  /// What the strip of `serial` has while nobody has stored a number.
  public nonisolated static func standard(for serial: String) -> Int {
    serial == DemoDevice.serial ? DemoLighting.ledsOnTheStrip : standard
  }

  /// Stores `length` for `serial`. A number outside 1 to 90 throws
  /// `.malformed` and nothing is stored. `lengths` changes only once the
  /// file is written.
  public func setLength(_ length: Int, for serial: String) throws(StoreError) {
    guard SerialNumber.isPrinted(serial) else { throw .invalidSerial }
    guard Self.range.contains(length) else {
      throw .malformed(
        "a strip has \(Self.range.lowerBound) to \(Self.range.upperBound) LEDs, not \(length)")
    }
    var updated = lengths
    updated[serial] = length

    let data: Data
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      data = try encoder.encode(File(format: Self.format, lengths: updated))
    } catch {
      throw .malformed(String(describing: error))
    }
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      if loadError != nil {
        try setDamagedFileAside()
        loadError = nil
      }
      try data.write(to: file, options: .atomic)
    } catch {
      throw .io(error.localizedDescription)
    }
    lengths = updated
  }

  // MARK: - Private

  private static func load(_ file: URL) throws(StoreError) -> [String: Int] {
    guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch {
      throw .io(error.localizedDescription)
    }
    let decoded: File
    do {
      decoded = try JSONDecoder().decode(File.self, from: data)
    } catch {
      throw .malformed(String(describing: error))
    }
    guard decoded.format == format else {
      throw .malformed("format \(decoded.format)")
    }
    if let serial = decoded.lengths.keys.sorted().first(where: { !SerialNumber.isPrinted($0) }) {
      throw .malformed("serial \(serial)")
    }
    if let entry = decoded.lengths.sorted(by: { $0.key < $1.key }).first(where: {
      !range.contains($0.value)
    }) {
      throw .malformed("\(entry.value) LEDs for \(entry.key)")
    }
    return decoded.lengths
  }

  /// Moves the file that did not load to `strip-lengths.damaged.json`
  /// beside it, or to the first free `strip-lengths.damaged-N.json`, so
  /// that neither it nor an earlier damaged file is overwritten.
  private func setDamagedFileAside() throws {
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
