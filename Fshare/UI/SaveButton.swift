import SwiftUI

/// Gets the file and then shows iOS's own sheet: save it to Files or Photos, or hand it to another app. A second tap stops it.
struct SaveButton<Look: View>: View {
    let api: Api
    let file: SharedFile
    /// what the button looks like; it gets the part that is here (0 to 1) while the file is coming
    @ViewBuilder let look: (Double?) -> Look
    @State private var part: Double?
    @State private var task: Task<Void, Never>?
    @State private var ready: Ready?
    @State private var failed = false

    private struct Ready: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        Button {
            if let task { task.cancel() } else { task = Task { await get() } }
        } label: { look(part).contentShape(.rect) }
            .buttonStyle(.plain)
            .accessibilityLabel(part == nil ? "Download \(file.name)" : "Stop the download")
            .sheet(item: $ready) { file in
                ShareSheet(url: file.url) { ready = nil }.presentationDetents([.medium, .large]).ignoresSafeArea()
                    .onDisappear { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
            }
            .alert("Could not download \(file.name)", isPresented: $failed) { Button("OK") {} }
    }

    private func get() async {
        part = 0
        defer { (part, task) = (nil, nil) }
        do { ready = Ready(url: try await Download.run(api.file(file.id), name: file.name) { part = $0 }) } catch { failed = !Task.isCancelled }
    }
}

enum Download {
    /// Into a folder of its own in the temporary files, under its own name; whoever gets it removes the folder.
    static func run(_ url: URL, name: String, onProgress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let watcher = Watcher(onProgress)
        let (file, response) = try await URLSession.shared.download(for: URLRequest(url: url, timeoutInterval: 60), delegate: watcher)
        try Api.expect([200], response, Data())
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appending(path: uploadName(name).replacingOccurrences(of: ":", with: "_"))
        try FileManager.default.moveItem(at: file, to: place)
        return place
    }

    private final class Watcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let onProgress: @MainActor (Double) -> Void
        private var watch: NSKeyValueObservation?

        init(_ onProgress: @escaping @MainActor (Double) -> Void) { self.onProgress = onProgress }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let onProgress = onProgress
            watch = task.progress.observe(\.fractionCompleted) { progress, _ in
                let part = progress.fractionCompleted
                Task { @MainActor in onProgress(part) }
            }
        }
    }
}

struct ProgressRing: View {
    let part: Double

    var body: some View {
        Circle().stroke(.quaternary, lineWidth: 3).overlay { Circle().trim(from: 0, to: max(0.04, part)).stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }
            .frame(width: 22, height: 22)
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onDone: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in if completed { onDone() } }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
