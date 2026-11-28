public enum ReportError: Error, Equatable {
    case wrongLength(expected: Int, actual: Int)
    case wrongReportID(expected: UInt8, actual: UInt8)
    case badChecksum(stored: UInt16, computed: UInt16)
    case unknownStructure(UInt16)  // bytes 1–2 are not 00 03
}

/// A validated config report (0x03). The bytes always have the right length,
/// report ID and structure version, and a checksum that matches the payload.
public struct ConfigBlob: Equatable, Sendable {
    public static let size = 961
    public static let reportID: UInt8 = 0x03

    /// Report ID and structure version. Never patched: a blob of another
    /// structure would not pass validation.
    private static let header = 0..<3
    private static let structure: UInt16 = 0x0003
    /// The checksum covers bytes `[1, 959)` and is stored big-endian at 959.
    private static let checksummed = 1..<959
    private static let checksumOffset = 959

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

    internal subscript(be16 offset: Int) -> UInt16 {
        get { bytes.be16(offset) }
        set {
            precondition(
                (Self.header.upperBound..<Self.checksumOffset - 1).contains(offset),
                "offset \(offset) is outside the patchable fields"
            )
            patch { $0.setBE16(newValue, at: offset) }
        }
    }

    internal subscript(u8 offset: Int) -> UInt8 {
        get { bytes[offset] }
        set {
            precondition(
                (Self.header.upperBound..<Self.checksumOffset).contains(offset),
                "offset \(offset) is outside the patchable fields"
            )
            patch { $0[offset] = newValue }
        }
    }

    /// Applies several changes with one checksum pass. `body` edits a copy;
    /// the blob is replaced only if `body` returns, so a throwing patch
    /// leaves it untouched. Anything `body` writes to the checksum is overwritten.
    internal mutating func patch<E: Error>(_ body: (inout [UInt8]) throws(E) -> Void) throws(E) {
        var patched = bytes
        try body(&patched)
        precondition(patched.count == Self.size, "a patch must not change the report length")
        precondition(
            patched[Self.header] == bytes[Self.header],
            "a patch must not change the report ID or structure version"
        )
        patched.setBE16(CRC16USB.checksum(patched[Self.checksummed]), at: Self.checksumOffset)
        bytes = patched
    }
}
