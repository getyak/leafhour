import Foundation
import Observation

@MainActor @Observable
final class AgentSettings {
    struct Configuration: Codable, Equatable {
        let executable: URL
        let resolvedExecutable: URL
        let modifiedAt: Date
        let size: Int
        let model: String
    }

    struct Connection: Codable, Equatable {
        let id: UUID
        let configuration: Configuration
    }

    private let defaults: UserDefaults
    private var selection: Harness
    private var librarySelection: Harness
    private var connections: [String: Connection] {
        didSet { defaults.set(try? JSONEncoder().encode(connections), forKey: "verifiedReadingEngines") }
    }
    private(set) var checking = Set<Harness>()
    private(set) var connectionErrors: [Harness: String] = [:]
    var paths: [String: String] {
        didSet {
            defaults.set(paths, forKey: "enginePaths")
            for engine in Harness.localEngines where paths[engine.id] != oldValue[engine.id] { disconnect(engine) }
        }
    }
    var models: [String: String] {
        didSet {
            defaults.set(models, forKey: "engineModels")
            for engine in Harness.localEngines where models[engine.id] != oldValue[engine.id] { disconnect(engine) }
        }
    }

    var selected: Harness {
        get { selection }
        set {
            guard availableEngines.contains(newValue) else { return }
            selection = newValue
            defaults.set(newValue.rawValue, forKey: "readingEngine")
        }
    }

    private var connectedEngines: [Harness] { [.leafhour] + Harness.localEngines.filter { connected($0) != nil } }

    var availableEngines: [Harness] { connectedEngines.filter(\.supportsBookConversation) }
    var availableLibraryEngines: [Harness] { connectedEngines.filter(\.supportsLibraryConversation) }

    var selectedForLibrary: Harness {
        get { librarySelection }
        set {
            guard availableLibraryEngines.contains(newValue) else { return }
            librarySelection = newValue
            defaults.set(newValue.rawValue, forKey: "libraryReadingEngine")
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selection = defaults.string(forKey: "readingEngine").flatMap(Harness.init(rawValue:)) ?? .leafhour
        librarySelection = defaults.string(forKey: "libraryReadingEngine").flatMap(Harness.init(rawValue:)) ?? .leafhour
        paths = defaults.dictionary(forKey: "enginePaths") as? [String: String] ?? [:]
        models = defaults.dictionary(forKey: "engineModels") as? [String: String] ?? [:]
        connections = defaults.data(forKey: "verifiedReadingEngines").flatMap {
            try? JSONDecoder().decode([String: Connection].self, from: $0)
        } ?? [:]
        refreshConnections()
    }

    func executable(for engine: Harness) -> URL? {
        engine.executable(custom: paths[engine.id, default: ""])
    }

    private func configuration(for engine: Harness) -> Configuration? {
        guard let executable = executable(for: engine) else { return nil }
        let resolved = executable.resolvingSymlinksInPath()
        guard let metadata = try? resolved.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = metadata.contentModificationDate, let size = metadata.fileSize else { return nil }
        return Configuration(executable: executable, resolvedExecutable: resolved, modifiedAt: modified, size: size,
                             model: models[engine.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func connected(_ engine: Harness) -> Connection? {
        guard let connection = connections[engine.id], configuration(for: engine) == connection.configuration else { return nil }
        return connection
    }

    func refreshConnections() {
        for engine in Harness.localEngines where connections[engine.id] != nil && connected(engine) == nil {
            disconnect(engine)
        }
        if !availableEngines.contains(selected) { selected = .leafhour }
        if !availableLibraryEngines.contains(librarySelection) { selectedForLibrary = .leafhour }
    }

    func connect(_ engine: Harness) async {
        guard engine != .leafhour, !checking.contains(engine), connected(engine) == nil else { return }
        disconnect(engine)
        guard let config = configuration(for: engine) else {
            connectionErrors[engine] = String(localized: "Executable not found")
            return
        }
        checking.insert(engine)
        defer { checking.remove(engine) }
        do {
            _ = try await LocalHarness.reply(using: engine, executable: config.executable, model: config.model,
                                             prompt: "Leafhour connection test. Reply with OK.", timeout: .seconds(30)) { _ in }
            try Task.checkCancellation()
            if configuration(for: engine) == config {
                connections[engine.id] = Connection(id: UUID(), configuration: config)
            }
        } catch is CancellationError {
        } catch {
            if configuration(for: engine) == config { connectionErrors[engine] = error.localizedDescription }
        }
    }

    func disconnect(_ engine: Harness) {
        if connections[engine.id] != nil { connections.removeValue(forKey: engine.id) }
        connectionErrors[engine] = nil
        if selected == engine { selected = .leafhour }
        if librarySelection == engine { selectedForLibrary = .leafhour }
    }

    func requireReconnect(_ engine: Harness, connection: Connection, error: Error) {
        guard connections[engine.id] == connection else { return }
        disconnect(engine)
        connectionErrors[engine] = error.localizedDescription
    }
}
