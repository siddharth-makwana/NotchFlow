import SwiftUI

/// The AI NotchFlow screen: one switch, what was heard, and the suggested answer.
struct AssistantTab: View {
    @ObservedObject var assistant: AssistantService
    let start: () -> Void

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
                if let model = assistant.model {
                    Text("\(model) · on this Mac").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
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
                        Hint("Turn listening on. When the other side pauses, or you ask a question aloud, an answer appears here. Nothing is recorded or sent off this Mac.")
                        Hint("Tell people before you transcribe them. Many interviews and exams do not allow this help.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .cardSurface()
    }
}
