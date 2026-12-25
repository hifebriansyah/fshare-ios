import SwiftUI
import UniformTypeIdentifiers

/// What "fshare" in the share sheet of another app opens: it sends at once, and closes when everything has arrived.
@objc(ShareController)
final class ShareController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        let sending = Sending(items) { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let host = UIHostingController(rootView: SendingView(sending: sending))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        sending.start()
    }
}

@MainActor @Observable
private final class Sending {
    private(set) var name = ""
    private(set) var number = 0
    private(set) var part = 0.0
    private(set) var done = false
    private(set) var error: String?
    let count: Int
    let api = Server.api

    @ObservationIgnored private let items: [NSItemProvider]
    @ObservationIgnored private let close: () -> Void
    @ObservationIgnored private var task: Task<Void, Never>?

    init(_ items: [NSItemProvider], close: @escaping () -> Void) { (self.items, self.close, count) = (items, close, items.count) }

    func start() {
        error = nil
        task = Task {
            do {
                if items.isEmpty { throw Unreadable() }
                if api.loggedOut { throw LoggedOut() }
                while number < count { // after a failure it goes on with the one that failed
                    (name, part) = ("", 0)
                    let file = try await copy(items[number])
                    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                    name = uploadName(file.lastPathComponent)
                    let progress = Progress(self)
                    let (answer, response) = try await URLSession.shared.upload(for: api.upload(name), fromFile: file, delegate: progress)
                    try Api.expect([201], response, answer)
                    let sent = try JSONDecoder().decode(SharedFile.self, from: answer)
                    if !api.isPrivate { Server.sent.insert(sent.id) }
                    number += 1
                }
                done = true
                try await Task.sleep(for: .seconds(1))
                close()
            } catch {
                if Task.isCancelled { return }
                self.error = switch error {
                case let refused as Refused: refused.message
                case is LoggedOut: "Open fshare and log in first, or choose Shared there."
                case is Unreadable: "There is no file in what was shared."
                default: "Upload failed. Is the phone on the same network as \(serverName(Server.address))?"
                }
            }
        }
    }

    func cancel() {
        task?.cancel()
        close()
    }

    private struct Unreadable: Error {}
    private struct LoggedOut: Error {}

    /// The shared thing as a file in a folder of its own. A link or a piece of text becomes a text file.
    private func copy(_ item: NSItemProvider) async throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let isFile = item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        if !isFile, let text = await text(of: item) {
            let time = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian)))
            let file = folder.appending(path: "Text \(time).txt")
            try Data(text.utf8).write(to: file)
            return file
        }
        guard let type = item.registeredTypeIdentifiers.first(where: { $0 != UTType.fileURL.identifier && UTType($0)?.conforms(to: .data) == true }) ?? item.registeredTypeIdentifiers.first else { throw Unreadable() }
        let name = item.suggestedName
        return try await withCheckedThrowingContinuation { done in
            _ = item.loadFileRepresentation(forTypeIdentifier: type) { file, error in
                done.resume(with: Result {
                    guard let file else { throw error ?? Unreadable() }
                    // the suggested name often has no extension
                    let own = name.map { ($0 as NSString).pathExtension.isEmpty && !file.pathExtension.isEmpty ? "\($0).\(file.pathExtension)" : $0 }
                    let place = folder.appending(path: uploadName(own ?? file.lastPathComponent))
                    try FileManager.default.copyItem(at: file, to: place)
                    return place
                })
            }
        }
    }

    private func text(of item: NSItemProvider) async -> String? {
        if item.canLoadObject(ofClass: URL.self), let url = await object(URL.self, of: item) { return url.isFileURL ? nil : url.absoluteString }
        // a text file has a name; a piece of text has none
        if item.suggestedName == nil, item.canLoadObject(ofClass: String.self) { return await object(String.self, of: item) }
        return nil
    }

    private func object<Value: _ObjectiveCBridgeable & Sendable>(_ type: Value.Type, of item: NSItemProvider) async -> Value? where Value._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { done in _ = item.loadObject(ofClass: type) { value, _ in done.resume(returning: value) } }
    }

    private final class Progress: NSObject, URLSessionTaskDelegate {
        private let sending: Sending
        init(_ sending: Sending) { self.sending = sending }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend all: Int64) {
            Task { @MainActor [sending] in sending.part = all > 0 ? Double(sent) / Double(all) : 0 }
        }
    }
}

private struct SendingView: View {
    let sending: Sending

    var body: some View {
        VStack(spacing: 14) {
            Text(verbatim: sending.done ? "Sent" : sending.error != nil ? "Not sent" : sending.count > 1 ? "Sending \(sending.number + 1) of \(sending.count)" : "Sending").font(.headline)
            Text(verbatim: "To \(sending.api.isPrivate ? "My files" : "Shared")").font(.subheadline).foregroundStyle(.secondary)
            if let error = sending.error {
                Text(verbatim: error).foregroundStyle(.red).multilineTextAlignment(.center)
            } else {
                ProgressView(value: sending.done ? 1 : sending.part)
                Text(verbatim: sending.name.isEmpty ? " " : sending.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
            }
            HStack(spacing: 12) {
                if sending.error != nil { Button("Try again") { sending.start() }.buttonStyle(.borderedProminent) }
                if !sending.done { Button("Cancel", role: .cancel) { sending.cancel() }.buttonStyle(.bordered) }
            }
        }
        .tint(Color(red: 0.137, green: 0.392, blue: 0.91))
        .padding(24)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
