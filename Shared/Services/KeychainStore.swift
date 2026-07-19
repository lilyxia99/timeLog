import Foundation
import Security

enum KeychainStore {
    private static let service = "com.homarr.timelog.webdav"

    static func save(username: String, password: String, url: String) {
        let payload = try? JSONEncoder().encode(["username": username, "password": password, "url": url])
        guard let data = payload else { return }
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecValueData: data,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load() -> (username: String, password: String, url: String)? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let dict = try? JSONDecoder().decode([String: String].self, from: data),
              let username = dict["username"], let password = dict["password"], let url = dict["url"]
        else { return nil }
        return (username, password, url)
    }
}
