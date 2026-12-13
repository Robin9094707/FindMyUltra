import Foundation

enum FastPairModel {
    // Google Fast Pair provider advertising. Do not interpret account filters as model IDs.
    static func decode(_ data: Data) -> String? {
        let bytes = Array(data)
        if bytes.count == 3 { return hex(bytes) }
        guard bytes.count >= 6, bytes[0] == 0, bytes[1] == 0x37 else { return nil }
        var index = 5
        while index < bytes.count {
            let header = bytes[index]
            let size = Int(header >> 4)
            let kind = header & 15
            guard (kind == 8 && size == 1) || (kind == 11 && size == 6) else { return nil }
            index += 1 + size
        }
        guard index == bytes.count else { return nil }
        return hex(Array(bytes[2...4]))
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }
}
