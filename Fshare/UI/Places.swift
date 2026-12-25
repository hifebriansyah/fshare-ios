import SwiftUI

/// What a dialog is open for.
enum Acting {
    case rename(SharedFile), move(SharedFile), delete(SharedFile), newFolder, emptyTrash, people, namePerson(id: String, name: String)

    var title: String {
        switch self {
        case .rename: "Rename"
        case .move: "Move to"
        case .delete: "Delete for good?"
        case .newFolder: "New folder"
        case .emptyTrash: "Empty the trash?"
        case .people: "People"
        case .namePerson: "Who is this?"
        }
    }
}

struct Moving: Identifiable {
    let item: SharedFile
    let folders: [FolderPath]
    var id: String { item.id }
}

struct Everybody: Identifiable {
    let id = UUID()
    let people: [Person]
}

/// What can be done with a file or a folder.
struct ItemMenu<Look: View>: View {
    let model: FshareModel
    let item: SharedFile
    let onAct: (Acting) -> Void
    @ViewBuilder let look: Look

    var body: some View {
        Menu {
            if item.inTrash {
                Button("Put back") { model.putBack(item) }
                Button("Delete for good", role: .destructive) { onAct(.delete(item)) }
            } else {
                Button("Rename") { onAct(.rename(item)) }
                if !item.isFolder { Button("Move to a folder") { onAct(.move(item)) } }
                Button("Move to trash", role: .destructive) { model.trash(item) }
            }
        } label: { look }
            .buttonStyle(.plain)
            .accessibilityLabel("Rename, move or remove \(item.name)")
    }
}

/// The way back to the top, and the folders in here.
struct Places: View {
    let model: FshareModel
    let onAct: (Acting) -> Void

    var body: some View {
        let path = model.listed?.path ?? []
        let query = model.query.trimmingCharacters(in: .whitespaces)
        let folders = (model.listed?.folders ?? []).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                if let person = model.place.person {
                    quiet("All files") { model.go(Place()) }
                    slash
                    quiet("People") { onAct(.people) }
                    if let here = path.first {
                        slash
                        Text(verbatim: here.name.isEmpty ? "Who is this?" : here.name).font(.subheadline.weight(.bold)).lineLimit(1).padding(.horizontal, 10)
                        IconButton(icon: "pencil", label: "Say who this is", tint: .muted) { onAct(.namePerson(id: person, name: here.name)) }
                    }
                } else if model.place.trash || !path.isEmpty {
                    quiet("All files") { model.go(Place()) }
                    ForEach(path.dropLast()) { step in
                        slash
                        quiet(step.name) { model.go(Place(folder: step.id)) }
                    }
                    slash
                    Text(verbatim: path.last?.name ?? "Trash").font(.subheadline.weight(.bold)).lineLimit(1).padding(.horizontal, 10)
                    if let here = path.last {
                        ItemMenu(model: model, item: here, onAct: onAct) { Icon("ellipsis", size: 18).foregroundStyle(Color.muted).frame(width: 44, height: 44).contentShape(.rect) }
                    }
                }
                ForEach(folders) { folder in
                    let look = Pill(text: folder.name, icon: "folder", back: .field, ink: .ink)
                    if model.place.trash {
                        ItemMenu(model: model, item: folder, onAct: onAct) { look }
                    } else {
                        Button { model.go(Place(folder: folder.id)) } label: { look }.buttonStyle(.plain)
                    }
                }
                if model.place.trash {
                    if let listed = model.listed, !listed.files.isEmpty || !listed.folders.isEmpty { quiet("Empty trash", "trash-2") { onAct(.emptyTrash) } }
                } else if query.isEmpty, model.place.person == nil {
                    quiet("New folder", "folder-plus") { onAct(.newFolder) }
                    if model.place == Place(), model.api.isPrivate { quiet("People", "users") { onAct(.people) } }
                    if model.place == Place() { quiet("Trash", "trash-2") { model.go(Place(trash: true)) } }
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
    }

    private var slash: some View { Text(verbatim: "/").foregroundStyle(Color.muted).accessibilityHidden(true) }

    private func quiet(_ name: String, _ icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { Pill(text: name, icon: icon, back: .clear, ink: .muted) }.buttonStyle(.plain)
    }
}

/// Everybody the server found in the photos, to choose whose photos to see.
struct PeopleSheet: View {
    let model: FshareModel
    let people: [Person]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if people.isEmpty {
                    Text(verbatim: "Nobody yet. The server looks for faces in new photos, and shows who is in at least 3 of them.").foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(30)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8, alignment: .top)], spacing: 14) {
                    ForEach(people) { person in
                        Button {
                            dismiss()
                            model.go(Place(person: person.id))
                        } label: { PersonTile(api: model.api, person: person) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("People")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(.brand)
        .preferredColorScheme(.light)
        .presentationDetents([.medium, .large])
    }
}

private struct PersonTile: View {
    let api: Api
    let person: Person
    @State private var face: UIImage?

    var body: some View {
        VStack(spacing: 3) {
            Color(hex: 0xE1EAF5)
                .overlay { if let face { Image(uiImage: face).resizable().scaledToFill() } }
                .frame(width: 72, height: 72).clipShape(.circle)
            Text(verbatim: person.name.isEmpty ? "Who is this?" : person.name).font(.footnote.weight(.semibold)).lineLimit(1)
            Text(verbatim: "\(person.count) \(person.count == 1 ? "photo" : "photos")").font(.caption).foregroundStyle(Color.muted)
        }
        .foregroundStyle(Color.ink)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task { face = await Pictures.face(api, person) }
    }
}

struct MoveSheet: View {
    let model: FshareModel
    let moving: Moving
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                row(model.api.isPrivate ? "My files" : "Shared", nil)
                ForEach(moving.folders) { row($0.path, $0.id) }
            }
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(.brand)
        .preferredColorScheme(.light)
        .presentationDetents([.medium, .large])
    }

    private func row(_ name: String, _ folder: String?) -> some View {
        Button {
            model.move(moving.item, to: folder)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Icon("folder").foregroundStyle(Color.brand)
                Text(verbatim: name).foregroundStyle(Color.ink)
            }
        }
    }
}

/// Turns photo sync on and off, and says how it goes.
struct SyncBar: View {
    let sync: Sync
    @State private var asking = false
    @State private var refused = false

    var body: some View {
        HStack(spacing: 10) {
            Icon("image").foregroundStyle(Color.brand)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "Photo sync").font(.subheadline.weight(.semibold))
                Text(verbatim: status).font(.footnote).foregroundStyle(refused && !sync.on ? Color.danger : .muted).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { if sync.on { sync.turnOff() } else { asking = true } } label: { sync.on ? Pill(text: "Turn off", back: Color(hex: 0xEEF3FA), ink: .ink) : Pill(text: "Turn on") }.buttonStyle(.plain)
        }
        .padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 8))
        .background { RoundedRectangle(cornerRadius: 16).fill(.white).shadow(color: .black.opacity(0.08), radius: 2, y: 1) }
        .frame(maxWidth: 820).padding(.horizontal, 12).padding(.top, 10)
        .alert("Turn on photo sync?", isPresented: $asking) {
            Button("Turn on") { Task { refused = !(await sync.turnOn()) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: "Photos and videos from the camera and screenshots are copied to My files, the old ones and every new one. Only on Wi-Fi.\n\nNothing is ever deleted: not on this phone, and not on the server when you delete it here.\n\niOS cannot do this all the time: open fshare now and then, and keep it open the first time.")
        }
    }

    private var status: String {
        if let now = sync.sending { return "Sending \(now.number) of \(now.count). Keep fshare open." }
        return sync.on ? (sync.state.isEmpty ? "On" : sync.state) : refused ? "Allow all photos in Settings first" : "Off"
    }
}
