import CryptoKit
import Foundation
import Security

/// The secret that encrypts the database and the image originals. Never logged and never written next to the history.
public struct HistoryKey: Equatable, Sendable {
    let bytes: Data

    init?(bytes: Data) {
        guard bytes.count == 32 else { return nil }
        self.bytes = bytes
    }

    static func random() -> HistoryKey {
        HistoryKey(bytes: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })!
    }

    /// Two independent keys, so the database and the images never share one.
    private func derived(_ purpose: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: bytes), info: Data(purpose.utf8), outputByteCount: 32)
    }

    var imageKey: SymmetricKey { derived("images") }

    /// The raw key form of SQLCipher. The key is already random, so no password hashing is needed.
    var databasePassphrase: String {
        let hex = derived("database").withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
        return "x'\(hex)'"
    }
}

public protocol HistoryKeyStore: Sendable {
    /// `nil` only if there is certainly no key. Any doubt is an error, so that a new key never replaces an existing one.
    func load() throws -> HistoryKey?
    func save(_ key: HistoryKey) throws
}

/// The key in the user's login keychain. It is not synchronized with other devices.
public struct KeychainKeyStore: HistoryKeyStore {
    private let service: String
    private static let account = "history-key"

    public init(service: String) { self.service = service }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: Self.account]
    }

    public func load() throws -> HistoryKey? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(
            query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary,
            &result
        )
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, let key = HistoryKey(bytes: data) else {
            throw ClipRepositoryError.keyUnavailable
        }
        return key
    }

    /// Fails if a key already exists.
    public func save(_ key: HistoryKey) throws {
        let attributes = query.merging([kSecValueData: key.bytes, kSecAttrLabel: "Torbyna history key"]) { $1 }
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { throw ClipRepositoryError.keyUnavailable }
    }

    // periphery:ignore - the tests of the package clean up after themselves
    func remove() { SecItemDelete(query as CFDictionary) }
}
