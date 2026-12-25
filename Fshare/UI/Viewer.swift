import AVKit
import QuickLook
import SwiftUI

/// A file over the whole screen.
struct Viewer: View {
    let api: Api
    let file: SharedFile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file.name).font(.headline).lineLimit(2)
                    Text(verbatim: "\(sizeLabel(file.size)) · \(file.addedAt.formatted(date: .abbreviated, time: .shortened))").font(.footnote).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SaveButton(api: api, file: file) { part in Pill(text: part.map { "\(Int($0 * 100))%" } ?? "Download", icon: "download") }
                IconButton(icon: "x", label: "Close", tint: .ink, back: Color(hex: 0xEEF3FA)) { dismiss() }
            }
            .padding(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 8))
            content.frame(maxWidth: .infinity, maxHeight: .infinity).background(file.kind == .video ? .black : Color(hex: 0xF0F4FA))
        }
        .background(.white)
        .foregroundStyle(Color.ink)
        .tint(.brand)
    }

    @ViewBuilder
    private var content: some View {
        if file.size == 0 {
            Note("This file is empty.")
        } else {
            switch file.kind {
            case .text: TextPreview(api: api, file: file)
            case .image, .pdf: DocumentPreview(api: api, file: file)
            case .video: MediaPreview(api: api, file: file)
            case .audio:
                VStack(spacing: 0) {
                    MediaPreview(api: api, file: file).frame(height: 180)
                    TranscriptView(api: api, file: file)
                }
            case .other: Note("There is no preview for this kind of file. Download it to open it on this phone.")
            }
        }
    }
}

/// What is said in a recording. The server writes it down once and keeps it; until then the beginning is shown.
private struct TranscriptView: View {
    let api: Api
    let file: SharedFile
    @State private var text = ""
    @State private var state = "Looking for the text…"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: state).font(.footnote).foregroundStyle(Color.muted)
                Text(verbatim: text).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .background(.white)
        .task {
            while !Task.isCancelled {
                do {
                    let now = try await api.transcript(file.id)
                    text = now.text
                    state = !now.done ? "Writing down what is said. The first time this takes about four times as long as the recording."
                        : now.text.isEmpty ? "Nobody says anything in this recording." : "What is said"
                    if now.done { return }
                    try await Task.sleep(for: .seconds(4))
                } catch let error as Refused {
                    state = error.message
                    return
                } catch {
                    if Task.isCancelled { return }
                    state = "Could not reach the server. Trying again…"
                    try? await Task.sleep(for: .seconds(8))
                }
            }
        }
    }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    static var loading: Note { Note("Loading preview…") }
    static var failure: Note { Note("This preview could not be opened. You can still download the file.") }

    var body: some View { Text(verbatim: text).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(30) }
}

private struct TextPreview: View {
    private static let max = 256 * 1024
    let api: Api
    let file: SharedFile
    /// line by line, so a long file scrolls well
    @State private var lines: Result<[String], any Error>?

    var body: some View {
        switch lines {
        case nil:
            Note.loading.task {
                do { lines = .success(try await api.text(file.id, max: Self.max).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)) } catch { lines = .failure(error) }
            }
        case .failure: Note.failure
        case let .success(lines):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $1.isEmpty ? " " : $1).font(.footnote.monospaced()) }
                    if file.size > Self.max { Note("Showing the first 256 KB.").frame(maxWidth: .infinity) }
                }
                .textSelection(.enabled)
                .padding(14)
            }
            .background(.white)
        }
    }
}

/// Pictures and PDFs, shown by iOS's own Quick Look (pinch or tap twice to look closer).
private struct DocumentPreview: View {
    let api: Api
    let file: SharedFile
    @State private var place: Result<URL, any Error>?

    var body: some View {
        switch place {
        case nil:
            Note.loading.task {
                do { place = .success(try await Download.run(api.preview(file.id), name: file.name) { _ in }) } catch { if !Task.isCancelled { place = .failure(error) } }
            }
        case .failure: Note.failure
        case let .success(url):
            if QLPreviewController.canPreview(url as NSURL) {
                QuickLook(url: url).onDisappear { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            } else {
                Note.failure
            }
        }
    }
}

private struct QuickLook: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
    func makeCoordinator() -> Source { Source(url) }

    final class Source: QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
}

/// Video and sound, played while they come in.
private struct MediaPreview: View {
    let api: Api
    let file: SharedFile
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        Group {
            if failed { Note.failure.background(Color(hex: 0xF0F4FA)) } else if let player { VideoPlayer(player: player) } else { Color.clear }
        }
        .task {
            let video = Pictures.video(api, file)
            do {
                guard try await video.load(.isPlayable) else { return failed = true }
            } catch {
                if !Task.isCancelled { failed = true }
                return
            }
            try? AVAudioSession.sharedInstance().setCategory(.playback) // also with the phone on silent: it was asked for
            let player = AVPlayer(playerItem: AVPlayerItem(asset: video))
            self.player = player
            player.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
