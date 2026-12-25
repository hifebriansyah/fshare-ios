import Foundation

/// What the server said about a request it refused.
struct Refused: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    init(_ status: Int, _ body: Data) {
        let text = String(decoding: body.prefix(400), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        message = text.isEmpty || text.count > 200 ? "The server answered \(status)" : text
    }
}

/// The fshare server (../fshare-web/src/main.rs). `base` is e.g. http://mf-asus.local:3004.
struct Api: Equatable, Sendable {
    let base: String

    func preview(_ id: String) -> URL { url("/preview/\(id)") }
    func file(_ id: String) -> URL { url("/files/\(id)") }
    private func url(_ path: String) -> URL { URL(string: base + path)! }

    func list() async throws -> [SharedFile] {
        try JSONDecoder().decode([SharedFile].self, from: try await get(url("/api/files"), timeout: 4.5))
    }

    func remove(_ id: String) async throws {
        var request = URLRequest(url: url("/api/files/\(id)"), timeoutInterval: 15)
        request.httpMethod = "DELETE"
        let (data, response) = try await URLSession.shared.data(for: request)
        // somebody else may have removed it already
        try Self.expect([204, 404], response, data)
    }

    func thumbnail(_ id: String) async throws -> Data { try await get(url("/thumbnail/\(id)"), timeout: 30) }

    /// The start of a text file.
    func text(_ id: String, max: Int) async throws -> String {
        String(decoding: try await get(preview(id), timeout: 15, range: max), as: UTF8.self)
    }

    /// `name` is one the server takes (see `uploadName`). The body is the file itself.
    func upload(_ name: String) -> URLRequest {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var request = URLRequest(url: url("/api/files?name=" + name.addingPercentEncoding(withAllowedCharacters: plain)!), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func get(_ url: URL, timeout: TimeInterval, range: Int? = nil) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        if let range { request.setValue("bytes=0-\(range - 1)", forHTTPHeaderField: "Range") }
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.expect([200, 206], response, data)
        return data
    }

    static func expect(_ codes: Set<Int>, _ response: URLResponse?, _ data: Data) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !codes.contains(status) { throw Refused(status, data) }
    }
}
