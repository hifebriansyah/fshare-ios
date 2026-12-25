import Foundation
import Observation

/// A file on its way to the server: waiting, being sent, or failed.
@MainActor @Observable
final class Upload: Identifiable {
    let id: String
    let name: String
    /// to the files of the account, not to the shared ones
    let isPrivate: Bool
    /// the folder it goes in, nil at the top
    let folder: String?
    var started = false
    /// 0 to 1
    var progress = 0.0
    var error: String?

    init(id: String, name: String, isPrivate: Bool, folder: String?) { (self.id, self.name, self.isPrivate, self.folder) = (id, name, isPrivate, folder) }
}

/// The files on their way to the server, one at a time. iOS itself sends them (a background session), so they go on when the app is left or
/// closed, and wait when the server cannot be reached. A task is found back by its `taskDescription`: "<id>/<name>".
@MainActor @Observable
final class Uploads {
    static let shared = Uploads()
    static let session = "id.situs.fshare.uploads"

    /// in the order they were chosen
    private(set) var list: [Upload] = []
    @ObservationIgnored var onFinished: (SharedFile, _ isPrivate: Bool) -> Void = { _, _ in }

    @ObservationIgnored private let watcher = Watcher()
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var tasks: [String: URLSessionTask] = [:]

    /// The copies that are sent: a background session reads files, and those of other apps are only lent for a moment.
    private nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "uploads")

    private init() {
        let config = URLSessionConfiguration.background(withIdentifier: Self.session)
        config.httpMaximumConnectionsPerHost = 1
        config.timeoutIntervalForResource = 24 * 3600
        session = URLSession(configuration: config, delegate: watcher, delegateQueue: nil)
        watcher.uploads = self
        Task {
            // what was still on its way when iOS closed the app
            for task in await session.allTasks.sorted(by: { $0.taskIdentifier < $1.taskIdentifier }) where task.state == .running || task.state == .suspended {
                guard let (id, name) = Self.parts(task), tasks[id] == nil else { continue }
                tasks[id] = task
                list.append(Upload(id: id, name: name, isPrivate: Self.isPrivate(task), folder: Self.folder(task)))
            }
            // copies nobody waits for any more
            let known = Set(list.map(\.id))
            for file in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] where !known.contains(file.deletingPathExtension().lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Copies a file that another app lends. Not on the main thread: it may be big, or still in the cloud.
    nonisolated static func take(_ file: URL) throws -> (id: String, name: String) {
        let id = UUID().uuidString
        let lent = file.startAccessingSecurityScopedResource()
        defer { if lent { file.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var failure: (any Error)?
        var problem: NSError?
        NSFileCoordinator().coordinate(readingItemAt: file, options: .forUploading, error: &problem) { ready in
            do { try FileManager.default.copyItem(at: ready, to: folder.appending(path: id)) } catch { failure = error }
        }
        if let error = failure ?? problem { throw error }
        return (id, uploadName(file.lastPathComponent))
    }

    func send(_ id: String, _ name: String, to api: Api, _ folder: String?) {
        list.append(Upload(id: id, name: name, isPrivate: api.isPrivate, folder: folder))
        let whole = Self.folder.appending(path: id)
        let size = (try? whole.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if api.needsParts(size) { return sendPart(id, name, to: api, folder, at: 0, of: size) }
        start(id, name, api.upload(name, to: folder.map { ["folder": $0] } ?? [:]), whole)
    }

    private func start(_ id: String, _ name: String, _ request: URLRequest, _ file: URL) {
        let task = session.uploadTask(with: request, fromFile: file)
        task.taskDescription = "\(id)/\(name)"
        tasks[id] = task
        task.resume()
    }

    /// The part of a big file that starts at `at`, or after the last one the request that makes them a file. The address has all
    /// that is needed to go on with the next part, also when iOS has closed the app in between.
    private func sendPart(_ id: String, _ name: String, to api: Api, _ folder: String?, at: Int, of size: Int) {
        let key = id.replacingOccurrences(of: "-", with: "").lowercased()
        let piece = Self.folder.appending(path: id + ".part")
        let place = folder.map { ["folder": $0] } ?? [:]
        Task {
            let cut = await Task.detached {
                Result { if at < size { try Api.cut(Self.folder.appending(path: id), at: at, to: piece) } else { try Data().write(to: piece) } }
            }.value
            guard list.contains(where: { $0.id == id }) else { return forget(id) } // cancelled
            if case let .failure(error) = cut { return finish(id, api.isPrivate, .failure(error)) }
            let last = place.merging(["parts": key, "size": "\(size)"]) { $1 }
            start(id, name, at < size ? api.part(key, at: at, more: place.merging(["size": "\(size)"]) { $1 }) : api.upload(name, to: last), piece)
        }
    }

    fileprivate func next(_ id: String, _ name: String, _ isPrivate: Bool, _ folder: String?, _ part: Part) {
        sendPart(id, name, to: Server.api(isPrivate: isPrivate), folder, at: min(part.at + Api.part, part.size), of: part.size)
    }

    fileprivate struct Part { let at, size: Int }

    /// Which part of a big file a task sends, nil when it sends a whole one.
    private nonisolated static func part(_ task: URLSessionTask) -> Part? {
        guard let url = task.originalRequest?.url, url.path().contains("/api/parts/"), let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let number = { (name: String) in items.first { $0.name == name }?.value.flatMap(Int.init) }
        guard let at = number("at"), let size = number("size") else { return nil }
        return Part(at: at, size: size)
    }

    /// Something that could not even be read.
    func fail(_ name: String, isPrivate: Bool, _ folder: String?) {
        let upload = Upload(id: UUID().uuidString, name: name, isPrivate: isPrivate, folder: folder)
        upload.error = "This file could not be read."
        list.append(upload)
    }

    /// Takes a failed one off the list, or stops one that is waiting or being sent.
    func drop(_ upload: Upload) {
        list.removeAll { $0.id == upload.id }
        tasks.removeValue(forKey: upload.id)?.cancel()
        forget(upload.id)
    }

    private func forget(_ id: String) {
        for name in [id, id + ".part"] { try? FileManager.default.removeItem(at: Self.folder.appending(path: name)) }
    }

    private nonisolated static func parts(_ task: URLSessionTask) -> (String, String)? {
        guard let text = task.taskDescription, let slash = text.firstIndex(of: "/") else { return nil }
        return (String(text[..<slash]), String(text[text.index(after: slash)...]))
    }

    private nonisolated static func isPrivate(_ task: URLSessionTask) -> Bool { task.originalRequest?.url?.path().hasPrefix("/me/") ?? false }

    private nonisolated static func folder(_ task: URLSessionTask) -> String? {
        guard let url = task.originalRequest?.url else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "folder" }?.value
    }

    fileprivate func progress(_ id: String, _ part: Double) {
        guard let upload = list.first(where: { $0.id == id }) else { return }
        upload.started = true
        upload.progress = part
    }

    fileprivate func finish(_ id: String, _ isPrivate: Bool, _ result: Result<SharedFile, any Error>) {
        tasks[id] = nil
        if case let .success(file) = result, file.previewType == "image/heic" {
            let api = Server.api(isPrivate: isPrivate)
            Task {
                await api.sendThumbnail(of: Self.folder.appending(path: id), for: file)
                forget(id)
            }
        } else {
            forget(id)
        }
        switch result {
        case let .success(file):
            if !isPrivate { Server.sent.insert(file.id) }
            onFinished(file, isPrivate)
            list.removeAll { $0.id == id }
        case let .failure(error):
            guard let upload = list.first(where: { $0.id == id }) else { return } // cancelled
            upload.error = (error as? Refused)?.message ?? "Upload failed. Check the connection and try again."
        }
    }

    private final class Watcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        weak var uploads: Uploads?
        /// what the server answered so far; only used on the session's own queue, which runs one at a time
        private var answers: [Int: Data] = [:]

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend all: Int64) {
            guard let (id, _) = Uploads.parts(task) else { return }
            let done = Uploads.part(task).map { (Double($0.at) + Double(sent)) / Double($0.size) } ?? (all > 0 ? Double(sent) / Double(all) : 0)
            Task { @MainActor in uploads?.progress(id, done) }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { answers[dataTask.taskIdentifier, default: Data()].append(data) }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let answer = answers.removeValue(forKey: task.taskIdentifier) ?? Data()
            guard let (id, name) = Uploads.parts(task) else { return }
            if let part = Uploads.part(task), error == nil, (try? Api.expect([204], task.response, answer)) != nil {
                let (isPrivate, folder) = (Uploads.isPrivate(task), Uploads.folder(task))
                Task { @MainActor in uploads?.next(id, name, isPrivate, folder, part) }
                return
            }
            let result = Result {
                if let error { throw error }
                try Api.expect([201], task.response, answer)
                return try JSONDecoder().decode(SharedFile.self, from: answer)
            }
            let isPrivate = Uploads.isPrivate(task)
            Task { @MainActor in uploads?.finish(id, isPrivate, result) }
        }
    }
}
