import Foundation
import Security

/// What the app and its share extension both know: the server's address, the account's session, and which files this phone sent.
enum Server {
    static let standard = "http://mf-asus.local:3004"
    /// The same server from anywhere, through a Cloudflare Tunnel. Everything there needs a login, also the shared files.
    static let tunnelAddress = "https://fshare.situs.id"

    // UserDefaults may be used from every thread; only its type does not say so
    private nonisolated(unsafe) static let store = UserDefaults(suiteName: "group.id.situs.fshare") ?? .standard

    /// Whether the server is reached through the internet, not on the home network.
    static var tunnel: Bool {
        get { store.bool(forKey: "tunnel") }
        set { store.set(newValue, forKey: "tunnel") }
    }

    /// The address at home.
    static var address: String {
        get { store.string(forKey: "server") ?? standard }
        set {
            if newValue != address { token = nil } // another server must not get it
            store.set(newValue, forKey: "server")
        }
    }

    /// Whether the files of the account are shown, not the shared ones.
    static var isPrivate: Bool {
        get { store.bool(forKey: "private") }
        set { store.set(newValue, forKey: "private") }
    }

    static var api: Api { api(isPrivate: isPrivate) }

    static func api(isPrivate: Bool) -> Api {
        let base = tunnel ? tunnelAddress : address
        return Api(base: base, isPrivate: isPrivate, token: isPrivate || Api.isOutside(base) ? token : nil)
    }

    /// The session of the account, in the keychain that the app and its extension share.
    static var token: String? {
        get {
            var found: CFTypeRef?
            let query = item.merging([kSecReturnData: true]) { $1 }
            guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        set {
            SecItemDelete(item as CFDictionary)
            guard let newValue else {
                sync = false // whoever logs in next did not ask for it
                return
            }
            // also while the phone is locked: uploads go on then
            let new = item.merging([kSecValueData: Data(newValue.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
            SecItemAdd(new as CFDictionary, nil)
        }
    }

    /// Whether new photos and videos go to the account by themselves.
    static var sync: Bool {
        get { store.bool(forKey: "sync") }
        set { store.set(newValue, forKey: "sync") }
    }

    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "fshare", kSecAttrAccount: "session", kSecAttrAccessGroup: "group.id.situs.fshare", kSecUseDataProtectionKeychain: true]
    }

    /// The files this phone sent: they are on the right in the history.
    static var sent: Set<String> {
        get { Set(store.stringArray(forKey: "sent") ?? []) }
        set { store.set(Array(newValue), forKey: "sent") }
    }
}
