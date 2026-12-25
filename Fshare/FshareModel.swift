import Foundation
import Observation
import PhotosUI
import SwiftUI

@MainActor @Observable
final class FshareModel {
    let uploads = Uploads.shared
    private(set) var api = Api(base: Server.address)
    private(set) var sent = Server.sent

    /// newest first; nil until the server has answered once
    private(set) var files: [SharedFile]?
    private(set) var online = false
    /// the last try failed (at the start neither this nor `online` is true)
    private(set) var failed = false
    var query = ""

    /// the file that is open in the viewer
    var viewed: SharedFile?
    var message: String?

    init() {
        uploads.onFinished = { [weak self] file in
            guard let self else { return }
            sent = Server.sent
            files = [file] + (files ?? []).filter { $0.id != file.id }
            Task { await self.refresh() }
        }
    }

    /// Asks for the list every five seconds, as long as it is not cancelled.
    func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func refresh() async {
        let api = api
        let before = Server.sent
        do {
            let list = try await api.list()
            if api != self.api { return }
            if list != files { files = list }
            online = true
            failed = false
            // files that are gone are forgotten; an upload that finished meanwhile may not be in this list yet
            let gone = before.subtracting(list.map(\.id))
            if !gone.isEmpty { Server.sent.subtract(gone) }
            if sent != Server.sent { sent = Server.sent }
        } catch {
            if api != self.api || Task.isCancelled { return }
            online = false
            failed = true
        }
    }

    func changeServer(_ address: String) {
        if address == Server.address { return }
        Server.address = address
        api = Api(base: address)
        files = nil
        online = false
        failed = false
        Task { await refresh() }
    }

    func send(_ picked: [URL]) {
        query = ""
        Task {
            for file in picked {
                let taken = await Task.detached { try? Uploads.take(file) }.value
                if let taken { uploads.send(taken.id, taken.name) } else { uploads.fail(file.lastPathComponent) }
            }
        }
    }

    func send(_ photos: [PhotosPickerItem]) {
        query = ""
        Task {
            for photo in photos {
                if let taken = try? await photo.loadTransferable(type: TakenPhoto.self) { uploads.send(taken.id, taken.name) } else { uploads.fail("Photo") }
            }
        }
    }

    func remove(_ file: SharedFile) {
        Task {
            do {
                try await api.remove(file.id)
                files?.removeAll { $0.id == file.id }
                await refresh()
            } catch {
                message = "Could not remove \(file.name)"
            }
        }
    }
}

/// A photo or video of the library, copied at once: its file is only there for a moment.
private struct TakenPhoto: Transferable {
    let id, name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie, importing: take)
        FileRepresentation(importedContentType: .image, importing: take)
    }

    @Sendable private static func take(_ file: ReceivedTransferredFile) throws -> TakenPhoto {
        let (id, name) = try Uploads.take(file.file)
        return TakenPhoto(id: id, name: name)
    }
}
