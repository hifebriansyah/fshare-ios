import Foundation
import Observation
import PhotosUI
import SwiftUI

@MainActor @Observable
final class FshareModel {
    let uploads = Uploads.shared
    private(set) var api = Server.api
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
        uploads.onFinished = { [weak self] file, isPrivate in
            guard let self else { return }
            sent = Server.sent
            if isPrivate == api.isPrivate { files = [file] + (files ?? []).filter { $0.id != file.id } }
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
        if api.loggedOut { return }
        let before = Server.sent
        do {
            let list = try await api.list()
            if api != self.api { return }
            if list != files { files = list }
            online = true
            failed = false
            if api.isPrivate { return }
            // files that are gone are forgotten; an upload that finished meanwhile may not be in this list yet
            let gone = before.subtracting(list.map(\.id))
            if !gone.isEmpty { Server.sent.subtract(gone) }
            if sent != Server.sent { sent = Server.sent }
        } catch {
            if api != self.api || Task.isCancelled { return }
            if (error as? Refused)?.loggedOut == true {
                Server.token = nil
                return restart()
            }
            online = false
            failed = true
        }
    }

    func changeServer(_ address: String) {
        if address == Server.address { return }
        Server.address = address
        restart()
    }

    func show(isPrivate: Bool) {
        if isPrivate == Server.isPrivate { return }
        Server.isPrivate = isPrivate
        query = ""
        restart()
    }

    /// Nil when it worked, else what went wrong.
    func login(_ name: String, _ password: String) async -> String? {
        do {
            let token = try await Api(base: Server.address).login(name, password)
            Server.token = token
            if Server.token != token { return "This phone could not save the login." }
            restart()
            return nil
        } catch {
            return (error as? Refused)?.message ?? "Could not reach the server. Try again."
        }
    }

    func logout() {
        let old = api
        Server.token = nil
        restart()
        Task {
            do { try await old.logout() } catch { message = "Logged out on this phone. The server could not be told." }
        }
    }

    /// Another server, account or space: everything on the screen is of the old one.
    private func restart() {
        api = Server.api
        files = nil
        viewed = nil
        online = false
        failed = false
        Task { await refresh() }
    }

    func send(_ picked: [URL]) {
        query = ""
        let api = api
        Task {
            for file in picked {
                let taken = await Task.detached { try? Uploads.take(file) }.value
                if let taken { uploads.send(taken.id, taken.name, to: api) } else { uploads.fail(file.lastPathComponent, isPrivate: api.isPrivate) }
            }
        }
    }

    func send(_ photos: [PhotosPickerItem]) {
        query = ""
        let api = api
        Task {
            for photo in photos {
                if let taken = try? await photo.loadTransferable(type: TakenPhoto.self) { uploads.send(taken.id, taken.name, to: api) } else { uploads.fail("Photo", isPrivate: api.isPrivate) }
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
