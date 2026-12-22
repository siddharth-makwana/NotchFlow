import SwiftUI
import UniformTypeIdentifiers

struct ScriptsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prompter: Prompter
    @State private var query = ""
    @State private var deleting: Script?
    @State private var renaming: Script?
    @State private var newName = ""

    var body: some View {
        HSplitView {
            list.frame(minWidth: 200, idealWidth: 230, maxWidth: 320)
            if let script = model.activeScript {
                editor(script).frame(minWidth: 380, maxWidth: .infinity)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in model.importFiles(urls); return true }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let s = deleting { model.delete(s.id) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { Text("This cannot be undone.") }
        .alert("Rename Script", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let s = renaming, !name.isEmpty { model.update(s.id) { $0.title = name } }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search scripts", text: $query).textFieldStyle(.roundedBorder)
                Button { model.newScript() } label: { Image(systemName: "plus") }.help("New script").accessibilityLabel("New script")
                Button { model.importWithPanel() } label: { Image(systemName: "square.and.arrow.down") }
                    .help("Import TXT, Markdown, PDF or Word").accessibilityLabel("Import")
            }
            .padding(8)
            List(selection: Binding(get: { model.library.activeID }, set: { if let id = $0 { model.activate(id) } })) {
                if query.isEmpty && model.library.scripts.count > 3 {
                    SwiftUI.Section("Recently opened") {
                        ForEach(model.library.recent.prefix(3)) { script in
                            Button { model.activate(script.id) } label: { Label(script.title, systemImage: "clock") }
                                .buttonStyle(.plain)
                        }
                    }
                }
                SwiftUI.Section("Library") {
                    ForEach(model.library.search(query)) { script in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(script.title).lineLimit(1)
                            Text(script.modified, format: .dateTime.day().month().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(script.id)
                        .contextMenu {
                            Button("Rename…") { newName = script.title; renaming = script }
                            Button("Duplicate") { model.duplicate(script.id) }
                            Menu("Export") {
                                ForEach(ExportFormat.allCases) { f in Button(f.title) { model.exportWithPanel(script, format: f) } }
                            }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = script }
                        }
                    }
                }
            }
        }
    }

    private func editor(_ script: Script) -> some View {
        let document = ScriptDocument.parse(script.text, durations: model.settings.pauseDurations)
        return VStack(spacing: 0) {
            HStack {
                TextField("Title", text: Binding(get: { script.title }, set: { v in model.update(script.id) { $0.title = v } }))
                    .textFieldStyle(.plain).font(.title2.bold())
                Picker("Language", selection: Binding(get: { script.language }, set: { v in model.update(script.id) { $0.language = v } })) {
                    ForEach(Languages.all, id: \.self) { Text(Languages.name($0)).tag($0) }
                }
                .frame(width: 250)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)

            HStack {
                Menu("Insert Pause") {
                    ForEach(["[Short Pause]", "[Pause]", "[Long Pause]"], id: \.self) { marker in
                        Button(marker) { ScriptEditor.insert(marker) }
                    }
                }.fixedSize()
                Button("Paste") {
                    if let text = NSPasteboard.general.string(forType: .string) { ScriptEditor.insert(text) }
                }
                Menu("More") {
                    Button("Copy All") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(script.text, forType: .string)
                    }
                    Button("Duplicate") { model.duplicate(script.id) }
                    Button("Rename…") { newName = script.title; renaming = script }
                    Menu("Export") {
                        ForEach(ExportFormat.allCases) { f in Button(f.title) { model.exportWithPanel(script, format: f) } }
                    }
                }.fixedSize()
                Spacer()
                Button("Delete", role: .destructive) { deleting = script }
            }
            .padding(.horizontal, 14).padding(.bottom, 8)

            ScriptEditor(id: script.id, text: Binding(get: { script.text }, set: { v in model.update(script.id) { $0.text = v } }))

            Divider()
            HStack(spacing: 16) {
                Text("\(document.wordCount) words")
                Text("About \(TimeText.format(document.duration(wpm: model.settings.wpm))) at \(Int(model.settings.wpm)) wpm")
                Spacer()
                Text("Read \(Int(prompter.progressFraction * 100))%")
                Button("Start from beginning") { prompter.restart(); prompter.play() }
            }
            .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 8)
        }
    }
}

enum Languages {
    static let preferred = ["en-US", "en-IN", "en-GB", "hi-IN"]
    static let all: [String] = preferred + SFSpeechLocales.identifiers.filter { !preferred.contains($0) }
    static func name(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}

/// An NSTextView, for native undo/redo, find and input methods (including Hindi).
struct ScriptEditor: NSViewRepresentable {
    let id: UUID
    @Binding var text: String

    private static weak var current: NSTextView?

    static func insert(_ string: String) {
        guard let view = current else { return }
        view.insertText(string, replacementRange: view.selectedRange())
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ScriptEditor
        var id: UUID?
        let undo = UndoManager()
        init(_ parent: ScriptEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { parent.text = view.string }
        }
        func undoManager(for view: NSTextView) -> UndoManager? { undo }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.delegate = context.coordinator
        view.allowsUndo = true
        view.isRichText = false
        view.usesFindBar = true
        view.font = .systemFont(ofSize: 15)
        view.textContainerInset = NSSize(width: 10, height: 10)
        view.setAccessibilityLabel("Script text")
        Self.current = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        if context.coordinator.id != id {
            context.coordinator.id = id
            context.coordinator.undo.removeAllActions()
            view.string = text
            view.scrollToBeginningOfDocument(nil)
        } else if view.string != text && !view.hasMarkedText() {
            view.string = text
        }
    }
}
