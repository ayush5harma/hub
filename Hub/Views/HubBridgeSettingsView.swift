import SwiftUI
import HubCore

/// The hub address and app token (kept in this app's own keychain), a connection test, and the
/// terms masked out of statement text before it is sent.
struct HubBridgeSettingsView: View {
    @Environment(CardsStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var url = ""
    @State private var token = ""
    @State private var hasToken = false
    @State private var busy = false
    @State private var status: String?
    @State private var error: String?
    @State private var newTerm = ""
    @State private var loaded = false
    @State private var removing = false

    var body: some View {
        List {
            Section {
                HubFieldRow(title: "Address") {
                    TextField("Hub address", text: $url, prompt: Text(HubFieldText.notSet))
                        .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("bridge.url")
                }
                HubFieldRow(title: "App token") {
                    SecureField("App token", text: $token, prompt: Text(hasToken ? "Saved · type to replace" : HubFieldText.notSet))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("bridge.token")
                }
                Button("Save", systemImage: "lock") { save() }
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("bridge.save")
                Button("Test connection", systemImage: "antenna.radiowaves.left.and.right") { test() }
                    .disabled(busy)
                    .accessibilityIdentifier("bridge.test")
            } header: {
                Text("Hub")
            } footer: {
                Text("The token is the hub's BRIDGE_APP_TOKEN: it opens only the app routes, never the browser. Both are kept in this app's own keychain on this \(HubDevice.phone). Only https addresses are accepted\(HubBridgeConfig.allowsLoopbackHTTP ? "; this test build also accepts http://127.0.0.1 for a hub on this Mac" : "").")
            }
            if busy { Section { ProgressView("Checking…") } }
            if let status { Section("Result") { Text(status).accessibilityIdentifier("bridge.status") } }
            if let error { Section("Could not complete") { Text(error).foregroundStyle(HubTheme.cautionText).accessibilityIdentifier("bridge.error") } }
            Section {
                ForEach(store.workspace.maskTerms, id: \.self) { term in Text(term) }
                    .onDelete { offsets in
                        var terms = store.workspace.maskTerms
                        terms.remove(atOffsets: offsets)
                        attempt { try store.setMaskTerms(terms) }
                    }
                // Side by side at accessibility sizes, the prompt shrank until it could not be read.
                (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())) {
                    TextField("New masked term", text: $newTerm, prompt: Text("Add a name or address line"))
                        .accessibilityIdentifier("bridge.newTerm")
                    Button("Add") {
                        attempt { try store.setMaskTerms(store.workspace.maskTerms + [newTerm]) }
                        newTerm = ""
                    }
                    .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Masked before sending")
            } footer: {
                Text("Before statement text leaves the \(HubDevice.phone), each term becomes [MASKED], card numbers and other numbers of 9 or more digits keep only their last 4, and PAN and e-mail addresses are taken out. The PDF itself never leaves.")
            }
            Section {
                Button("Remove the hub settings", role: .destructive) { removing = true }
                    .confirmationDialog("Remove the hub settings?", isPresented: $removing, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            attempt {
                                try HubBridgeSettings.clear()
                                try HubBackupService.engine.forget(.bridge)
                                url = ""; token = ""; hasToken = false; status = "Removed."
                            }
                        }
                        .accessibilityIdentifier("finance.bridge.confirmRemove")
                    } message: {
                        Text("The address and the app token come off this \(HubDevice.phone), and you will need the token again to reconnect.")
                    }
            }
        }
        .hubReadableList()
        .navigationTitle("Hub connection")
        .accessibilityIdentifier("bridge.settings")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let saved = HubBridgeSettings.load()
            url = saved.url
            hasToken = saved.hasToken
            // Filled in, not saved: the address is kept only when the person saves it with a token.
            if url.isEmpty, let suggested = HubProfileSuggestion.current?.address {
                url = suggested
                status = "The address came from your profile. Add the app token, then Save."
            }
        }
    }

    private func save() {
        attempt {
            try HubBridgeSettings.save(url: url, token: token.isEmpty ? nil : token)
            token = ""
            let saved = HubBridgeSettings.load()
            url = saved.url
            hasToken = saved.hasToken
            status = hasToken ? "Saved. Test the connection next." : "Address saved; add the app token."
        }
    }

    private func test() {
        busy = true; error = nil; status = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let health = try await HubBridgeSettings.makeClient().health()
                var parts = [health.ok ? "Connected. The hub has the app endpoints." : "The hub answered but says it is not ready."]
                if let types = health.types { parts.append("Jobs: " + types.joined(separator: ", ") + ".") }
                if let running = health.running, let queued = health.queued { parts.append("\(running) running, \(queued) queued.") }
                status = parts.joined(separator: " ")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func attempt(_ action: () throws -> Void) {
        do { error = nil; try action() } catch { self.error = error.localizedDescription }
    }
}
