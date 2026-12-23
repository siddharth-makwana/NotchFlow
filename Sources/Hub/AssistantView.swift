import SwiftUI

/// The AI NotchFlow screen: one switch, the choice of model, what was heard, and the suggested answer.
struct AssistantTab: View {
    @ObservedObject var model: HubModel
    @ObservedObject var assistant: AssistantService

    private var backend: AssistantBackend { model.settings.assistantBackend }
    private func start() { assistant.start(language: model.speechLanguage, backend: backend) }

    private var choices: [HubSettings.ModelChoice] { model.settings.modelChoices(local: assistant.localModels) }

    private func items(_ choices: [HubSettings.ModelChoice]) -> some View {
        ForEach(choices) { choice in
            Button { model.settings.choose(choice) } label: {
                if choice.chosen { Label(choice.title, systemImage: "checkmark") } else { Text(choice.title) }
            }
        }
    }

    /// Every model on this Mac and each cloud model that has been set up.
    private var modelMenu: some View {
        let cloud = choices.filter { $0.provider != .local }
        return Menu {
            SwiftUI.Section("On this Mac") { items(choices.filter { $0.provider == .local }) }
            SwiftUI.Section("Cloud") {
                items(cloud)
                Button(cloud.isEmpty ? "Add a cloud model…" : "Cloud models and keys…") {
                    model.panel.close()   // it sits above ordinary windows
                    model.showSettings()
                }
            }
        } label: {
            Text(backend.provider == .local
                 ? "\(AssistantText.pickModel(assistant.localModels, preferred: backend.model) ?? "Model") · on this Mac"
                 : "\(backend.model.isEmpty ? "Model" : backend.model) · cloud")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .help("Choose the model that answers")
        .ownsDoubleTap()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Style.gap) {
            HStack(spacing: 10) {
                Button { assistant.listening ? assistant.stop() : start() } label: {
                    Label(assistant.listening ? "Stop listening" : assistant.starting ? "Starting…" : "Start listening",
                          systemImage: assistant.listening ? "stop.fill" : "waveform")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14).frame(height: 30)
                }
                .foregroundStyle(assistant.listening ? .white : .black)
                .background(assistant.listening ? Color.red : .white, in: Capsule())
                .buttonStyle(.plain)
                .ownsDoubleTap()
                .disabled(assistant.starting)
                Toggle("My mic", isOn: $assistant.hearsMe).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11)).ownsDoubleTap()
                if assistant.listening {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Text(assistant.hearingMe ? "Hearing you…" : assistant.hearsMe ? "Listening to the Mac and you" : "Listening to this Mac's sound").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                modelMenu
                if !assistant.answer.isEmpty { Button("Clear") { assistant.clear() }.controlSize(.small).ownsDoubleTap() }
            }
            if let problem = assistant.problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                if assistant.needsPermission {
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }
                    .controlSize(.small)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !assistant.heard.isEmpty {
                        Text((assistant.heardMe ? "You: " : "Them: ") + assistant.heard).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
                    }
                    if !assistant.answer.isEmpty {
                        Text(assistant.answer).font(.system(size: 19, weight: .medium)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if assistant.thinking { ProgressView().controlSize(.small) }
                    if assistant.heard.isEmpty && assistant.answer.isEmpty && assistant.problem == nil {
                        Hint("Turn listening on. When the other side pauses, or you ask a question aloud, an answer appears here. "
                             + (backend.provider == .local ? "Nothing is recorded or sent off this Mac."
                                : "Nothing is recorded. The words heard are sent to \(backend.provider == .claude ? "Claude" : "your cloud model") for an answer; the sound stays on this Mac."))
                        Hint("Tell people before you transcribe them. Many interviews and exams do not allow this help.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .cardSurface()
        .onAppear { assistant.refreshModels() }
    }
}
