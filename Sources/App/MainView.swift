import SwiftUI

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prompter: Prompter

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: Binding(get: { model.section }, set: { if let s = $0 { model.section = s } })) { item in
                Label(item.title, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            VStack(spacing: 0) {
                if let notice = model.notice {
                    HStack(alignment: .top) {
                        Image(systemName: "info.circle")
                        Text(notice).textSelection(.enabled)
                        Spacer()
                        Button("Dismiss") { model.notice = nil }
                    }
                    .padding(10)
                    .background(.yellow.opacity(0.18))
                }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(model.section.title)
            .toolbar {
                ToolbarItemGroup {
                    Button { prompter.toggle() } label: {
                        Label(prompter.isPlaying ? "Pause" : "Start", systemImage: prompter.isPlaying ? "pause.fill" : "play.fill")
                    }
                    Button { prompter.restart() } label: { Label("Restart", systemImage: "arrow.counterclockwise") }
                    Button { prompter.toggleVisibility() } label: {
                        Label(prompter.isVisible ? "Hide teleprompter" : "Show teleprompter",
                              systemImage: prompter.isVisible ? "eye.slash" : "eye")
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { !model.settings.onboarded }, set: { model.settings.onboarded = !$0 })) {
            OnboardingView()
        }
    }

    @ViewBuilder private var content: some View {
        switch model.section {
        case .scripts: ScriptsView()
        case .appearance: AppearanceView()
        case .scrolling: ScrollingView()
        case .voice: VoiceView()
        case .display: DisplayView()
        case .shortcuts: ShortcutsView()
        case .privacy: PrivacyView()
        case .general: GeneralView()
        case .about: AboutView()
        }
    }
}

/// A labelled slider that shows its value.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var format: (Double) -> String = { String(Int($0)) }

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { value }, set: { value = ($0 / step).rounded() * step }), in: range)
                    .frame(minWidth: 160, maxWidth: 320)
                    .accessibilityLabel(title)
                    .accessibilityValue(format(value))
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
            }
        }
    }
}

struct OnboardingView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Welcome to NotchFlow").font(.largeTitle.bold())
            row("doc.text", "Write or import a script", "TXT, Markdown, PDF and Word files are supported. Everything stays on this Mac.")
            row("keyboard", "Control it from any app", "⇧⌘P starts or pauses. ⇧⌘H shows or hides. Change them under Keyboard Shortcuts.")
            row("mic", "Voice scrolling is optional", "macOS asks for Microphone and Speech Recognition access the first time you use it. Audio is never saved.")
            row("eye.slash", "Private mode has limits", "Many current screen-sharing apps can still capture the overlay. Run the check under Privacy before you rely on it.")
            HStack {
                Spacer()
                Button("Show the Teleprompter") { model.settings.onboarded = true; model.prompter.show() }
                Button("Get Started") { model.settings.onboarded = true }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(30)
        .frame(width: 520)
    }

    private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).frame(width: 30).foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
