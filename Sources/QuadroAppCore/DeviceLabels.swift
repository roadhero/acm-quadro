import Foundation
import Observation

/// What the label and preset stores refuse or fail at.
public enum StoreError: Error, Equatable, Sendable {
  /// Reading or writing a file failed; the payload describes the failure.
  case io(String)
  /// A file, or a value to be stored, is not in the store's format.
  case malformed(String)
  /// Not `NNNNN-NNNNN`.
  case invalidSerial
  /// Nothing is left of the name after trimming.
  case nameEmpty
  /// The name has more characters than the store keeps for one.
  case nameTooLong
  /// Another entry has this name, compared without regard to case.
  case nameTaken(String)
  case notFound
}

/// The names a person gives their devices, kept in one small JSON file.
/// The file is read and written on the main actor: it holds a line per device.
@MainActor @Observable public final class DeviceLabels {
  private static let format = 1

  /// `{"format":1,"labels":{"09090-10101":"Workstation loop"}}`
  private struct File: Codable {
    var format: Int
    var labels: [String: String]
  }

  /// The most characters a label can have. A longer one is not stored, and
  /// one that stands in the file is shown cut to this length.
  public nonisolated static let longestLabel = 64

  private let file: URL

  /// Serial to label, each as it is shown: at most `longestLabel` characters.
  public private(set) var labels: [String: String] = [:]
  /// The labels as the file has them. A label longer than the limit stays
  /// in the file as it is until that label is changed: loading rewrites
  /// nothing, and saving another device's label does not cut this one.
  private var stored: [String: String] = [:]
  /// Why the file was not loaded. While it is set `labels` is empty and the
  /// file is still on disk; the next save moves it aside first.
  public private(set) var loadError: StoreError?

  /// Loads `file` at once; a missing file is no labels.
  public init(file: URL) {
    self.file = file
    do {
      stored = try Self.load(file)
      labels = stored.mapValues(Self.shown)
    } catch {
      loadError = error
    }
  }

  public func label(for serial: String) -> String? {
    labels[serial]
  }

  /// Stores `label` trimmed; `nil` or nothing but whitespace removes the
  /// serial's label. A label of more than `longestLabel` characters throws
  /// `.nameTooLong` and nothing is stored. `labels` changes only once the
  /// file is written.
  public func setLabel(_ label: String?, for serial: String) throws(StoreError) {
    guard SerialNumber.isPrinted(serial) else { throw .invalidSerial }
    let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard trimmed.count <= Self.longestLabel else { throw .nameTooLong }
    var updated = stored
    updated[serial] = trimmed.isEmpty ? nil : trimmed

    let data: Data
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      data = try encoder.encode(File(format: Self.format, labels: updated))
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
    stored = updated
    labels = updated.mapValues(Self.shown)
  }

  /// `label` as it is shown: cut to the limit, with no space left at the
  /// cut.
  private static func shown(_ label: String) -> String {
    guard label.count > longestLabel else { return label }
    return String(label.prefix(longestLabel)).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  // MARK: - Private

  private static func load(_ file: URL) throws(StoreError) -> [String: String] {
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
    if let serial = decoded.labels.keys.sorted().first(where: { !SerialNumber.isPrinted($0) }) {
      throw .malformed("serial \(serial)")
    }
    return decoded.labels
  }

  /// Moves the file that did not load to `labels.damaged.json` beside it,
  /// or to the first free `labels.damaged-N.json`, so that neither it nor
  /// an earlier damaged file is overwritten.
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
