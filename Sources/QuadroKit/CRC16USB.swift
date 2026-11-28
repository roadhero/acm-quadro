/// CRC-16/USB: reflected polynomial 0xA001, initial value 0xFFFF, final XOR 0xFFFF.
public enum CRC16USB {
    public static func checksum(_ bytes: some Sequence<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xA001 : crc >> 1
            }
        }
        return crc ^ 0xFFFF
    }
}
