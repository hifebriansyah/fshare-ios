import Foundation
import Observation
import PhotosUI
import SwiftUI

@MainActor @Observable
final class FshareModel {
    let uploads = Uploads.shared
    private(set) var api = Server.api
    private(set) var sent = Server.sent
    let sync = Sync.shared

    private(set) var place = Place()
    /// what is in the place, or what was searched; nil until the server has answered once
    private(set) var listed: Listed?
    var files: [SharedFile]? { listed?.files }
    /// the search that `listed` is the answer to
    @ObservationIgnored private var listedFor = ""
    private(set) var online = false
    /// the last try failed (at the start neither this nor `online` is true)
    private(set) var failed = false
    /// Filters what is there at once; the server then looks in all folders.
    var query = "" { didSet { if query != oldValue { search() } } }
    @ObservationIgnored private var typing: Task<Void, Never>?

    /// the file that is open in the viewer
    var viewed: SharedFile?
    var message: String?

    init() {
        uploads.onFinished = { [weak self] file, isPrivate in
            guard let self else { return }
            sent = Server.sent
            if isPrivate == api.isPrivate, place == Place(folder: file.folder), let old = listed?.files {
                listed?.files = [file] + old.filter { $0.id != file.id }
                listed?.tag = nil
            }
            Task { await self.refresh() }
        }
    }

    /// Asks for the list every five seconds, as long as it is not cancelled.
    func watch() async {
        sync.start()
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func refresh() async {
        let api = api
        if api.loggedOut { return }
        let place = place
        let search = place.trash || place.person != nil ? "" : query.trimmingCharacters(in: .whitespaces)
        func old() -> Bool { api != self.api || place != self.place || !place.trash && place.person == nil && search != query.trimmingCharacters(in: .whitespaces) }
        do {
            let new = try await api.items(place, search: search, known: search == listedFor ? listed : nil)
            if old() { return }
            if new != listed { listed = new }
            listedFor = search
            online = true
            failed = false
            if sent != Server.sent { sent = Server.sent }
        } catch {
            if old() || Task.isCancelled { return }
            if (error as? Refused)?.status == 404, place.folder != nil || place.person != nil { return go(Place()) } // somebody removed it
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

    /// The address at home, and whether the tunnel is used instead.
    private(set) var address = Server.address
    private(set) var tunnel = Server.tunnel

    func use(tunnel: Bool) {
        if tunnel == Server.tunnel { return }
        Server.tunnel = tunnel
        restart()
    }

    func show(isPrivate: Bool) {
        if isPrivate == Server.isPrivate { return }
        Server.isPrivate = isPrivate
        restart()
    }

    /// Nil when it worked, else what went wrong.
    func login(_ code: String, _ verifier: String) async -> String? {
        do {
            let token = try await Api(base: Server.tunnelAddress).token(code, verifier)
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
        sync.turnOff()
        Server.token = nil
        restart()
        Task {
            do { try await old.logout() } catch { message = "Logged out on this phone. The server could not be told." }
        }
    }

    /// Another server, account or space: everything on the screen is of the old one.
    private func restart() {
        api = Server.api
        address = Server.address
        tunnel = Server.tunnel
        viewed = nil
        online = false
        failed = false
        go(Place())
    }

    func go(_ to: Place) {
        place = to
        listed = nil
        typing?.cancel()
        query = ""
        Task { await refresh() }
    }

    private func search() {
        typing?.cancel()
        typing = Task {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            await refresh()
        }
    }

    func send(_ picked: [URL]) {
        query = ""
        let (api, folder) = (api, place.folder)
        Task {
            for file in picked {
                let taken = await Task.detached { try? Uploads.take(file) }.value
                if let taken { uploads.send(taken.id, taken.name, to: api, folder) } else { uploads.fail(file.lastPathComponent, isPrivate: api.isPrivate, folder) }
            }
        }
    }

    func send(_ photos: [PhotosPickerItem]) {
        query = ""
        let (api, folder) = (api, place.folder)
        Task {
            for photo in photos {
                if let taken = try? await photo.loadTransferable(type: TakenPhoto.self) { uploads.send(taken.id, taken.name, to: api, folder) } else { uploads.fail("Photo", isPrivate: api.isPrivate, folder) }
            }
        }
    }

    /// A photo made with the button in the app.
    func send(_ photo: UIImage) {
        query = ""
        let (api, folder) = (api, place.folder)
        let now = Date.now.formatted(Date.VerbatimFormatStyle(format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        let name = "Photo \(now).jpg"
        Task {
            let taken = await Task.detached { () -> (id: String, name: String)? in
                let file = URL.temporaryDirectory.appending(path: name)
                defer { try? FileManager.default.removeItem(at: file) }
                guard let jpeg = photo.jpegData(compressionQuality: 0.9), (try? jpeg.write(to: file)) != nil else { return nil }
                return try? Uploads.take(file)
            }.value
            if let taken { uploads.send(taken.id, taken.name, to: api, folder) } else { uploads.fail(name, isPrivate: api.isPrivate, folder) }
        }
    }

    func newFolder(_ name: String) { change { [folder = place.folder] in try await $0.newFolder(name, in: folder) } }
    func rename(_ item: SharedFile, _ name: String) { change { try await $0.rename(item.id, name) } }
    func move(_ item: SharedFile, to folder: String?) { change { try await $0.move(item.id, to: folder) } }
    func putBack(_ item: SharedFile) { change { try await $0.putBack(item.id) } }
    func deleteForGood(_ item: SharedFile) { change { try await $0.deleteForGood(item.id) } }
    func emptyTrash() { change { try await $0.emptyTrash() } }

    func trash(_ item: SharedFile) {
        let around = Place(folder: listed?.path.dropLast().last?.id)
        change {
            try await $0.trash(item.id)
            if item.id == self.place.folder { self.go(around) }
        }
    }

    /// Nil when the server could not be asked.
    func folders() async -> [FolderPath]? {
        do { return try await api.folders() } catch {
            message = (error as? Refused)?.message ?? "Could not reach the server. Try again."
            return nil
        }
    }

    /// Nil when the server could not be asked.
    func people() async -> [Person]? {
        do { return try await api.people() } catch {
            message = (error as? Refused)?.message ?? "Could not reach the server. Try again."
            return nil
        }
    }

    func namePerson(_ id: String, _ name: String) {
        change {
            let now = try await $0.namePerson(id, name)
            if now != id, self.place.person == id { self.go(Place(person: now)) } // the name was taken, so the two became one
        }
    }

    private func change(_ what: @escaping @MainActor (Api) async throws -> Void) {
        let api = api
        Task {
            do { try await what(api) } catch { message = (error as? Refused)?.message ?? "Could not reach the server. Try again." }
            await refresh()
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
