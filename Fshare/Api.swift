import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What the server said about a request it refused.
struct Refused: LocalizedError {
    let message: String
    /// nobody is logged in, or the session has ended
    var loggedOut: Bool { status == 401 }
    let status: Int
    var errorDescription: String? { message }

    init(_ status: Int, _ body: Data) {
        self.status = status
        let text = String(decoding: body.prefix(400), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        message = text.isEmpty || text.count > 200 ? "The server answered \(status)" : text
    }
}

/// What is shown: a folder (nil: the top), the trash, or the photos of one person.
struct Place: Equatable, Sendable {
    var folder: String?
    var trash = false
    var person: String?
}

/// A JPEG of at most 640 points a side, turned the way the camera noted.
func smallPicture(_ file: URL) -> Data? {
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
    let data = NSMutableData()
    guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    return CGImageDestinationFinalize(target) ? data as Data : nil
}

/// The fshare server (../fshare-web/src/main.rs). `base` is e.g. http://mf-asus.local:3004. A private one is about the files of the account.
struct Api: Equatable, Sendable {
    let base: String
    var isPrivate = false
    var token: String?

    /// From outside also the shared files need a login.
    var needsLogin: Bool { isPrivate || Self.isOutside(base) }
    static func isOutside(_ base: String) -> Bool { base.hasPrefix("https://") }

    /// what is asked for needs a login, but nobody is logged in
    var loggedOut: Bool { needsLogin && token == nil }

    func preview(_ id: String) -> URLRequest { request(space + "/preview/\(id)", timeout: 60) }
    func file(_ id: String) -> URLRequest { request(space + "/files/\(id)", timeout: 60) }

    private var space: String { isPrivate ? "/me" : "" }

    private func request(_ path: String, _ method: String = "GET", timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: base + path)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        if needsLogin, let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func request(_ path: String, _ method: String, timeout: TimeInterval, json: some Encodable) throws -> URLRequest {
        var request = request(path, method, timeout: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(json)
        return request
    }

    /// Sends it, and only looks whether the answer is one of `codes`.
    private func send(_ request: URLRequest, _ codes: Set<Int>) async throws {
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.expect(codes, response, data)
    }

    /// The same for a video player, which takes cookies but no headers.
    var cookies: [HTTPCookie] {
        guard needsLogin, let token, let host = URL(string: base)?.host() else { return [] }
        return HTTPCookie(properties: [.name: "fshare", .value: token, .domain: host, .path: isPrivate ? "/me" : "/"]).map { [$0] } ?? []
    }

    /// Changes the code of a login (see `SignIn`) for the token of a new session.
    func token(_ code: String, _ verifier: String) async throws -> String {
        let request = try request("/api/token", "POST", timeout: 15, json: ["code": code, "verifier": verifier])
        return try JSONDecoder().decode([String: String].self, from: try await get(request))["token"] ?? { throw URLError(.badServerResponse) }()
    }

    func logout() async throws {
        try await send(request("/api/logout", "POST", timeout: 15), [204])
    }

    /// What is in a place, or what has `search` in its name. Gives `known` back when nothing changed.
    func items(_ place: Place, search: String, known: Listed?) async throws -> Listed {
        let which = place.trash ? "?trash=true" : place.person != nil ? "?person=" + place.person! : !search.isEmpty ? "?search=" + Self.encoded(search) : place.folder.map { "?folder=" + $0 } ?? ""
        var request = request(space + "/api/items" + which, timeout: 9)
        if let tag = known?.tag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.expect([200, 304], response, data)
        let answer = response as? HTTPURLResponse
        if let known, answer?.statusCode == 304 { return known }
        var listed = try JSONDecoder().decode(Listed.self, from: data)
        listed.tag = answer?.value(forHTTPHeaderField: "ETag")
        return listed
    }

    func folders() async throws -> [FolderPath] { try JSONDecoder().decode([FolderPath].self, from: try await get(request(space + "/api/folders", timeout: 15))) }

    func newFolder(_ name: String, in folder: String?) async throws {
        try await send(try request(space + "/api/folders", "POST", timeout: 15, json: ["name": name, "folder": folder]), [201])
    }

    func rename(_ id: String, _ name: String) async throws { try await change(id, ["name": name]) }
    func move(_ id: String, to folder: String?) async throws { try await change(id, ["folder": folder ?? ""]) }
    func putBack(_ id: String) async throws { try await change(id, ["trashed": false]) }

    private func change(_ id: String, _ what: some Encodable) async throws { try await send(try request(space + "/api/files/\(id)", "PATCH", timeout: 15, json: what), [200]) }

    // 404: somebody else may have done it already
    func trash(_ id: String) async throws { try await send(request(space + "/api/files/\(id)", "DELETE", timeout: 15), [204, 404]) }
    func deleteForGood(_ id: String) async throws { try await send(request(space + "/api/trash/\(id)", "DELETE", timeout: 60), [204, 404]) }
    func emptyTrash() async throws { try await send(request(space + "/api/trash", "DELETE", timeout: 60), [204]) }

    /// Who was found in the photos, those with a name first.
    func people() async throws -> [Person] { try JSONDecoder().decode([Person].self, from: try await get(request(space + "/api/people", timeout: 15))) }

    /// Gives the id of the person: another one when the name was taken, because then the two became one.
    func namePerson(_ id: String, _ name: String) async throws -> String {
        struct Named: Decodable { let id: String }
        return try JSONDecoder().decode(Named.self, from: try await get(try request(space + "/api/people/\(id)", "PATCH", timeout: 15, json: ["name": name]))).id
    }

    func face(_ person: Person) async throws -> Data { try await get(request(space + person.face, timeout: 15)) }

    /// What is said in a recording. The first time the server starts to write it down, and `done` is false until it has all of it.
    struct Transcript: Decodable, Equatable, Sendable {
        let text: String
        let done: Bool
    }

    func transcript(_ id: String) async throws -> Transcript { try JSONDecoder().decode(Transcript.self, from: try await get(request(space + "/transcript/\(id)", timeout: 15))) }

    /// Which of these contents (their SHA-256) the server has already.
    func known(_ hashes: [String]) async throws -> Set<String> {
        try JSONDecoder().decode(Set<String>.self, from: try await get(try request(space + "/api/known", "POST", timeout: 60, json: ["sha256": hashes])))
    }

    /// The server cannot read a HEIC, so the phone sends its small picture along. Nothing is lost without it.
    func sendThumbnail(of picture: URL, for file: SharedFile) async {
        guard file.previewType == "image/heic", let jpeg = smallPicture(picture) else { return }
        var request = request(space + "/thumbnail/\(file.id)", "POST", timeout: 15)
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = jpeg
        try? await send(request, [204])
    }

    func thumbnail(_ id: String) async throws -> Data { try await get(request(space + "/thumbnail/\(id)", timeout: 30)) }

    /// The start of a text file.
    func text(_ id: String, max: Int) async throws -> String {
        var request = request(space + "/preview/\(id)", timeout: 15)
        request.setValue("bytes=0-\(max - 1)", forHTTPHeaderField: "Range")
        return String(decoding: try await get(request), as: UTF8.self)
    }

    private static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"))!
    }

    /// `name` is one the server takes (see `uploadName`), `to` says where it goes: folder, path, at and sha256. The body is the file itself.
    func upload(_ name: String, to: [String: String] = [:]) -> URLRequest {
        let more = to.sorted { $0.key < $1.key }.map { "&\($0.key)=" + Self.encoded($0.value) }.joined()
        var request = request(space + "/api/files?name=" + Self.encoded(name) + more, "POST", timeout: 60)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// Cloudflare takes at most 100 MB in one request, so through the tunnel a bigger file goes in parts.
    static let part = 50 << 20

    func needsParts(_ size: Int) -> Bool { Self.isOutside(base) && size > Self.part }

    /// One part of a big file: `id` is 32 hex digits, `at` the bytes before it. What is in `more` is only for the app itself.
    func part(_ id: String, at: Int, more: [String: String] = [:]) -> URLRequest {
        let more = more.sorted { $0.key < $1.key }.map { "&\($0.key)=" + Self.encoded($0.value) }.joined()
        var request = request(space + "/api/parts/\(id)?at=\(at)" + more, "POST", timeout: 60)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// Copies the part that starts at `at` to a file of its own.
    static func cut(_ file: URL, at: Int, to: URL) throws {
        let from = try FileHandle(forReadingFrom: file)
        defer { try? from.close() }
        try Data().write(to: to)
        let out = try FileHandle(forWritingTo: to)
        defer { try? out.close() }
        try from.seek(toOffset: UInt64(at))
        var left = part
        while left > 0, let some = try from.read(upToCount: min(left, 1 << 20)), !some.isEmpty {
            try out.write(contentsOf: some)
            left -= some.count
        }
    }

    /// Sends a file while the app is open, in parts when it has to. `onProgress` gets 0 to 1.
    func send(_ file: URL, _ name: String, to: [String: String] = [:], over session: URLSession, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> SharedFile {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard needsParts(size) else {
            let (answer, response) = try await session.upload(for: upload(name, to: to), fromFile: file, delegate: UploadProgress { sent in onProgress(size > 0 ? Double(sent) / Double(size) : 0) })
            try Self.expect([201], response, answer)
            return try JSONDecoder().decode(SharedFile.self, from: answer)
        }
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let piece = URL.temporaryDirectory.appending(path: "part-" + id)
        defer { try? FileManager.default.removeItem(at: piece) }
        for at in stride(from: 0, to: size, by: Self.part) {
            try Self.cut(file, at: at, to: piece)
            let (answer, response) = try await session.upload(for: part(id, at: at), fromFile: piece, delegate: UploadProgress { sent in onProgress((Double(at) + Double(sent)) / Double(size)) })
            try Self.expect([204], response, answer)
        }
        let (answer, response) = try await session.upload(for: upload(name, to: to.merging(["parts": id, "size": "\(size)"]) { $1 }), from: Data())
        try Self.expect([201], response, answer)
        return try JSONDecoder().decode(SharedFile.self, from: answer)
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

private final class UploadProgress: NSObject, URLSessionTaskDelegate {
    private let report: @Sendable (Int64) -> Void
    init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend all: Int64) { report(sent) }
}
