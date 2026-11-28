// Big-endian field access. Offsets are absolute, with the report ID at byte 0.
// Callers validate the report length first; an offset past the end traps.
extension Array where Element == UInt8 {
    func be16(_ o: Int) -> UInt16 {
        UInt16(self[o]) << 8 | UInt16(self[o + 1])
    }

    func sbe16(_ o: Int) -> Int16 {
        Int16(bitPattern: be16(o))
    }

    func be32(_ o: Int) -> UInt32 {
        UInt32(be16(o)) << 16 | UInt32(be16(o + 2))
    }

    mutating func setBE16(_ v: UInt16, at o: Int) {
        self[o] = UInt8(v >> 8)
        self[o + 1] = UInt8(v & 0xFF)
    }

    mutating func setBE32(_ v: UInt32, at o: Int) {
        setBE16(UInt16(v >> 16), at: o)
        setBE16(UInt16(v & 0xFFFF), at: o + 2)
    }
}
