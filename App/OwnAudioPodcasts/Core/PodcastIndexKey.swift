import Foundation
import PodcastLibrary
import Security

/// The listener's own Podcast Index API key and secret, in the Keychain. Without them nothing
/// is ever sent to the Podcast Index.
struct PodcastIndexKey: Codable, Equatable, Sendable {
    var key: String
    var secret: String

    private static let service = "audio.own.podcastplayer.podcastindex"
    private static let account = "key"

    static func load() -> PodcastIndexKey? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(PodcastIndexKey.self, from: data)
    }

    func save() throws {
        let data = try JSONEncoder().encode(self)
        let status = SecItemUpdate(Self.baseQuery() as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = Self.baseQuery()
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw ServerStoreError.keychain(added) }
        } else if status != errSecSuccess {
            throw ServerStoreError.keychain(status)
        }
    }

    static func remove() { SecItemDelete(baseQuery() as CFDictionary) }

    private static func baseQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
