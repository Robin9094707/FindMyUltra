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

extension FastPairModel {
    static func canonical(_ input: String) -> String? {
        let value = input.uppercased()
        let id = value.hasPrefix("0X") ? String(value.dropFirst(2)) : value
        guard id.utf8.count == 6, id.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return id
    }

    static func label(_ id: String, catalog: String?, advertised: String?) -> String {
        if let catalog, !catalog.isEmpty { return catalog }
        switch canonical(id) {
        case "F3B6AC": return "Fresh ’n Rebel"
        case "3390EA", "B4122F": return "Motorola · XT2445-1"
        case "8C9712", "97B899": return "Motorola · XT2561-1"
        default: break
        }
        let name = (advertised ?? "").components(separatedBy: .controlCharacters)
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Fast-Pair-Gerät" : String(name.prefix(60))
    }
}
