import SwiftUI

private struct Preview: NSViewRepresentable {
    let document: ScriptDocument
    let look: Look
    let mirrored: Bool

    final class Coordinator { var version = 0; var text = "" }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> PrompterTextView { PrompterTextView(frame: .zero) }
    func updateNSView(_ view: PrompterTextView, context: Context) {
        if context.coordinator.text != document.text {
            context.coordinator.text = document.text
            context.coordinator.version += 1
        }
        view.configure(document: document, version: context.coordinator.version, look: look,
                       mirrored: mirrored, progress: Double(min(12, document.wordCount)))
    }
}

struct AppearanceView: View {
    @EnvironmentObject var model: AppModel
    @State private var themeName = ""
    @State private var profileName = ""
    private static let sample = ScriptDocument.parse(
        "[Pause]\n\nThis is NotchFlow. [Short Pause] It keeps your script right below the camera, so you keep eye contact while you speak. See the difference?")

    private func color(_ path: WritableKeyPath<Look, String>) -> Binding<Color> {
        Binding(get: { Color(nsColor: NSColor(hex: model.settings.look[keyPath: path])) },
                set: { model.settings.look[keyPath: path] = NSColor($0).hexString })
    }

    var body: some View {
        let look = model.settings.look
        VStack(spacing: 0) {
            Preview(document: Self.sample, look: look, mirrored: model.settings.mirror)
                .frame(height: min(240, CGFloat(look.visibleLines) * PrompterFont.lineHeight(for: look) + 8))
                .padding(.horizontal, OverlayView.shoulder)
                .padding(.vertical, 10)
                .background(PanelBackground(shape: AnyShape(NotchShape(shoulder: OverlayView.shoulder,
                                                                       radius: look.cornerRadius)), look: look))
                .frame(maxWidth: model.displayProfile.width)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
                .background(LinearGradient(colors: [.pink.opacity(0.35), .orange.opacity(0.2)], startPoint: .top, endPoint: .bottom))
                .clipped()
                .accessibilityLabel("Live preview")

            Form {
                SwiftUI.Section("Script") {
                    LabeledContent("Font style") {
                        HStack {
                            ForEach(FontStyle.allCases) { style in tile(style) }
                        }
                    }
                    if look.fontStyle == .custom {
                        Picker("Font family", selection: $model.settings.look.customFont) {
                            ForEach(NSFontManager.shared.availableFontFamilies, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    if look.fontStyle == .dyslexic && !PrompterFont.dyslexicInstalled {
                        Text("OpenDyslexic is not installed. Install it in Font Book; until then the default font is used.")
                            .foregroundStyle(.orange)
                    }
                    ValueSlider(title: "Font size", value: $model.settings.look.fontSize, range: 12...72)
                    Picker("Font weight", selection: $model.settings.look.fontWeight) {
                        ForEach(FontWeightChoice.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    ValueSlider(title: "Line spacing", value: $model.settings.look.lineSpacing, range: 0...30)
                    Picker("Alignment", selection: $model.settings.look.alignment) {
                        ForEach(TextAlign.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }.pickerStyle(.segmented)
                    Stepper("Visible lines: \(look.visibleLines)", value: $model.settings.look.visibleLines, in: 1...10)
                    ValueSlider(title: "Reading margins", value: $model.settings.look.margin, range: 8...120)
                }
                SwiftUI.Section("Reading aids") {
                    Toggle("Fade previous and upcoming lines", isOn: $model.settings.look.fadeLines)
                    Toggle("Highlight the current word", isOn: $model.settings.look.highlightWord)
                    Toggle("Highlight the current line", isOn: $model.settings.look.highlightLine)
                    Toggle("Show reading guide", isOn: $model.settings.look.readingGuide)
                    Stepper("Lines above the reading line: \(look.guideLine)", value: $model.settings.look.guideLine, in: 0...6)
                }
                SwiftUI.Section("Colours and shape") {
                    ColorPicker("Text", selection: color(\.textColor), supportsOpacity: false)
                    ColorPicker("Background", selection: color(\.backgroundColor), supportsOpacity: false)
                    ColorPicker("Highlight", selection: color(\.highlightColor), supportsOpacity: false)
                    ValueSlider(title: "Background opacity", value: $model.settings.look.backgroundOpacity, range: 0.1...1, step: 0.05) { "\(Int($0 * 100))%" }
                    Toggle("Glass finish (translucent lower edge and light rim)", isOn: $model.settings.look.glass)
                    ValueSlider(title: "Corner radius", value: $model.settings.look.cornerRadius, range: 0...40)
                    ValueSlider(title: "Animation speed", value: $model.settings.animationDuration, range: 0.1...1, step: 0.05) { String(format: "%.2f s", $0) }
                }
                SwiftUI.Section("Themes") {
                    ForEach(Theme.builtIn + model.settings.customThemes) { theme in
                        HStack {
                            Circle().fill(Color(nsColor: NSColor(hex: theme.backgroundColor)))
                                .overlay(Circle().stroke(Color(nsColor: NSColor(hex: theme.textColor)), lineWidth: 2))
                                .frame(width: 16, height: 16)
                            Text(theme.name)
                            Spacer()
                            if model.settings.customThemes.contains(theme) {
                                Button("Remove") { model.settings.customThemes.removeAll { $0 == theme } }
                            }
                            Button("Apply") { withAnimation { theme.apply(to: &model.settings.look) } }
                        }
                    }
                    HStack {
                        TextField("Name for current colours", text: $themeName)
                        Button("Save Theme") {
                            let name = themeName.trimmingCharacters(in: .whitespaces)
                            model.settings.customThemes.removeAll { $0.name == name }
                            model.settings.customThemes.append(Theme(name: name, textColor: look.textColor,
                                backgroundColor: look.backgroundColor, backgroundOpacity: look.backgroundOpacity,
                                highlightColor: look.highlightColor))
                            themeName = ""
                        }
                        .disabled(themeName.trimmingCharacters(in: .whitespaces).isEmpty
                                  || Theme.builtIn.contains { $0.name == themeName })
                    }
                }
                SwiftUI.Section("Reading profiles") {
                    ForEach(ReadingProfile.presets) { profile in
                        HStack { Text("\(profile.name) preset"); Spacer(); Button("Apply") { model.apply(profile) } }
                    }
                    ForEach(model.settings.profiles) { profile in
                        HStack {
                            Text(profile.name); Spacer()
                            Button("Remove") { model.settings.profiles.removeAll { $0.name == profile.name } }
                            Button("Apply") { model.apply(profile) }
                        }
                    }
                    HStack {
                        TextField("Name for current setup", text: $profileName)
                        Button("Save Profile") { model.saveProfile(named: profileName); profileName = "" }
                            .disabled(profileName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                SwiftUI.Section("App window") {
                    Picker("Appearance", selection: $model.settings.appearance) {
                        Text("Automatic").tag(AppAppearance.system)
                        Text("Light").tag(AppAppearance.light)
                        Text("Dark").tag(AppAppearance.dark)
                    }.pickerStyle(.segmented)
                }
            }
            .formStyle(.grouped)
        }
    }

    private func tile(_ style: FontStyle) -> some View {
        var look = model.settings.look
        look.fontStyle = style
        look.fontSize = 17
        let selected = model.settings.look.fontStyle == style
        return Button { model.settings.look.fontStyle = style } label: {
            VStack(spacing: 2) {
                Text("Ab").font(Font(PrompterFont.font(for: look)))
                Text(style.title).font(.caption2)
            }
            .frame(width: 54, height: 46)
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .background(selected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : Color.primary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.title) font")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
