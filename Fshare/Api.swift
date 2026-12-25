import Foundation

/// What the server said about a request it refused.
struct Refused: LocalizedError {
    let message: String
    /// nobody is logged in, or the session has ended
    let loggedOut: Bool
    var errorDescription: String? { message }

    init(_ status: Int, _ body: Data) {
        loggedOut = status == 401
        let text = String(decoding: body.prefix(400), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        message = text.isEmpty || text.count > 200 ? "The server answered \(status)" : text
    }
}

/// The fshare server (../fshare-web/src/main.rs). `base` is e.g. http://mf-asus.local:3004. A private one is about the files of the account.
struct Api: Equatable, Sendable {
    let base: String
    var isPrivate = false
    var token: String?

    /// the files of the account are asked for, but nobody is logged in
    var loggedOut: Bool { isPrivate && token == nil }

    func preview(_ id: String) -> URLRequest { request(space + "/preview/\(id)", timeout: 60) }
    func file(_ id: String) -> URLRequest { request(space + "/files/\(id)", timeout: 60) }

    private var space: String { isPrivate ? "/me" : "" }

    private func request(_ path: String, _ method: String = "GET", timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: base + path)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        if isPrivate, let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// The same for a video player, which takes cookies but no headers.
    var cookies: [HTTPCookie] {
        guard isPrivate, let token, let host = URL(string: base)?.host() else { return [] }
        return HTTPCookie(properties: [.name: "fshare", .value: token, .domain: host, .path: "/me"]).map { [$0] } ?? []
    }

    /// Gives the token of a new session.
    func login(_ name: String, _ password: String) async throws -> String {
        var request = request("/api/login", "POST", timeout: 15)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["name": name, "password": password])
        return try JSONDecoder().decode([String: String].self, from: try await get(request))["token"] ?? { throw URLError(.badServerResponse) }()
    }

    func logout() async throws {
        let (data, response) = try await URLSession.shared.data(for: request("/api/logout", "POST", timeout: 15))
        try Self.expect([204], response, data)
    }

    func list() async throws -> [SharedFile] {
        try JSONDecoder().decode([SharedFile].self, from: try await get(request(space + "/api/files", timeout: 4.5)))
    }

    func remove(_ id: String) async throws {
        let (data, response) = try await URLSession.shared.data(for: request(space + "/api/files/\(id)", "DELETE", timeout: 15))
        // somebody else may have removed it already
        try Self.expect([204, 404], response, data)
    }

    func thumbnail(_ id: String) async throws -> Data { try await get(request(space + "/thumbnail/\(id)", timeout: 30)) }

    /// The start of a text file.
    func text(_ id: String, max: Int) async throws -> String {
        var request = request(space + "/preview/\(id)", timeout: 15)
        request.setValue("bytes=0-\(max - 1)", forHTTPHeaderField: "Range")
        return String(decoding: try await get(request), as: UTF8.self)
    }

    /// `name` is one the server takes (see `uploadName`). The body is the file itself.
    func upload(_ name: String) -> URLRequest {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var request = request(space + "/api/files?name=" + name.addingPercentEncoding(withAllowedCharacters: plain)!, "POST", timeout: 60)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func get(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.expect([200, 206], response, data)
        return data
    }

    static func expect(_ codes: Set<Int>, _ response: URLResponse?, _ data: Data) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !codes.contains(status) { throw Refused(status, data) }
    }
}
