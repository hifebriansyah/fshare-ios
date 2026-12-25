import SwiftUI

/// What "My files" shows while nobody is logged in.
struct Login: View {
    let model: FshareModel
    @State private var name = ""
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focus: Field?

    private enum Field { case name, password }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: "Log in to see your files").font(.headline)
                Text(verbatim: "Only you can see what is in My files.").font(.footnote).foregroundStyle(Color.muted)
                TextField("Name", text: $name).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus, equals: .name).submitLabel(.next).onSubmit { focus = .password }.modifier(Box())
                SecureField("Password", text: $password).textContentType(.password)
                    .focused($focus, equals: .password).submitLabel(.go).onSubmit(login).modifier(Box())
                if let error { Text(verbatim: error).font(.footnote).foregroundStyle(Color.danger) }
                Button(action: login) { Pill(text: busy ? "Logging in…" : "Log in") }.buttonStyle(.plain).disabled(busy).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(20)
            .background { RoundedRectangle(cornerRadius: 20).fill(.white).shadow(color: .black.opacity(0.08), radius: 4, y: 2) }
            .frame(maxWidth: 340).padding(24).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private struct Box: ViewModifier {
        func body(content: Content) -> some View {
            content.padding(.horizontal, 13).frame(minHeight: 46).background(Color.field, in: .rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(hex: 0xD5DFEB)) }
        }
    }

    private func login() {
        if busy { return }
        if name.isEmpty || password.isEmpty { return error = "Type your name and password." }
        busy = true
        error = nil
        Task {
            error = await model.login(name, password)
            busy = false
        }
    }
}
