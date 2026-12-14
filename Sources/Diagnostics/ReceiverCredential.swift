import Foundation
#if canImport(Security)
import Security
#endif

/// 256-bit private receiver key. Only its URL fragment carries it, never diagnostics.
struct ReceiverCredential: Equatable, Sendable {
    let value: String
    init?(_ value: String) {
        guard value.utf8.count == 64, value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        self.value = value
    }
    func accepts(_ candidate: String?) -> Bool {
        guard let candidate, candidate.utf8.count == value.utf8.count else { return false }
        return zip(value.utf8, candidate.utf8).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
    var watchURL: URL { URL(string: "http://127.0.0.1:18765/watch#key=\(value)")! }
    static func random() throws -> Self {
        var bytes = [UInt8](repeating: 0, count: 32)
        #if canImport(Security)
        let result = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard result == errSecSuccess else { throw ReceiverCredentialStore.Failure.storage(Int(result)) }
        #else
        var generator = SystemRandomNumberGenerator()
        for index in bytes.indices { bytes[index] = UInt8.random(in: .min ... .max, using: &generator) }
        #endif
        return Self(bytes.map { String(format: "%02x", $0) }.joined())!
    }
}

struct ReceiverCredentialStore {
    enum Failure: Error { case invalid, storage(Int), unavailable }
    var read: () throws -> String?
    var write: (String) throws -> Void
    var generate: () throws -> ReceiverCredential = ReceiverCredential.random
    func loadOrCreate() throws -> ReceiverCredential {
        if let stored = try read() {
            guard let result = ReceiverCredential(stored) else { throw Failure.invalid }
            return result
        }
        return try reset(replacing: nil)
    }
    func reset(replacing old: ReceiverCredential?) throws -> ReceiverCredential {
        let result = try generate()
        guard result != old else { throw Failure.invalid }
        try write(result.value) // Persist successfully before changing the live credential.
        return result
    }
    static var keychain: Self {
        #if canImport(Security)
        let key: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "\(Bundle.main.bundleIdentifier ?? "org.yolstream.example").local-receiver",
            kSecAttrAccount as String: "permanent-watch-v1", kSecAttrSynchronizable as String: false]
        return Self(read: {
            var query = key
            query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw Failure.storage(Int(status)) }
            guard let data = item as? Data, let result = String(data: data, encoding: .utf8) else { throw Failure.invalid }
            return result
        }, write: { value in
            let update: [String: Any] = [kSecValueData as String: Data(value.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            let status = SecItemUpdate(key as CFDictionary, update as CFDictionary)
            if status == errSecSuccess { return }
            guard status == errSecItemNotFound else { throw Failure.storage(Int(status)) }
            var item = key; update.forEach { item[$0.key] = $0.value }
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw Failure.storage(Int(added)) }
        })
        #else
        return Self(read: { throw Failure.unavailable }, write: { _ in throw Failure.unavailable })
        #endif
    }
}
