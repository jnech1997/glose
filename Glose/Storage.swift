import Security

/// Earlier versions kept an API key in the Keychain. The app no longer uses it, so remove it.
enum LegacyKey {
    static func delete() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: "glose", kSecAttrAccount: "anthropic"] as CFDictionary)
    }
}
