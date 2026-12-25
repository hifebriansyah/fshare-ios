import AVFoundation
import BackgroundTasks
import CryptoKit
import Foundation
import ImageIO
import Network
import Observation
import Photos
import UIKit

/// Copies the photos and videos of the camera, and screenshots, to My files, one way: it never deletes or changes anything, here or there.
/// iOS only lets it work while the app is open, for a moment after it is left, and now and then on its own (mostly at night, on the charger).
@MainActor @Observable
final class Sync {
    static let shared = Sync()
    nonisolated static let background = "id.situs.fshare.sync"

    private(set) var on = Server.sync
    /// the one it is sending and how many there are, nil when it is not sending
    private(set) var sending: (number: Int, count: Int)?
    /// how it went, or what it waits for
    private(set) var state = ""

    @ObservationIgnored private var task: Task<Void, Never>?
    /// counts the starts, so that one that was stopped leaves the next alone
    @ObservationIgnored private var round = 0
    @ObservationIgnored private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.allowsExpensiveNetworkAccess = false
        config.timeoutIntervalForRequest = 60
        return URLSession(configuration: config)
    }()

    /// False when iOS does not let the app see all photos.
    func turnOn() async -> Bool {
        guard await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized else { return false }
        Server.sync = true
        on = true
        start()
        return true
    }

    func turnOff() {
        Server.sync = false
        on = false
        task?.cancel()
        task = nil
        (state, sending) = ("", nil)
        UIApplication.shared.isIdleTimerDisabled = false
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.background)
    }

    /// Looks for what is new and sends it, unless it is busy with that already.
    @discardableResult
    func start() -> Task<Void, Never>? {
        on = Server.sync // a login that ended turned it off
        guard on, let token = Server.token else { return nil }
        if let task { return task }
        let api = Api(base: Server.address, isPrivate: true, token: token)
        round += 1
        let mine = round
        let new = Task {
            // iOS gives half a minute to finish when the app is left
            let more = UIApplication.shared.beginBackgroundTask { [weak self] in self?.task?.cancel() }
            var end = ""
            do { end = try await run(api) } catch {
                let refused = error as? Refused
                end = refused?.loggedOut == true ? "Log in again to go on" : refused?.message ?? (Task.isCancelled ? "Goes on when fshare is open" : "Waiting for the server")
            }
            if mine == round, task != nil {
                (state, sending, task) = (end, nil, nil)
                UIApplication.shared.isIdleTimerDisabled = false
            }
            UIApplication.shared.endBackgroundTask(more)
        }
        task = new
        return new
    }

    private func run(_ api: Api) async throws -> String {
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) != .authorized { return "Allow fshare to see all photos in Settings" }
        if !(await Self.onWifi()) { return "Waiting for Wi-Fi" }
        state = "Looking for new photos…"
        let log = Self.log(of: api)
        let new = await Task.detached { Self.unsent(log) }.value
        var failed = 0
        var refusedInARow = 0
        for (number, id) in new.enumerated() {
            try Task.checkCancellation()
            sending = (number + 1, new.count)
            UIApplication.shared.isIdleTimerDisabled = UIApplication.shared.applicationState == .active
            do {
                guard let key = try await Self.send(id, to: api, over: session) else {
                    failed += 1
                    continue
                }
                refusedInARow = 0
                try Self.write(key, to: log)
            } catch let error as Refused { // go on with the others, unless the server takes nothing at all
                if error.loggedOut { throw error }
                failed += 1
                refusedInARow += 1
                if refusedInARow == 3 { throw error }
            }
        }
        return failed == 0 ? "Everything is on the server" : "\(failed) could not be sent. It tries again later."
    }

    // MARK: What was sent before

    /// One line for each photo that this phone has sent to this account.
    private nonisolated static func log(of api: Api) -> URL {
        let account = SHA256.hash(data: Data("\(api.base) \(api.token?.prefix { $0 != "." } ?? "")".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return URL.applicationSupportDirectory.appending(path: "synced-\(account)")
    }

    private nonisolated static func write(_ key: String, to log: URL) throws {
        if !FileManager.default.fileExists(atPath: log.path) {
            try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: log)
        }
        let file = try FileHandle(forWritingTo: log)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data((key + "\n").utf8))
    }

    /// It changes when the photo is edited.
    private nonisolated static func key(_ asset: PHAsset) -> String { "\(asset.localIdentifier) \(Int(asset.modificationDate?.timeIntervalSince1970 ?? 0))" }

    /// The newest first.
    private nonisolated static func unsent(_ log: URL) -> [String] {
        let sent = Set(((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var found: [String] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            if (asset.mediaType == .image || asset.mediaType == .video) && !sent.contains(key(asset)) { found.append(asset.localIdentifier) }
        }
        return found
    }

    // MARK: Sending one

    /// Sends the original, the moving part of a Live Photo and the edited version. Gives the line for the log, nil when iOS cannot read it.
    /// What did not come from the camera is not sent, but goes in the log too, so it is looked at only once.
    private nonisolated static func send(_ id: String, to api: Api, over session: URLSession) async throws -> String? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let line = key(asset)
        let taken = asset.creationDate ?? asset.modificationDate ?? .now
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true // the original may only be in iCloud
        let folder = URL.temporaryDirectory.appending(path: "sync-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func isOriginal(_ resource: PHAssetResource) -> Bool { resource.type == .photo || resource.type == .video }
        let resources = PHAssetResource.assetResources(for: asset)
        var own = asset.mediaSubtypes.contains(.photoScreenshot)
        for (number, resource) in (resources.filter(isOriginal) + resources.filter { !isOriginal($0) }).enumerated() {
            guard let name = photoName(resource) else { continue }
            let file = folder.appending(path: "\(number)")
            do { try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options) } catch {
                try Task.checkCancellation()
                return nil
            }
            if !own {
                guard isOriginal(resource), await isFromCamera(file, video: resource.type == .video) else { return line }
                own = true
            }
            let hash = try hash(of: file)
            if try await api.known([hash]).contains(hash) { continue }
            let to = ["path": "Photos/" + month(taken), "at": taken.formatted(.iso8601), "sha256": hash]
            let (answer, response) = try await session.upload(for: api.upload(name, to: to), fromFile: file)
            try Api.expect([201], response, answer)
            await api.sendThumbnail(of: file, for: try JSONDecoder().decode(SharedFile.self, from: answer))
        }
        return line
    }

    private nonisolated static func photoName(_ resource: PHAssetResource) -> String? {
        switch resource.type {
        case .photo, .video, .pairedVideo, .alternatePhoto: return uploadName(resource.originalFilename)
        case .fullSizePhoto, .fullSizeVideo: // iOS calls each of these "FullSizeRender"
            return uploadName("Edited " + resource.originalFilename)
        default: return nil
        }
    }

    private nonisolated static func hash(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func onWifi() async -> Bool {
        for await path in NWPathMonitor() { return path.status == .satisfied && !path.isExpensive }
        return false
    }

    // MARK: On its own

    /// Has to be called before the app has started.
    nonisolated static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: background, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                shared.ask()
                let work = shared.start()
                task.expirationHandler = { work?.cancel() }
                Task {
                    await work?.value
                    task.setTaskCompleted(success: true)
                }
            }
        }
    }

    /// Asks iOS to wake the app for this when it suits the phone.
    func ask() {
        if !on { return }
        let request = BGProcessingTaskRequest(identifier: Self.background)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = .now.addingTimeInterval(3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Whether a file says which camera made it. Other apps, such as WhatsApp, take that out.
func isFromCamera(_ file: URL, video: Bool) async -> Bool {
    if video {
        let video = AVURLAsset(url: file, options: [AVURLAssetOverrideMIMETypeKey: "video/quicktime"]) // the file has no extension
        let known = (try? await video.load(.metadata)) ?? []
        return known.contains { $0.identifier == .quickTimeMetadataMake || $0.identifier == .quickTimeUserDataMake || $0.commonKey == .commonKeyMake }
    }
    guard let picture = CGImageSourceCreateWithURL(file as CFURL, nil),
          let known = CGImageSourceCopyPropertiesAtIndex(picture, 0, nil) as? [CFString: Any],
          let camera = known[kCGImagePropertyTIFFDictionary] as? [CFString: Any] else { return false }
    return (camera[kCGImagePropertyTIFFMake] as? String)?.isEmpty == false
}

/// The folder of a photo, in the phone's own time: "2026-12".
func month(_ date: Date, in zone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.year, .month], from: date)
    return String(format: "%04d-%02d", parts.year!, parts.month!)
}
