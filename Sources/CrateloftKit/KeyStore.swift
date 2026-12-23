import Foundation
import CryptoKit
import Security

public struct KeyStore: Sendable {
    public var service: String
    public init(service: String = "io.github.wingedpanther.crateloft") { self.service = service }

    /// Where the key lived while the app was called Tuck.
    public static let legacyService = "io.github.wingedpanther.tuck"

    public func key() throws -> SymmetricKey {
        if let d = read() { return SymmetricKey(data: d) }
        // Carry the old key across, so archives and the saved recovery key keep working.
        // macOS may ask once whether Crateloft can use the Tuck item.
        if service != Self.legacyService, let old = KeyStore(service: Self.legacyService).read() {
            try save(SymmetricKey(data: old))
            return SymmetricKey(data: old)
        }
        let k = SymmetricKey(size: .bits256)
        try save(k)
        return k
    }

    func save(_ k: SymmetricKey) throws {
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: "archive-key", kSecValueData as String: k.withUnsafeBytes { Data($0) },
                                  kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                  kSecAttrLabel as String: "Crateloft archive key"]
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess else { throw CrateloftError("Couldn't save the archive key to the Keychain (\(st)).") }
    }

    public var exists: Bool { read() != nil }

    func read() -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: "archive-key", kSecReturnData as String: true]
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    public static func recoveryString(_ k: SymmetricKey) -> String {
        let hex = k.withUnsafeBytes { $0.map { String(format: "%02X", $0) }.joined() }
        return stride(from: 0, to: hex.count, by: 4).map { i -> String in
            let s = hex.index(hex.startIndex, offsetBy: i); return String(hex[s..<hex.index(s, offsetBy: 4)]) }.joined(separator: "-")
    }
}
