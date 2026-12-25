import Foundation

/// What the app and its share extension both know: the server's address, and which files this phone sent.
enum Server {
    static let standard = "http://mf-asus.local:3004"

    // UserDefaults may be used from every thread; only its type does not say so
    private nonisolated(unsafe) static let store = UserDefaults(suiteName: "group.id.situs.fshare") ?? .standard

    static var address: String {
        get { store.string(forKey: "server") ?? standard }
        set { store.set(newValue, forKey: "server") }
    }

    /// The files this phone sent: they are on the right in the history.
    static var sent: Set<String> {
        get { Set(store.stringArray(forKey: "sent") ?? []) }
        set { store.set(Array(newValue), forKey: "sent") }
    }
}
