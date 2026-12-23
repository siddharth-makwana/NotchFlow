import ServiceManagement
import SwiftUI

struct HubSettingsView: View {
    @ObservedObject var model: HubModel
    @State private var name = ""
    @State private var address = ""
    @State private var gmail = ""
    @State private var password = ""
    @State private var linkProblem: String?
    @State private var mailNote: String?
    @State private var apiKey = ""
    @State private var keyNote: String?
    @State private var claudeNote: String?
    @State private var confirmClaude = false
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSSound.beep()
        }
        atLogin = SMAppService.mainApp.status == .enabled
    }

    var body: some View {
        Form {
            SwiftUI.Section("NotchFlow") {
                Toggle("Open when you log in", isOn: Binding(get: { atLogin }, set: setLogin))
                HStack {
                    Button("Scripts and teleprompter settings…") { model.openScripts() }
                    Spacer()
                    Button("Quit NotchFlow") { NSApp.terminate(nil) }
                }
            }
            SwiftUI.Section("Dashboard") {
                Toggle("Show the notch dashboard", isOn: $model.settings.enabled)
                Toggle("Also open when the pointer rests on the notch", isOn: $model.settings.openOnHover)
                Text("Double-tap the notch to open the dashboard, and again to close it.").foregroundStyle(.secondary)
                Text("The teleprompter is separate. While it is on screen, the dashboard steps aside.")
                    .foregroundStyle(.secondary)
            }
            SwiftUI.Section("AI NotchFlow") {
                Picker("Answers come from", selection: $model.settings.assistantProvider) {
                    ForEach(AssistantProvider.allCases) { Text($0.title).tag($0) }
                }
                let provider = model.settings.assistantProvider
                if provider == .local {
                    Text("A model in Ollama on this Mac. Nothing leaves the computer. Choose which model from the menu on the AI NotchFlow screen.")
                        .foregroundStyle(.secondary)
                } else {
                    if provider == .claude {
                        TextField("Model", text: $model.settings.claudeModel)
                    } else {
                        TextField("Address", text: $model.settings.otherAddress, prompt: Text(CloudChat.defaultOtherAddress))
                        TextField("Model", text: $model.settings.otherModel, prompt: Text("The model's name at that provider"))
                        Text("The address is the provider's API, not its website, and the model is one of its model names. For Groq: https://api.groq.com/openai/v1 and llama-3.3-70b-versatile.")
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if model.settings.assistantKeys.contains(provider) {
                        LabeledContent("API key", value: "Saved in the Keychain")
                        Button("Forget key") { forgetKey(provider) }
                    } else {
                        SecureField("API key", text: $apiKey).onSubmit { saveKey(provider) }
                        Button("Save key") { saveKey(provider) }
                            .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if provider == .claude {
                        Link("Create a Claude API key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                    }
                    if let keyNote { Text(keyNote).foregroundStyle(.orange) }
                    Text("Once a key is saved, this model also appears in the menu on the AI NotchFlow screen. Speech is still written down on this Mac and no sound is sent. The words heard, yours and other people's, go to this provider for each answer, under its terms, and its use is charged to your key. The key is stored in the Keychain.")
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: model.settings.assistantProvider) { apiKey = ""; keyNote = nil }
            SwiftUI.Section("Website shortcuts") {
                ForEach(model.settings.links) { link in
                    HStack {
                        Text(link.name)
                        Text(link.url).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button { move(link, by: -1) } label: { Image(systemName: "arrow.up") }.accessibilityLabel("Move up")
                        Button { move(link, by: 1) } label: { Image(systemName: "arrow.down") }.accessibilityLabel("Move down")
                        Button { model.settings.links.removeAll { $0.id == link.id } } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Delete \(link.name)")
                    }
                }
                HStack {
                    TextField("Name", text: $name).frame(width: 140)
                    TextField("Address, e.g. youtube.com", text: $address).onSubmit(addLink)
                    Button("Add", action: addLink).disabled(name.isEmpty || address.isEmpty)
                }
                if let linkProblem { Text(linkProblem).foregroundStyle(.orange) }
            }
            SwiftUI.Section("Screenshot shelf") {
                Toggle("Keep new screenshots in the notch", isOn: $model.settings.shelfEnabled)
                Stepper("Stay for \(Int(model.settings.shelfSeconds)) seconds", value: $model.settings.shelfSeconds, in: 15...600, step: 15)
                Toggle("Also catch screenshots copied to the clipboard", isOn: $model.settings.shelfClipboard)
                Text("Expiry only removes a screenshot from the notch; the file stays where macOS saved it. To see shots at once, turn off Show Floating Thumbnail in the screenshot toolbar (⇧⌘5 → Options).")
                    .foregroundStyle(.secondary)
                if let problem = model.shelfProblem { Text(problem).foregroundStyle(.orange) }
            }
            SwiftUI.Section("Gmail") {
                if model.settings.gmailAddress.isEmpty {
                    TextField("Gmail address", text: $gmail)
                    SecureField("App password", text: $password)
                    Button("Connect") { connectMail() }.disabled(!gmail.contains("@") || password.isEmpty)
                    Link("Create an app password (needs 2-step verification)",
                         destination: URL(string: "https://myaccount.google.com/apppasswords")!)
                    Text("Use an app password, never your normal Google password. It is stored in the Keychain and used only to read unread senders and subjects. It grants wide access, so revoke it in your Google account if you stop using it.")
                        .foregroundStyle(.secondary)
                } else {
                    LabeledContent("Connected", value: model.settings.gmailAddress)
                    Button("Disconnect and forget password") {
                        Keychain.delete(account: model.settings.gmailAddress)
                        model.settings.gmailAddress = ""
                        model.mail.reset()
                    }
                }
                if let mailNote { Text(mailNote).foregroundStyle(.orange) }
            }
            ClaudeSettings(service: model.claude, note: $claudeNote, confirm: $confirmClaude)
            SwiftUI.Section("Weather and music") {
                TextField("City", text: $model.settings.weatherCity)
                Toggle("Fahrenheit", isOn: $model.settings.fahrenheit)
                Toggle("Show Spotify / Apple Music controls", isOn: $model.settings.showMusic)
                Text("The city name is sent to Open-Meteo. Website icons are fetched from each site.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 560, minHeight: 500)
    }

    private func addLink() {
        guard !name.isEmpty, WebLink.normalise(address) != nil else {
            linkProblem = "Enter a web address such as youtube.com."
            return
        }
        model.settings.links.append(WebLink(name: name, url: address))
        name = ""; address = ""; linkProblem = nil
    }

    private func move(_ link: WebLink, by step: Int) {
        guard let i = model.settings.links.firstIndex(of: link) else { return }
        let j = i + step
        if model.settings.links.indices.contains(j) { model.settings.links.swapAt(i, j) }
    }

    private func saveKey(_ provider: AssistantProvider) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        guard Keychain.save(key, account: provider.rawValue, service: Keychain.assistant) else {
            keyNote = "The key could not be saved to the Keychain."
            return
        }
        apiKey = ""
        keyNote = nil
        model.settings.assistantKeys.append(provider)
        Task { @MainActor in model.assistant.keyChanged(for: provider, to: key) }
    }

    private func forgetKey(_ provider: AssistantProvider) {
        Keychain.delete(account: provider.rawValue, service: Keychain.assistant)
        model.settings.assistantKeys.removeAll { $0 == provider }
        Task { @MainActor in model.assistant.keyChanged(for: provider, to: nil) }
    }

    private func connectMail() {
        let account = gmail.trimmingCharacters(in: .whitespaces)
        // Google shows app passwords in groups of four; the spaces are not part of it.
        guard Keychain.save(password.replacingOccurrences(of: " ", with: ""), account: account) else {
            mailNote = "The password could not be saved to the Keychain."
            return
        }
        password = ""
        mailNote = nil
        model.mail.reset()
        model.settings.gmailAddress = account
        DispatchQueue.main.async { model.refreshMail() }
    }
}

private struct ClaudeSettings: View {
    @ObservedObject var service: ClaudeService
    @Binding var note: String?
    @Binding var confirm: Bool

    var body: some View {
        SwiftUI.Section("Claude limits") {
            LabeledContent("Status", value: service.connected
                           ? (service.updated == nil ? "Connected, waiting for data" : "Receiving data") : "Not connected")
            if service.connected {
                Button("Disconnect") { note = service.setConnected(false) }
            } else {
                Button("Connect to Claude Code…") { confirm = true }
            }
            Text("Claude Code gives these figures to its status line, after the first reply in a session. It is not confirmed that the desktop app runs a status line; a terminal session does. Your sign-in token is never read.")
                .foregroundStyle(.secondary)
            if let note { Text(note).foregroundStyle(.orange) }
        }
        .confirmationDialog("Add a status line to ~/.claude/settings.json?", isPresented: $confirm) {
            Button("Add it") { note = service.setConnected(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("NotchFlow adds one statusLine entry running its own small script, and keeps a backup of the file. An existing status line is never replaced.")
        }
        .onAppear { service.reload() }
    }
}
