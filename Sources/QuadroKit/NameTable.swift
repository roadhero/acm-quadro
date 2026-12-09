public enum NameError: Error, Equatable {
  case tooLong(max: Int)
  case notASCII
  case slotOutOfRange
}

/// A validated name table report (0x08): 42 fixed-width, NUL-padded ASCII names.
/// The bytes always have the right length, report ID and structure version,
/// and a checksum that matches the payload.
public struct NameTable: Equatable, Sendable {
  public static let size = 1013
  public static let slotCount = 42
  /// One less than the slot width, so a stored name always ends in a NUL.
  public static let maxNameLength = 23

  private static let reportID: UInt8 = 0x08
  private static let structure: UInt16 = 0x0003
  private static let firstSlotOffset = 3
  private static let slotWidth = 24
  /// The checksum covers bytes `[1, 1011)` and is stored big-endian at 1011.
  private static let checksummed = 1..<1011
  private static let checksumOffset = 1011
  private static let printableASCII: ClosedRange<UInt32> = 0x20...0x7E

  /// The slot holding the name of fan 0...3.
  public static func fanSlot(_ fan: Int) -> Int {
    precondition((0...3).contains(fan), "fan \(fan) is outside 0...3")
    return fan
  }

  /// The slot holding the name of temperature sensor 0...3.
  public static func sensorSlot(_ sensor: Int) -> Int {
    precondition((0...3).contains(sensor), "sensor \(sensor) is outside 0...3")
    return 17 + sensor
  }

  /// The slot holding the name of lighting zone 0...7.
  public static func zoneSlot(_ zone: Int) -> Int {
    precondition((0...7).contains(zone), "zone \(zone) is outside 0...7")
    return 8 + zone
  }

  public private(set) var bytes: [UInt8]

  /// Checks in the order of the `ReportError` cases, so a corrupted report
  /// is reported as `.badChecksum` whichever bytes were damaged.
  public init(validating bytes: [UInt8]) throws(ReportError) {
    guard bytes.count == Self.size else {
      throw .wrongLength(expected: Self.size, actual: bytes.count)
    }
    guard bytes[0] == Self.reportID else {
      throw .wrongReportID(expected: Self.reportID, actual: bytes[0])
    }
    let stored = bytes.be16(Self.checksumOffset)
    let computed = CRC16USB.checksum(bytes[Self.checksummed])
    guard stored == computed else {
      throw .badChecksum(stored: stored, computed: computed)
    }
    let structure = bytes.be16(1)
    guard structure == Self.structure else {
      throw .unknownStructure(structure)
    }
    self.bytes = bytes
  }

  /// The name in `slot`: its bytes up to the first NUL. A device may hold
  /// bytes this type would never write; those of 0x80 and above read as U+FFFD.
  public func name(slot: Int) -> String {
    precondition(
      (0..<Self.slotCount).contains(slot), "slot \(slot) is outside 0..<\(Self.slotCount)")
    var name = String.UnicodeScalarView()
    for byte in bytes[Self.range(ofSlot: slot)].prefix(while: { $0 != 0 }) {
      name.append(byte < 0x80 ? Unicode.Scalar(byte) : "\u{FFFD}")
    }
    return String(name)
  }

  /// Stores `name` in `slot`, clearing the rest of the slot. Names are never
  /// truncated or transliterated: one that does not fit throws and leaves the
  /// table unchanged.
  public mutating func setName(_ name: String, slot: Int) throws(NameError) {
    guard (0..<Self.slotCount).contains(slot) else {
      throw .slotOutOfRange
    }
    let scalars = name.unicodeScalars
    guard scalars.allSatisfy({ Self.printableASCII.contains($0.value) }) else {
      throw .notASCII
    }
    guard scalars.count <= Self.maxNameLength else {
      throw .tooLong(max: Self.maxNameLength)
    }
    let padding = [UInt8](repeating: 0, count: Self.slotWidth - scalars.count)
    bytes.replaceSubrange(Self.range(ofSlot: slot), with: scalars.map { UInt8($0.value) } + padding)
    bytes.setBE16(CRC16USB.checksum(bytes[Self.checksummed]), at: Self.checksumOffset)
  }

  private static func range(ofSlot slot: Int) -> Range<Int> {
    let start = firstSlotOffset + slotWidth * slot
    return start..<start + slotWidth
  }
}
