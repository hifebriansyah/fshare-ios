import CryptoKit
import Foundation

/// The login goes through the browser: /app/login, where Google says who it is, comes back to fshare://signin with a code. The code only
/// works together with the verifier, which never leaves this app (like PKCE, RFC 7636), and only once.
struct SignIn {
    let verifier = random(), state = random()

    var page: URL { URL(string: "\(Server.tunnelAddress)/app/login?challenge=\(Self.challenge(verifier))&state=\(state)")! }

    /// The code, when the answer belongs to this login.
    func code(in answer: URL) -> String? {
        let items = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        return value("state") == state ? value("code") : nil
    }

    static func challenge(_ verifier: String) -> String { hex(SHA256.hash(data: Data(verifier.utf8))) }

    /// 64 hex digits, which is what the server wants.
    static func random() -> String {
        var generator = SystemRandomNumberGenerator() // safe for secrets on Apple systems
        return hex((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}
