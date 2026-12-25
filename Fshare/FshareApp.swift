import SwiftUI

@main
struct FshareApp: App {
    init() { Sync.register() }

    var body: some Scene {
        WindowGroup { History().preferredColorScheme(.light) } // like the web page, which has one theme only
            .backgroundTask(.urlSession(Uploads.session)) { // iOS woke the app because uploads ended: their results come in now
                await MainActor.run { _ = Uploads.shared }
                try? await Task.sleep(for: .seconds(2))
            }
    }
}
