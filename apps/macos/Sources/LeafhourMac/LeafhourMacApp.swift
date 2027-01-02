import AppKit
import AVFoundation
import LeafhourCore
import Network
import SwiftUI
import UniformTypeIdentifiers

@main
struct LeafhourMacApp: App {
    @NSApplicationDelegateAdaptor(LeafhourMacDelegate.self) private var appDelegate
    @State private var library = makeLibrary()
    @State private var listeningCompanion = DesktopListeningCompanion()
    @State private var sourceUpdater = DesktopSourceUpdater()
    @State private var releaseUpdater = DesktopReleaseUpdater()

    private static func makeLibrary() -> DesktopLibrary {
        #if DEBUG
        // Native UI smoke checks use a fresh local library and never open the login Keychain.
        if let path = UserDefaults.standard.string(forKey: "LeafhourUITestRoot"), path.hasPrefix("/") {
            let root = URL(fileURLWithPath: path, isDirectory: true)
            if let address = UserDefaults.standard.string(forKey: "LeafhourUITestOrigin"),
               let origin = URL(string: address), origin.scheme == "http", origin.host == "127.0.0.1",
               origin.port != nil, origin.path.isEmpty, origin.user == nil, origin.password == nil,
               origin.query == nil, origin.fragment == nil,
               let defaults = UserDefaults(suiteName: "org.leafhour.macos.ui-tests." + root.lastPathComponent) {
                return DesktopLibrary(root: root, cloud: CloudLibraryClient(baseURL: origin), defaults: defaults)
            }
            if let defaults = UserDefaults(suiteName: "org.leafhour.macos.ui-tests") {
                return DesktopLibrary(root: root, cloud: CloudLibraryClient(baseURL: URL(string: "http://127.0.0.1:9")!),
                                      defaults: defaults)
            }
        }
        #endif
        return DesktopLibrary()
    }

    var body: some Scene {
        Window("Leafhour", id: "reading-room") {
            DesktopRoom(library: library, listeningCompanion: listeningCompanion,
                        sourceUpdater: sourceUpdater, releaseUpdater: releaseUpdater)
                .frame(minWidth: 760, minHeight: 590)
                .task(id: sourceUpdater.directory) { await sourceUpdater.watch() }
                .task { await releaseUpdater.watch() }
                .task {
                    appDelegate.monitorPlaybackKeys(library: library, companion: listeningCompanion)
                    library.listening.enableSystemControls()
                    await library.start()
                }
        }
        .defaultSize(width: 1210, height: 790)
        .commands {
            SidebarCommands()
            LibraryImportCommands()
            DesktopReadingCommands()
            DesktopReleaseCommands(updater: releaseUpdater, downloadsURL: leafhourDownloadsURL)
            ListeningWindowCommands(library: library, presentation: listeningCompanion)
        }

        Settings {
            TabView {
                EngineSettingsView(settings: library.agentSettings)
                    .tabItem { Label("Reading Engines", systemImage: "book") }
                ListeningVoiceSettingsView(listening: library.listening)
                    .tabItem { Label("Listening Voice", systemImage: "waveform") }
                DesktopSourceUpdateSettings(updater: sourceUpdater)
                    .tabItem { Label("Source Updates", systemImage: "arrow.down.circle") }
            }
            .frame(width: 550, height: 425)
        }
    }
}

// Only the shelf provides these actions. A reader, a settings window or the
// detached player must not capture ⌘O and start an import in another window.
private struct LibraryImportActions: FocusedValueKey {
    typealias Value = LibraryImportActions
    let signedIn: Bool
    let enabled: Bool
    let open: (Bool) -> Void
}

private extension FocusedValues {
    var libraryImport: LibraryImportActions? {
        get { self[LibraryImportActions.self] }
        set { self[LibraryImportActions.self] = newValue }
    }
}

private struct LibraryImportCommands: Commands {
    @FocusedValue(\.libraryImport) private var actions

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(actions?.signedIn == true ? "Import and Sync Book…" : "Import Book…") {
                actions?.open(true)
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(actions?.enabled != true)
            if let actions, actions.signedIn {
                Button("Import on This Mac Only…") { actions.open(false) }
                    .keyboardShortcut("o", modifiers: [.command, .option])
                    .disabled(!actions.enabled)
            }
        }
    }
}

@MainActor
final class LeafhourMacDelegate: NSObject, NSApplicationDelegate {
    weak var listening: DesktopListening?
    private var playbackKeyMonitor: Any?

    func monitorPlaybackKeys(library: DesktopLibrary, companion: DesktopListeningCompanion) {
        self.listening = library.listening
        guard playbackKeyMonitor == nil else { return }
        playbackKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak library, weak companion] event in
            let handled = MainActor.assumeIsolated {
                guard let library, library.listening.phase != .stopped, let window = event.window,
                      (window.identifier?.rawValue == "reading-room" && library.reader == nil) || window === companion?.window,
                      window.attachedSheet == nil,
                      Self.isPlaybackSpace(event, responder: window.firstResponder) else { return false }
                if !event.isARepeat { library.listening.togglePlayback() }
                return true
            }
            return handled ? nil : event
        }
    }

    static func isPlaybackSpace(_ event: NSEvent, responder: NSResponder?) -> Bool {
        guard event.charactersIgnoringModifiers == " ",
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        if let text = responder as? NSTextView { return !text.isEditable }
        return !(responder is NSControl)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let playbackKeyMonitor { NSEvent.removeMonitor(playbackKeyMonitor) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        listening?.phase == nil || listening?.phase == .stopped
    }
}

private struct ListeningWindowCommands: Commands {
    let library: DesktopLibrary
    let presentation: DesktopListeningCompanion
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button("Pause / resume narration") { library.listening.togglePlayback() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(library.listening.phase == .stopped)
            Button(presentation.isVisible ? "Hide Listening Window" : "Show Listening Window") {
                presentation.toggle(library: library) { showReadingRoom(using: openWindow) }
            }
            .keyboardShortcut("l", modifiers: [.command, .option, .shift])
            .disabled(!presentation.isVisible && library.listening.phase == .stopped)
        }
    }
}

@MainActor
private func showReadingRoom(using openWindow: OpenWindowAction) {
    openWindow(id: "reading-room")
    NSApp.activate()
}

private var leafhourDownloadsURL: URL {
    let language = Bundle.main.preferredLocalizations.first == "zh-Hans" ? "zh-hans" : "en"
    return URL(string: "https://leafhour.com/\(language)/beta#macos")!
}

struct DesktopRoom: View {
    let library: DesktopLibrary
    let listeningCompanion: DesktopListeningCompanion
    let sourceUpdater: DesktopSourceUpdater
    let releaseUpdater: DesktopReleaseUpdater
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var appearance
    @Environment(\.scenePhase) private var scenePhase
    @State private var signIn = false
    @State private var readingRecordPrivacy = false
    @State private var importer = false
    @State private var importSelection: (scope: UUID, sync: Bool)?
    @State private var shelfPage: ShelfPage? = .library
    @State private var split: NavigationSplitViewVisibility = .all
    @State private var showingShelfConversation = false
    @State private var returningToShelfConversation = false
    @State private var shelfScroll = ShelfScrollPosition()
    @State private var shelfFilter: ShelfFilter = .all
    @State private var shelfSearch = ""

    private func toggleListeningWindow() {
        listeningCompanion.toggle(library: library) { showReadingRoom(using: openWindow) }
    }

    private var showsListeningBook: Bool {
        library.listening.phase != .stopped && library.reader === library.listening.reader
    }

    private var isLibraryInForeground: Bool {
        scenePhase == .active && library.reader == nil && (shelfPage == nil || shelfPage == .library || shelfPage == .community)
    }

    private var isNarrating: Bool {
        library.listening.phase == .playing || library.conversation?.listeningAnswerID != nil
    }

    var body: some View {
        Group {
            if let session = library.reader, let conversation = library.conversation {
                DesktopReader(library: library, session: session, conversation: conversation,
                              requestSignIn: { signIn = true }, listeningCompanion: listeningCompanion,
                              toggleListeningWindow: toggleListeningWindow)
                    .id(session.book.id + ":" + session.book.sourceVersion)
            } else {
                shelfContent
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !showsListeningBook && (library.listening.phase != .stopped || library.listening.error != nil) {
                let palette = ReadingPalette(theme: library.listening.reader?.state.preferences.theme ?? "", appearance: appearance)
                ListeningBar(listening: library.listening, palette: palette, detached: true, locate: {
                    Task { await library.returnToListening() }
                }, requestSignIn: { signIn = true }, companion: listeningCompanion,
                   toggleCompanion: toggleListeningWindow)
            }
        }
        .task { await retryUploadsAfterReconnect() }
        .onChange(of: isLibraryInForeground) { _, visible in
            if visible { Task { await library.refreshIfNeeded() } }
        }
        .onChange(of: shelfPage) { _, _ in
            showingShelfConversation = false
            resetShelfBrowseState()
        }
        .onChange(of: library.reader == nil) { _, onShelf in
            if onShelf {
                library.atmosphere.stop()
                if returningToShelfConversation {
                    showingShelfConversation = true
                    returningToShelfConversation = false
                }
            }
        }
        .onDisappear { library.atmosphere.stop() }
        .onChange(of: isNarrating, initial: true) { _, narrating in
            library.atmosphere.setNarrating(narrating)
        }
        // AVAudioEngine posts on its own queue and must be torn down after that callback returns.
        .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange).receive(on: DispatchQueue.main)) { event in
            library.atmosphere.audioConfigurationChanged(event.object)
        }
        .onChange(of: library.account?.id) { _, _ in
            resetShelfBrowseState()
            showingShelfConversation = false
            returningToShelfConversation = false
            readingRecordPrivacy = false
        }
        .sheet(isPresented: $readingRecordPrivacy) {
            if let account = library.account {
                DesktopReadingRecordPrivacy(cloud: library.cloud, ownerID: account.id).id(account.id)
            }
        }
        .sheet(isPresented: $signIn) { DesktopSignIn(library: library) }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.epub, .pdf, .plainText, UTType(filenameExtension: "md") ?? .plainText]) { result in
            guard let selection = importSelection else { return }
            importSelection = nil
            switch result {
            case .success(let url):
                Task { await library.importFile(url, syncToShelf: selection.sync, expectedScope: selection.scope) }
            case .failure(let error): library.error = error.localizedDescription
            }
        }
        .alert("Leafhour", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("OK", role: .cancel) { library.error = nil }
        } message: {
            Text(library.error ?? "")
        }
        .tint(appearance == .dark ? ReadingPalette.dark.accent : ReadingPalette.light.accent)
    }

    private func retryUploadsAfterReconnect() async {
        let monitor = NWPathMonitor()
        let (paths, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { continuation.yield($0.status == .satisfied) }
        monitor.start(queue: DispatchQueue(label: "Leafhour.BookUploadConnectivity"))
        defer {
            monitor.cancel()
            continuation.finish()
        }
        var wasOffline = false
        for await connected in paths {
            if connected, wasOffline {
                await library.resumePendingOfflineSaves()
                library.reader?.prefetchNextChapter()
                if library.bookUploads.hasPendingUploads { await library.refreshIfNeeded() }
                if library.reflections?.snapshot.pending.isEmpty == false { library.reflections?.refresh() }
            }
            wasOffline = !connected
        }
    }

    private var shelfContent: some View {
        NavigationSplitView(columnVisibility: $split) {
            shelfSidebar
        } detail: {
            if shelfPage == .reflections, let store = library.reflections {
                DesktopReflectionBrowser(library: library, store: store, palette: appearance == .dark ? .dark : .light)
                    .id(library.account?.id)
                    .navigationTitle(ShelfPage.reflections.title)
            } else if shelfPage == .devices {
                DesktopDevices(library: library, requestSignIn: { signIn = true })
                    .id(library.account?.id)
                    .navigationTitle(String(localized: "Devices"))
            } else {
                DesktopShelf(library: library, page: shelfPage ?? .library,
                             scrollPosition: shelfScroll, filter: $shelfFilter, search: $shelfSearch,
                             openImporter: { beginImport(sync: true) },
                             openLocalImporter: { beginImport(sync: false) }, showsConversation: $showingShelfConversation,
                             requestSignIn: { signIn = true },
                             onOpenConversationSource: { returningToShelfConversation = true })
                    .navigationTitle((shelfPage ?? .library).title)
                    .focusedSceneValue(\.libraryImport, LibraryImportActions(
                        signedIn: library.account != nil, enabled: canImport, open: beginImport
                    ))
            }
        }
    }

    private var canImport: Bool {
        !importer && !signIn && !readingRecordPrivacy && library.working == nil
            && library.bookImport == nil && library.openingEntryID == nil && library.reader == nil
    }

    private func beginImport(sync: Bool) {
        guard canImport else { return }
        importSelection = (library.scopeID, sync && library.account != nil)
        importer = true
    }

    private func resetShelfBrowseState() {
        shelfScroll.reset()
        shelfFilter = .all
        shelfSearch = ""
    }

    private var shelfSidebar: some View {
        List(selection: $shelfPage) {
            Section("Leafhour") {
                shelfRow("My Shelf", icon: "books.vertical", page: .library)
                shelfRow("My Reflections", icon: "text.book.closed", page: .reflections)
                shelfRow("Community Picks", icon: "person.2", page: .community)
                shelfRow("Classics", icon: "book.closed", page: .classics)
                shelfRow("Devices", icon: "laptopcomputer.and.iphone", page: .devices)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 175, ideal: 205, max: 252)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Divider().padding(.bottom, 6)
                DesktopSourceUpdateControl(updater: sourceUpdater)
                Link(destination: leafhourDownloadsURL) {
                    Label {
                        if let version = releaseUpdater.availableVersion {
                            Text("Version \(version) available")
                        } else {
                            Text("Download Leafhour")
                        }
                    } icon: {
                        Image(systemName: releaseUpdater.availableVersion == nil ? "arrow.down.circle" : "arrow.down.circle.fill")
                    }
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(releaseUpdater.availableVersion == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                .help("Open Downloads")
                .accessibilityIdentifier("desktop-release-download")
                accountButton
            }
            .padding(.horizontal, 15)
            .padding(.bottom, 10)
        }
    }

    private func shelfRow(_ title: LocalizedStringKey, icon: String, page: ShelfPage) -> some View {
        Label {
            Text(title).font(.system(size: 13, weight: .medium))
        } icon: {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
        }
        .frame(minHeight: 26)
        .tag(page)
    }

    private var accountButton: some View {
        Group {
            if let account = library.account {
                Menu {
                    Button("Refresh Library") { Task { await library.refresh() } }
                    Button("Devices") { shelfPage = .devices }
                    Button("AI Reading Records…") { readingRecordPrivacy = true }
                    Button("Sign Out") {
                        Task {
                            do { try await library.signOut() }
                            catch { library.error = error.localizedDescription }
                        }
                    }
                } label: {
                    Label(account.email ?? String(localized: "Leafhour account"), systemImage: "person.crop.circle")
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("Leafhour account")
                .accessibilityValue(account.email ?? "")
                .help(account.email ?? String(localized: "Leafhour account"))
            } else {
                Button { signIn = true } label: {
                    Label("Sign In", systemImage: "person.crop.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }
        .font(.system(size: 12, weight: .medium))
        .frame(minHeight: 30, alignment: .leading)
        .disabled(library.working != nil)
    }
}

private struct DesktopReadingRecordPrivacy: View {
    let cloud: CloudLibraryClient
    let ownerID: String
    @Environment(\.dismiss) private var dismiss
    @State private var privacy: AccountPrivacy?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AI Reading Records").font(.headline).accessibilityAddTraits(.isHeader)
            Text("The configured reading model receives the reading history, recorded time, or progress needed to answer.")
                .foregroundStyle(.secondary)
            if let privacy, privacy.readingRecords != nil {
                Toggle("Let AI read my reading records", isOn: Binding(
                    get: { privacy.permitsReadingAI && privacy.readingRecords == true }, set: setAllowed
                ))
                .disabled(working || !privacy.permitsReadingAI)
                if !privacy.permitsReadingAI {
                    Text("Enable Reading AI from a Leafhour conversation first.").font(.caption)
                }
            } else if privacy != nil {
                Text("Reading records access is unavailable on this server.").font(.caption)
            } else if error == nil {
                ProgressView("Loading privacy settings…").controlSize(.small)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.callout).textSelection(.enabled)
                if privacy == nil {
                    Button("Retry") {
                        self.error = nil
                        Task { await refresh() }
                    }
                }
            }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .task(id: ownerID) { await refresh() }
    }

    private func refresh() async {
        do {
            let value = try await cloud.accountPrivacy(ownerID: ownerID)
            guard await cloud.activeAccount()?.id == ownerID else { return }
            privacy = value
        } catch {
            guard await cloud.activeAccount()?.id == ownerID else { return }
            self.error = error.localizedDescription
        }
    }

    private func setAllowed(_ allowed: Bool) {
        guard !working, let privacy, privacy.permitsReadingAI else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let value = try await cloud.saveAccountPrivacy(privacy.grants, stateVersion: privacy.stateVersion, ownerID: ownerID,
                                                                speechDisclosure: privacy.speechDisclosure, readingRecords: allowed)
                guard await cloud.activeAccount()?.id == ownerID else { return }
                self.privacy = value
            } catch {
                guard await cloud.activeAccount()?.id == ownerID else { return }
                self.error = error.localizedDescription
                await refresh()
            }
        }
    }
}

struct EngineSettingsView: View {
    @Bindable var settings: AgentSettings
    @State private var engine: Harness = .claude
    @State private var importer = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Picker("Default reading engine", selection: $settings.selected) {
                ForEach(settings.availableEngines) { Text($0.name).tag($0) }
            }
            Text("Leafhour uses your account. Local engines use the CLI and provider you set up on this Mac.")
                .foregroundStyle(.secondary)
            Section("Local Engines") {
                Picker("Configure", selection: $engine) {
                    ForEach(Harness.localEngines) { Text($0.name).tag($0) }
                }
                Group {
                    LabeledContent("Executable") {
                        HStack {
                            TextField("Detect automatically", text: binding(\.paths))
                                .labelsHidden()
                            Button("Choose…") { importer = true }
                        }
                    }
                    TextField("Model", text: binding(\.models), prompt: Text("Use CLI default"))
                }.disabled(settings.checking.contains(engine))
                LabeledContent("Status") {
                    if settings.checking.contains(engine) {
                        ProgressView("Checking connection…").controlSize(.small)
                    } else if let connection = settings.connected(engine) {
                        Label("Connected", systemImage: "checkmark.circle").foregroundStyle(.green)
                            .help(connection.configuration.executable.path)
                    } else if let error = settings.connectionErrors[engine] {
                        Label(error, systemImage: "exclamationmark.circle")
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    } else if let executable = settings.executable(for: engine) {
                        Label("Ready to test", systemImage: "terminal").foregroundStyle(.secondary).help(executable.path)
                    } else {
                        Label("Executable not found", systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                    }
                }
                if settings.connected(engine) != nil {
                    Button("Disconnect") { settings.disconnect(engine) }
                } else {
                    Button("Test and Connect") {
                        let selectedEngine = engine
                        Task { await settings.connect(selectedEngine) }
                    }
                    .disabled(settings.checking.contains(engine) || settings.executable(for: engine) == nil)
                    Text("The test sends a short sample prompt to the model provider. It contains no book content.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let url = engine.installURL {
                    Button("Setup instructions ↗") { openURL(url) }.buttonStyle(.link)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { settings.refreshConnections() }
        .onChange(of: settings.availableEngines) { _, _ in settings.refreshConnections() }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.item]) { result in
            if let file = try? result.get() { settings.paths[engine.id] = file.path }
        }
    }

    private func binding(_ key: ReferenceWritableKeyPath<AgentSettings, [String: String]>) -> Binding<String> {
        Binding(
            get: { settings[keyPath: key][engine.id, default: ""] },
            set: { settings[keyPath: key][engine.id] = $0 }
        )
    }
}
