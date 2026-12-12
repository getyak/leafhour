import AVFoundation
import LeafhourCore
import SwiftUI

struct ListeningVoiceControl: View {
    let listening: DesktopListening
    let palette: ReadingPalette
    var requestSignIn: (() -> Void)?
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Label("Voice", systemImage: "waveform")
                .font(.caption.weight(.medium))
                .labelStyle(.iconOnly)
                .fixedSize()
                .frame(minWidth: 27, minHeight: 30)
                .background(isPresented ? palette.accent.opacity(0.12) : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .help("Change the listening voice")
        // Leave space on the right when the bar sits flush with the window edge.
        .popover(isPresented: $isPresented, attachmentAnchor: .point(UnitPoint(x: -0.8, y: 0)), arrowEdge: .top) {
            ListeningVoicePanel(listening: listening, palette: palette, tab: listening.onlineVoice == nil ? .mac : .online,
                                requestSignIn: requestSignIn.map { action in
                {
                    isPresented = false
                    action()
                }
            }) {
                listening.selectVoice($0)
                isPresented = false
            }
        }
    }
}

private struct ListeningVoicePanel: View {
    enum Tab { case mac, online }
    let listening: DesktopListening
    let palette: ReadingPalette
    @State var tab: Tab
    let requestSignIn: (() -> Void)?
    let choose: (DesktopListening.VoiceChoice) -> Void
    @State private var editingCustom = false
    @State private var languageTag: String?
    @State private var onlineVoices: [NaturalNarrationVoice]?

    private struct Group: Identifiable {
        let id: String
        let title: String
        let voices: [AVSpeechSynthesisVoice]
    }

    private var groups: [Group] {
        let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return Dictionary(grouping: listening.macVoices, by: \.language)
            .map { tag, voices in
                Group(id: tag, title: locale.localizedString(forIdentifier: tag) ?? tag, voices: voices)
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        let groups = groups
        let choice = listening.voiceChoice
        VStack(alignment: .leading, spacing: 10) {
            if editingCustom {
                Button { editingCustom = false } label: {
                    Label("All Voices", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                CustomListeningVoiceForm(configuration: listening.customVoice) {
                    listening.saveCustomVoice($0)
                    editingCustom = false
                    choose(.local(.custom($0)))
                }
                .padding(.horizontal, 8)
            } else if let group = groups.first(where: { $0.id == languageTag }) {
                voiceList(group)
            } else {
                Text("Listening Voice")
                    .font(.headline)
                    .padding(.horizontal, 8)
                Picker("Voice Source", selection: $tab) {
                    Text("On This Mac").tag(Tab.mac)
                    Text("Online Models").tag(Tab.online)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 8)
                if tab == .mac {
                    choiceRow("Mac System Voice", icon: "desktopcomputer", choice: .mac(nil))
                    localModels
                    if !groups.isEmpty {
                        Rectangle().fill(palette.line).frame(height: 1).padding(.horizontal, 8)
                        Text("Voices by Region")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.muted)
                            .padding(.horizontal, 8)
                        list(count: groups.count, maxHeight: 130) {
                            ForEach(groups) { group in
                                let current = group.voices.first { choice == .mac($0.identifier) }?.name
                                VoiceRow(title: Text(verbatim: group.title), detail: current,
                                         trailingIcon: "chevron.right", palette: palette) {
                                    languageTag = group.id
                                }
                            }
                        }
                    }
                } else {
                    onlineModels
                }
            }
        }
        .padding(12)
        .frame(width: 284)
        .foregroundStyle(palette.ink)
        .background(palette.panel)
        .task(id: tab) {
            guard tab == .online else { return }
            let voices = await listening.availableOnlineVoices()
            if !Task.isCancelled { onlineVoices = voices }
        }
    }

    @ViewBuilder private var localModels: some View {
        if DesktopQwenListeningModel.isSupported {
            ForEach(DesktopQwenListeningModel.allCases, id: \.self) { model in
                VoiceRow(title: Text(verbatim: model.name), detail: model.downloadSize, leadingIcon: "cpu",
                         selected: listening.voiceChoice == .local(.qwen(model)), palette: palette) {
                    choose(.local(.qwen(model)))
                }
                .help("Downloads the model on first use")
            }
        }
        if let custom = listening.customVoice {
            HStack(spacing: 2) {
                VoiceRow(title: Text(verbatim: custom.model), leadingIcon: "server.rack",
                         selected: listening.voiceChoice == .local(.custom(custom)), palette: palette) {
                    choose(.local(.custom(custom)))
                }
                Button("Edit Custom Model", systemImage: "pencil") { editingCustom = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        } else {
            VoiceRow(title: Text("Add Custom Local Model…"), leadingIcon: "plus", palette: palette) { editingCustom = true }
        }
    }

    @ViewBuilder private var onlineModels: some View {
        if let onlineVoices, !onlineVoices.isEmpty {
            list(count: onlineVoices.count) {
                ForEach(onlineVoices) { model in
                    let choice = DesktopListening.VoiceChoice.online(model.id)
                    VoiceRow(title: Text(verbatim: model.displayLabel),
                             detail: model.usesBookAudioEdition == true ? String(localized: "Book Narration Model") : model.voiceName,
                             selected: listening.voiceChoice == choice, palette: palette) { choose(choice) }
                }
            }
        } else if !listening.canSelectOnlineVoice {
            modelStatus("Choose a voice for this copy under On This Mac.")
        } else if onlineVoices == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                modelStatus("Checking online models…")
            }.padding(.leading, 8)
        } else if listening.onlineVoiceNeedsSignIn {
            modelStatus("Sign in to choose an online voice.")
            if let requestSignIn {
                Button("Sign In", action: requestSignIn)
                    .buttonStyle(DesktopActionStyle(palette: palette))
                    .padding(.horizontal, 8)
            }
        } else {
            modelStatus("No online models are available for this text.")
        }
        if let url = listening.speechPrivacyURL {
            Link("Online Voice Privacy", destination: url)
                .font(.caption)
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 8)
        }
    }

    private func modelStatus(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.caption).foregroundStyle(palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func voiceList(_ group: Group) -> some View {
        let current = listening.voiceChoice
        return VStack(alignment: .leading, spacing: 10) {
            Button { languageTag = nil } label: {
                Label("All Voices", systemImage: "chevron.left")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accent)
            }
            .padding(.horizontal, 8)
            Text(verbatim: group.title)
                .font(.headline)
                .padding(.horizontal, 8)
            list(count: group.voices.count) {
                ForEach(group.voices, id: \.identifier) { voice in
                    let choice = DesktopListening.VoiceChoice.mac(voice.identifier)
                    VoiceRow(title: Text(verbatim: voice.name), detail: quality(of: voice), selected: current == choice,
                             palette: palette) { choose(choice) }
                }
            }
        }
    }

    private func quality(of voice: AVSpeechSynthesisVoice) -> String? {
        switch voice.quality {
        case .enhanced: String(localized: "Enhanced")
        case .premium: String(localized: "Premium")
        default: nil
        }
    }

    private func choiceRow(_ title: LocalizedStringKey, icon: String, detail: String? = nil,
                           choice: DesktopListening.VoiceChoice) -> some View {
        VoiceRow(title: Text(title), detail: detail, leadingIcon: icon, selected: listening.voiceChoice == choice,
                 palette: palette) { choose(choice) }
    }

    private func list<Content: View>(count: Int, maxHeight: CGFloat = 234, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 2, content: content)
        }
        .frame(height: min(CGFloat(count * 34 - 2), maxHeight))
    }
}

private struct VoiceRow: View {
    let title: Text
    var detail: String?
    var leadingIcon: String?
    var trailingIcon: String?
    var selected = false
    let palette: ReadingPalette
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let leadingIcon {
                    Image(systemName: leadingIcon).frame(width: 18).accessibilityHidden(true)
                }
                title.fontWeight(selected ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(verbatim: detail).font(.caption).foregroundStyle(palette.muted).lineLimit(1)
                }
                if let trailing = selected ? "checkmark" : trailingIcon {
                    Image(systemName: trailing)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(selected ? palette.accent : palette.muted)
                        .accessibilityHidden(true)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(palette.accent.opacity(selected ? 0.12 : hovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ListeningVoiceSettingsView: View {
    let listening: DesktopListening

    var body: some View {
        Form {
            Section("Default Listening Voice") {
                settingRow(String(localized: "Automatic"), selected: listening.preferredLocalVoice == nil) {
                    listening.useAutomaticVoice()
                }
                if DesktopQwenListeningModel.isSupported {
                    ForEach(DesktopQwenListeningModel.allCases, id: \.self) { model in
                        settingRow(model.name, detail: model.downloadSize, selected: listening.preferredLocalVoice == .qwen(model)) {
                            listening.useLocalVoice(.qwen(model))
                        }
                    }
                    Text("Qwen downloads its model on first use. Book text stays on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Qwen narration requires an Apple silicon Mac with macOS 15 or later.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Custom Local Model") {
                CustomListeningVoiceForm(configuration: listening.customVoice) { listening.saveCustomVoice($0) }
                    .id(listening.customVoice)
            }
        }
        .formStyle(.grouped)
    }

    private func settingRow(_ title: String, detail: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(verbatim: title)
                Spacer()
                if let detail { Text(verbatim: detail).foregroundStyle(.secondary) }
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct CustomListeningVoiceForm: View {
    @State private var endpoint: String
    @State private var model: String
    @State private var voice: String
    @State private var error: String?
    let save: (DesktopCustomListeningVoice) -> Void

    init(configuration: DesktopCustomListeningVoice?, save: @escaping (DesktopCustomListeningVoice) -> Void) {
        _endpoint = State(initialValue: configuration?.endpoint.absoluteString ?? "http://127.0.0.1:8000/v1/audio/speech")
        _model = State(initialValue: configuration?.model ?? "")
        _voice = State(initialValue: configuration?.voice ?? "")
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connect an OpenAI-compatible speech server running on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("Local server URL", text: $endpoint)
            TextField("Model name", text: $model)
            TextField("Voice name", text: $voice)
            if let error {
                Text(verbatim: error).font(.caption).foregroundStyle(.secondary)
            }
            Button("Save and Use Model") {
                do {
                    let configuration = try DesktopCustomListeningVoice(endpoint: endpoint, model: model, voice: voice)
                    error = nil
                    save(configuration)
                } catch { self.error = error.localizedDescription }
            }
        }
        .textFieldStyle(.roundedBorder)
    }
}
