import PhotosUI
import SwiftUI

/// The whole app: the header, the files with the newest at the bottom and under them what is on its way, and the bar to send.
struct History: View {
    @State private var model = FshareModel()
    @State private var changing = false
    @State private var pickingFiles = false
    @State private var pickingPhotos = false
    @State private var takingPhoto = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var acting: Acting?
    @State private var moving: Moving?
    @State private var people: Everybody?
    @State private var name = ""
    /// whether the end is on the screen
    @State private var latest = true
    @State private var height: CGFloat = 0
    @Environment(\.scenePhase) private var phase

    private static let end = "end"

    /// how high the history is, and how much of it is below what is on the screen
    private struct Spot: Equatable { let height, below: CGFloat }

    var body: some View {
        let days = timeline(model.files ?? [], query: model.query)
        let uploads = model.uploads.list.filter { $0.isPrivate == model.api.isPrivate && !model.place.trash && model.place.person == nil && $0.folder == model.place.folder }
        framed(ScrollViewReader { page in
            GeometryReader { area in
                ScrollView {
                    list(days, uploads)
                        .padding(12)
                        .frame(maxWidth: 844).frame(maxWidth: .infinity)
                        .onGeometryChange(for: Spot.self) { Spot(height: $0.size.height, below: $0.frame(in: .scrollView).maxY - area.size.height) } action: { new in
                            defer { height = new.height }
                            if new.height != height, latest { // a file came in, or its bubble grew: whoever is at the end stays there
                                Task { page.scrollTo(Self.end, anchor: .bottom) }
                            } else {
                                latest = new.below < 150
                            }
                        }
                }
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
                .overlay { if days.isEmpty, uploads.isEmpty { empty } }
                .overlay(alignment: .bottom) {
                    if !latest {
                        Button { withAnimation { page.scrollTo(Self.end, anchor: .bottom) } } label: { Pill(text: "Jump to latest", icon: "arrow-down", back: .white, ink: Color(hex: 0x1558CF)) }
                            .buttonStyle(.plain).shadow(color: .black.opacity(0.15), radius: 4, y: 2).padding(.bottom, 6)
                    }
                }
            }
            // the own upload, and a new search, start at the end
            .onChange(of: uploads.last?.id) { if uploads.last != nil { page.scrollTo(Self.end, anchor: .bottom) } }
            .onChange(of: model.query) { page.scrollTo(Self.end, anchor: .bottom) }
        })
        .task(id: phase) { if phase == .active { await model.watch() } }
        .onChange(of: phase) { if phase == .background { model.sync.ask() } }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case let .success(files) = $0 { model.send(files) } }
        // like a browser: photos are handed over in a form every device can show (JPEG)
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, selectionBehavior: .ordered, preferredItemEncoding: .compatible)
        .onChange(of: photos) {
            if !photos.isEmpty { model.send(photos) }
            photos = []
        }
        .fullScreenCover(isPresented: $takingPhoto) { Camera { model.send($0) }.ignoresSafeArea() }
        .fullScreenCover(item: $model.viewed) { Viewer(api: model.api, file: $0).preferredColorScheme(.light) }
        .sheet(isPresented: $changing) { AddressSheet(model: model) }
        .sheet(item: $people) { PeopleSheet(model: model, people: $0.people) }
        .sheet(item: $moving) { MoveSheet(model: model, moving: $0) }
        .alert(acting?.title ?? "", isPresented: Binding { acting != nil } set: { if !$0 { acting = nil } }, presenting: acting) { now in
            switch now {
            case let .rename(item):
                TextField("Name", text: $name)
                Button("Save") { if let new = typed, new != item.name { model.rename(item, new) } }
            case .newFolder:
                TextField("Name", text: $name)
                Button("Save") { if let new = typed { model.newFolder(new) } }
            case let .namePerson(id, old):
                TextField("Name", text: $name)
                Button("Save") { if let new = typed, new != old { model.namePerson(id, new) } }
            case let .delete(item): Button("Delete", role: .destructive) { model.deleteForGood(item) }
            case .emptyTrash: Button("Empty", role: .destructive) { model.emptyTrash() }
            case .move, .people: EmptyView()
            }
            Button("Cancel", role: .cancel) {}
        } message: { now in
            switch now {
            case let .delete(item): Text(verbatim: "\(item.name) is deleted\(item.isFolder ? " with everything in it" : ""). This cannot be undone.")
            case .emptyTrash: Text(verbatim: "Everything in it is deleted\(model.api.isPrivate ? "" : " for everyone"). This cannot be undone.")
            default: EmptyView()
            }
        }
        .alert(model.message ?? "", isPresented: Binding { model.message != nil } set: { if !$0 { model.message = nil } }) { Button("OK") {} }
    }

    private var typed: String? {
        let new = name.trimmingCharacters(in: .whitespaces)
        return new.isEmpty ? nil : new
    }

    private func act(_ what: Acting) {
        switch what {
        case let .move(item): Task { if let folders = await model.folders() { moving = Moving(item: item, folders: folders) } }
        case .people: Task { if let found = await model.people() { people = Everybody(people: found) } }
        case let .rename(item):
            name = item.name
            acting = what
        case let .namePerson(_, old):
            name = old
            acting = what
        default:
            name = ""
            acting = what
        }
    }

    private func framed(_ history: some View) -> some View {
        Group { if model.api.loggedOut { Login(model: model) } else { history } }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Header(model: model, onAddress: { changing = true }, onAct: act)
                    if model.api.isPrivate, !model.api.loggedOut, model.place == Place(), model.query.isEmpty { SyncBar(sync: model.sync) }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !model.api.loggedOut, !model.place.trash, model.place.person == nil { sendBar } }
            .background { Color.sky.overlay { Image("doodles").resizable(resizingMode: .tile) }.ignoresSafeArea().accessibilityHidden(true) }
            .foregroundStyle(Color.ink)
            .tint(.brand)
    }

    private func list(_ days: [FileDay], _ uploads: [Upload]) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(days) { day in
                Text(verbatim: day.label).font(.footnote.weight(.semibold)).foregroundStyle(Color(hex: 0x506682)).padding(.horizontal, 14).padding(.vertical, 5)
                    .background(.white, in: .capsule).shadow(color: .black.opacity(0.08), radius: 1, y: 1).padding(.top, 10).accessibilityAddTraits(.isHeader)
                ForEach(day.files) { file in
                    Message(own: isOwn(file)) {
                        ItemMenu(model: model, item: file, onAct: act) { Icon("ellipsis", size: 20).foregroundStyle(Color(hex: 0x5A7192)).frame(width: 44, height: 44).contentShape(.rect) }
                    } bubble: {
                        FileBubble(api: model.api, file: file, own: isOwn(file)) { model.viewed = file }
                    }
                }
            }
            ForEach(uploads) { upload in
                Message(own: true) {
                    IconButton(icon: "x", label: upload.error == nil ? "Cancel upload" : "Dismiss failed upload") { model.uploads.drop(upload) }
                } bubble: {
                    UploadBubble(upload: upload)
                }
            }
            Color.clear.frame(height: 1).id(Self.end)
        }
    }

    private func isOwn(_ file: SharedFile) -> Bool { model.api.isPrivate || model.sent.contains(file.id) }

    private var sendBar: some View {
        HStack(spacing: 9) {
            sendMenu {
                HStack(spacing: 9) {
                    Icon("paperclip")
                    Text(verbatim: "Send files").font(.subheadline).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.muted)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel("Send files")
            IconButton(icon: "camera", label: "Take a photo") {
                if Camera.available { takingPhoto = true } else { model.message = "There is no camera on this device" }
            }
            sendMenu { Pill(text: "Choose files", icon: "plus").fixedSize() }.fixedSize()
        }
        .padding(EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 6))
        .background(.white, in: .capsule)
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        .frame(maxWidth: 820)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func sendMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            Button("Files") { pickingFiles = true }
            Button("Photos and videos") { pickingPhotos = true }
        } label: { label() }
    }

    @ViewBuilder
    private var empty: some View {
        let lost = model.files == nil
        let address = model.api.base.components(separatedBy: "://").last!
        let searching = !lost && !model.query.trimmingCharacters(in: .whitespaces).isEmpty
        let trash = model.place.trash
        let folder = model.place.folder != nil
        if lost ? model.failed : !trash || model.listed?.folders.isEmpty != false { // else the first answer is still on its way
            VStack(spacing: 4) {
                Icon(lost ? "server" : "logo", size: 30).foregroundStyle(Color.brand).frame(width: 62, height: 62).background(.white, in: .rect(cornerRadius: 20)).padding(.bottom, 10)
                Text(verbatim: lost ? "Can't reach the server" : searching ? "No matching files" : trash ? "The trash is empty" : model.place.person != nil ? "No photos" : folder ? "No files in this folder" : "No files yet").font(.headline).foregroundStyle(Color(hex: 0x223D62))
                Text(verbatim: lost && model.tunnel ? "Nothing answers at fshare.situs.id. The phone and the server both need internet." : lost ? "Nothing answers at \(address). The phone has to be on the same network, and fshare has to be switched on in Settings › Privacy & Security › Local Network."
                    : searching ? "Try a different file name." : trash ? "What you remove stays here for 30 days." : model.place.person != nil ? "The photos of this person are gone." : folder ? "Files you send now go in here." : model.api.isPrivate ? "Files you send here are only for you." : "Send a file to start your history.")
                    .foregroundStyle(Color(hex: 0x4C6588)).multilineTextAlignment(.center).frame(maxWidth: 330)
                if lost, !model.tunnel { Button { changing = true } label: { Pill(text: "Change address") }.buttonStyle(.plain).padding(.top, 14) }
            }
            .padding(24)
        }
    }
}

private struct Header: View {
    @Bindable var model: FshareModel
    let onAddress: () -> Void
    let onAct: (Acting) -> Void

    var body: some View {
        VStack(spacing: 6) {
            top
            HStack(spacing: 4) {
                space("Shared", isPrivate: false)
                space("My files", isPrivate: true)
                Spacer()
                if model.api.needsLogin, !model.api.loggedOut {
                    Button { model.logout() } label: { Icon("log-out", size: 20).foregroundStyle(Color.muted).frame(width: 40, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Log out")
                }
                HStack(spacing: 0) {
                    route("Local", tunnel: false)
                    route("Tunnel", tunnel: true)
                }
                .padding(3).background(Color.field, in: .capsule)
            }
            if !model.api.loggedOut { Places(model: model, onAct: onAct).padding(.horizontal, -12) }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: 844).frame(maxWidth: .infinity)
        .background { Color.white.shadow(color: .black.opacity(0.1), radius: 3, y: 1).ignoresSafeArea() }
    }

    /// One half of the switch between the home network and the internet.
    private func route(_ name: String, tunnel: Bool) -> some View {
        let chosen = model.tunnel == tunnel
        return Button { model.use(tunnel: tunnel) } label: {
            Text(verbatim: name).font(.footnote.weight(.semibold)).lineLimit(1).fixedSize().foregroundStyle(chosen ? Color(hex: 0x1558CF) : .muted)
                .padding(.horizontal, 10).frame(minHeight: 38).background(chosen ? .white : .clear, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func space(_ name: String, isPrivate: Bool) -> some View {
        let chosen = model.api.isPrivate == isPrivate
        return Button { model.show(isPrivate: isPrivate) } label: { Pill(text: name, back: chosen ? Color(hex: 0xE9F2FF) : .clear, ink: chosen ? Color(hex: 0x1558CF) : .muted) }
            .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var top: some View {
        HStack(spacing: 8) {
            Button(action: onAddress) {
                HStack(spacing: 9) {
                    Icon("logo", size: 26).foregroundStyle(.white).frame(width: 39, height: 39)
                        .background(LinearGradient(colors: [Color(hex: 0x508DFF), Color(hex: 0x205BE3)], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "fshare").font(.headline)
                        HStack(spacing: 6) {
                            Circle().fill(Color(hex: model.online ? 0x20B579 : 0xE39B34)).frame(width: 8, height: 8)
                            Text(verbatim: status).font(.footnote).foregroundStyle(Color.muted).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes the server address")
            HStack(spacing: 7) {
                Icon("search", size: 17).foregroundStyle(Color.muted)
                TextField("Search files", text: $model.query).font(.subheadline).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Icon("x", size: 17).foregroundStyle(Color.muted).frame(width: 32, height: 40).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityLabel("Clear the search")
                }
            }
            .padding(.leading, 11).padding(.trailing, 4).frame(maxWidth: 200, minHeight: 40).background(Color.field, in: .capsule).overlay { Capsule().strokeBorder(Color(hex: 0xE7EDF5)) }
        }
    }

    private var status: String {
        let count = model.files?.count ?? 0
        if model.api.loggedOut { return "\(serverName(model.address)) · logged out" }
        return model.online ? "\(serverName(model.address)) · \(count) \(count == 1 ? "file" : "files")" : model.failed ? "Reconnecting…" : "Connecting…"
    }
}

/// Own files are on the right, with the button on their left.
private struct Message<Side: View, Bubble: View>: View {
    let own: Bool
    @ViewBuilder let side: Side
    @ViewBuilder let bubble: Bubble

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if own {
                Spacer(minLength: 0)
                side
            }
            bubble.padding(5).background(own ? Color.own : .white, in: shape).clipShape(shape).shadow(color: .black.opacity(0.08), radius: 1, y: 1).frame(maxWidth: 354)
            if !own {
                side
                Spacer(minLength: 0)
            }
        }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 19, bottomLeadingRadius: own ? 19 : 5, bottomTrailingRadius: own ? 5 : 19, topTrailingRadius: 19)
    }
}

private struct FileBubble: View {
    let api: Api
    let file: SharedFile
    let own: Bool
    let onOpen: () -> Void
    @State private var photo: UIImage?
    @State private var poster: Poster?

    var body: some View {
        VStack(spacing: 0) {
            if file.hasThumbnail { // its place is kept, so the list does not jump when it comes
                Color(hex: own ? 0xE4F0FF : 0xEEF3FA).aspectRatio(1.42, contentMode: .fit)
                    .overlay(alignment: .top) { if let photo { Image(uiImage: photo).resizable().scaledToFill().allowsHitTesting(false) } }.clipShape(.rect(cornerRadius: 15))
            }
            if file.kind == .video, file.size > 0 { video }
            HStack(spacing: 9) {
                if !file.hasThumbnail { Tile(kind: file.kind, own: own) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: file.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(verbatim: "\(sizeLabel(file.size)) · \(file.addedAt.formatted(date: .omitted, time: .shortened))").font(.footnote).foregroundStyle(own ? Color.ownMuted : .muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SaveButton(api: api, file: file) { part in
                    Group { if let part { ProgressRing(part: part) } else { Icon("download") } }
                        .foregroundStyle(Color.brand).frame(width: 40, height: 40).background(own ? .white.opacity(0.75) : Color(hex: 0xEDF4FF), in: .circle).frame(width: 44, height: 44)
                }
            }
            .padding(EdgeInsets(top: 6, leading: 7, bottom: 6, trailing: 4)).frame(minHeight: 60)
        }
        .contentShape(.rect)
        .onTapGesture(perform: onOpen)
        .accessibilityAction(named: "View", onOpen)
        .task(id: file) { // not only its id: the answer to an upload does not say yet what kind it is
            if file.hasThumbnail { photo = await Pictures.thumbnail(api, file) }
            if file.kind == .video, file.size > 0 { poster = await Pictures.poster(api, file) }
        }
    }

    private var video: some View {
        Color(hex: 0x101B30).aspectRatio(16 / 9, contentMode: .fit)
            .overlay { if let frame = poster?.frame { Image(uiImage: frame).resizable().scaledToFit() } }
            .overlay { Icon("play", size: 24).foregroundStyle(.white).frame(width: 56, height: 56).background(Color(hex: 0x0C193A).opacity(0.72), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.5)) } }
            .overlay(alignment: .bottomTrailing) {
                if let seconds = poster?.seconds, seconds > 0 {
                    Text(verbatim: durationLabel(seconds)).font(.caption.monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2).background(.black.opacity(0.75), in: .rect(cornerRadius: 6)).padding(8)
                }
            }
            .clipShape(.rect(cornerRadius: 14))
    }
}

private struct UploadBubble: View {
    let upload: Upload

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: upload.name).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(verbatim: upload.error ?? (upload.started ? "Uploading \(Int(upload.progress * 100))%" : "Queued")).font(.footnote.monospacedDigit()).foregroundStyle(upload.error == nil ? Color.ownMuted : .danger)
            if upload.error == nil { ProgressView(value: upload.progress).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
    }
}

private struct AddressSheet: View {
    let model: FshareModel
    @State private var text: String
    @State private var wrong = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: FshareModel) {
        self.model = model
        _text = State(initialValue: model.address.hasPrefix("http://") ? String(model.address.dropFirst(7)) : model.address)
    }

    var body: some View {
        NavigationStack {
            Form {
                SwiftUI.Section {
                    TextField("Server address", text: $text).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done).focused($focused).onSubmit(save)
                        .onChange(of: text) { wrong = false }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if wrong { Text(verbatim: "This is not an address. Example: mf-asus.local:3004").foregroundStyle(Color.danger) }
                        Text(verbatim: "For Local: the computer that runs fshare, on your own network. If its name does not work on this phone, use its IP address.")
                    }
                }
            }
            .navigationTitle("Server address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .tint(.brand)
        .preferredColorScheme(.light)
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }

    private func save() {
        guard let address = serverAddress(text) else { return wrong = true }
        model.changeServer(address)
        dismiss()
    }
}
