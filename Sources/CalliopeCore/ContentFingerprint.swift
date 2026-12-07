import Foundation

/// Empreinte stable d'un texte (FNV-1a 64 bits), utilisée pour savoir si une
/// séance maître ou une variante a changé depuis la dernière génération.
///
/// Ce n'est pas un hachage cryptographique : il sert uniquement à détecter des modifications.
/// Les fins de ligne et les espaces en fin de texte sont normalisés pour éviter de faux positifs.
public struct ContentFingerprint: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public init(_ text: String) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        rawValue = hash
    }

    /// Représentation hexadécimale (pratique pour le stockage).
    public var description: String {
        let hex = String(rawValue, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    public init?(hex: String) {
        guard let value = UInt64(hex, radix: 16) else { return nil }
        rawValue = value
    }
}
