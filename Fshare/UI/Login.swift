import AuthenticationServices
import SwiftUI

/// What is shown while nobody is logged in: in "My files", and through the tunnel everywhere.
struct Login: View {
    let model: FshareModel
    @State private var error: String?
    @State private var busy = false
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: model.api.isPrivate ? "Log in to see your files" : "Log in to see the files").font(.headline)
                Text(verbatim: model.api.isPrivate ? "Only you can see what is in My files." : "Through the tunnel the shared files need a login too.").font(.footnote).foregroundStyle(Color.muted)
                if let error { Text(verbatim: error).font(.footnote).foregroundStyle(Color.danger) }
                Button { Task { await login() } } label: { Pill(text: busy ? "Logging in…" : "Sign in with Google") }.buttonStyle(.plain).disabled(busy).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(20)
            .background { RoundedRectangle(cornerRadius: 20).fill(.white).shadow(color: .black.opacity(0.08), radius: 4, y: 2) }
            .frame(maxWidth: 340).padding(24).frame(maxWidth: .infinity)
        }
    }

    private func login() async {
        busy = true
        error = nil
        defer { busy = false }
        let start = SignIn()
        do {
            let answer = try await browser.authenticate(using: start.page, callbackURLScheme: "fshare")
            guard let code = start.code(in: answer) else { return error = "This login is too old. Try again." }
            error = await model.login(code, start.verifier)
        } catch let no as ASWebAuthenticationSessionError where no.code == .canceledLogin {
            // closed by the person
        } catch {
            self.error = "The login page could not be opened. Try again."
        }
    }
}
