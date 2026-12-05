import Foundation
import LeafhourCore

enum Harness: String, Codable, CaseIterable, Identifiable, Sendable {
    case leafhour, claude, codex, pi, opencode
    case codexACP = "codex-acp"
    var id: String { rawValue }
    static var localEngines: [Self] { allCases.filter { $0 != .leafhour } }
    var supportsBookConversation: Bool { self != .codexACP }
    var supportsLibraryConversation: Bool { self != .opencode }
    var libraryProviderID: String { self == .codexACP ? Self.codex.id : id }
    var acpAgent: ACPReadingAgent? { self == .codexACP ? .codex : nil }
    var name: String {
        switch self {
        case .leafhour: "Leafhour"
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .codexACP: "Codex (ACP)"
        case .pi: "Pi"
        case .opencode: "OpenCode"
        }
    }
    var icon: String { self == .leafhour ? "leaf" : "terminal" }
    var installURL: URL? {
        switch self {
        case .leafhour: nil
        case .claude: URL(string: "https://code.claude.com/docs/en/setup")
        case .codex: URL(string: "https://developers.openai.com/codex/cli")
        case .codexACP: URL(string: "https://github.com/agentclientprotocol/codex-acp#installation")
        case .pi: URL(string: "https://pi.dev")
        case .opencode: URL(string: "https://opencode.ai/docs/")
        }
    }

    func executable(custom: String = "") -> URL? {
        if self == .leafhour { return nil }
        let path = (custom.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        let candidates: [URL]
        if path.isEmpty {
            candidates = Self.searchPaths.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(rawValue) }
        } else {
            guard path.hasPrefix("/") else { return nil }
            candidates = [URL(fileURLWithPath: path)]
        }
        return candidates.first {
            FileManager.default.isExecutableFile(atPath: $0.path)
                && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false
        }
    }

    static let searchPaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let versionRoots = [".nvm/versions/node", ".local/share/mise/installs/node", ".local/share/fnm/node-versions"]
        let versionBins = versionRoots.flatMap { root in
            let rootURL = home.appendingPathComponent(root)
            let versions = (try? FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil)) ?? []
            return versions.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
                .flatMap { [$0.appendingPathComponent("bin").path, $0.appendingPathComponent("installation/bin").path] }
        }
        let inherited = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        return inherited + [".local/bin", ".opencode/bin", ".bun/bin", ".volta/bin", ".npm-global/bin"]
            .map { home.appendingPathComponent($0).path } + versionBins + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    }()

    func arguments(model: String, attachment: URL? = nil, openCodeMajor: Int? = nil) -> [String] {
        let modelOption = model.isEmpty ? [] : ["--model", model]
        switch self {
        case .leafhour, .codexACP: return []
        case .claude:
            return ["--print", "--restricted", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--no-session-persistence", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#, "--tools", ""] + modelOption
        case .codex:
            return ["-a", "never", "exec", "--json", "--ephemeral", "--ignore-user-config",
                    "--skip-git-repo-check", "--sandbox", "read-only", "-c", "mcp_servers={}",
                    "-c", "features.shell_tool=false", "-c", "features.unified_exec=false", "--disable", "apps"] + modelOption + ["-"]
        case .pi:
            return ["--mode", "json", "--print", "--no-tools", "--no-extensions", "--no-skills",
                    "--no-prompt-templates", "--no-context-files", "--no-mcp", "--no-session"] + modelOption
        case .opencode:
            guard let attachment, let openCodeMajor else { return [] }
            let isolation = openCodeMajor == 2 ? ["--standalone", "--archived"] : ["--pure", "--dir", attachment.deletingLastPathComponent().path]
            return ["run"] + isolation + ["--format", "json", "--title", "Leafhour reading"] + modelOption
                + ["--file", attachment.path, "--", "Answer the reading question in the attached request. Use no tools."]
        }
    }
}

struct HarnessFailure: LocalizedError {
    let message: String
    let requiresReconnect: Bool
    var errorDescription: String? { message }

    init(message: String, requiresReconnect: Bool = false) {
        self.message = message
        self.requiresReconnect = requiresReconnect
    }
}

struct HarnessEventDecoder {
    let harness: Harness
    private(set) var answer = ""
    private(set) var failed = false
    private(set) var failureHint = ""
    private var codexCompleted: [String] = []
    private var codexPartial = ""

    init(harness: Harness) { self.harness = harness }

    mutating func consume(_ line: Data) -> String? {
        guard let value = try? CloudJSON.decode(line) else { return nil }
        let type = value["type"].string
        let before = answer
        switch harness {
        case .claude:
            if type == "stream_event", value["event"]["type"].string == "content_block_delta",
               value["event"]["delta"]["type"].string == "text_delta" {
                answer += value["event"]["delta"]["text"].string ?? ""
            }
            if type == "result" {
                failed = value["is_error"] == .bool(true)
                if failed { failureHint = value["result"].string ?? value["subtype"].string ?? "" }
                if !failed, let result = value["result"].string { answer = result }
            }
        case .codex:
            if (type == "item.updated" || type == "item.completed"), value["item"]["type"].string == "agent_message",
               let string = value["item"]["text"].string {
                if type == "item.completed" { codexCompleted.append(string); codexPartial = "" }
                else { codexPartial = string }
                answer = (codexCompleted + (codexPartial.isEmpty ? [] : [codexPartial])).joined(separator: "\n\n")
            }
            if type == "turn.failed" { failed = true; failureHint = value["error"]["message"].string ?? "" }
        case .pi:
            if type == "message_update", value["assistantMessageEvent"]["type"].string == "text_delta" {
                answer += value["assistantMessageEvent"]["delta"].string ?? ""
            }
            if type == "agent_end", let final = value["messages"].array.last(where: { $0["role"].string == "assistant" }) {
                failed = ["error", "aborted"].contains(final["stopReason"].string ?? "")
                if failed { failureHint = final["errorMessage"].string ?? "" }
                let blocks = final["content"].array.filter { $0["type"].string == "text" }.compactMap { $0["text"].string }
                if !blocks.isEmpty { answer = blocks.joined(separator: "\n\n") }
            }
        case .opencode:
            if type == "text", value["part"]["type"].string == "text" { answer += value["part"]["text"].string ?? "" }
            if type == "error" {
                failed = true
                failureHint = [value["error"]["name"].string, value["error"]["message"].string, value["error"]["data"]["message"].string]
                    .compactMap { $0 }.joined(separator: " ")
            }
        case .leafhour, .codexACP: break
        }
        return before == answer ? nil : answer
    }
}

final class HarnessProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func launch(_ process: Process) throws {
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            try process.run()
            self.process = process
        }
    }

    func cancel() {
        let active = lock.withLock {
            cancelled = true
            return process
        }
        guard let active, active.isRunning else { return }
        active.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if active.isRunning { kill(active.processIdentifier, SIGKILL) }
        }
    }
}

enum LocalHarness {
    static func reply(using harness: Harness, executable: URL, model: String, prompt: String,
                      libraryTools: LibraryHarnessTools? = nil,
                      environment: [String: String] = ProcessInfo.processInfo.environment, timeout: Duration = .seconds(180),
                      onTool: @escaping @Sendable (ReadingToolUpdate) async -> Void = { _ in },
                      onText: @escaping @Sendable (String) async -> Void) async throws -> String {
        if let agent = harness.acpAgent {
            return try await agent.reply(executable: executable, model: model, prompt: prompt,
                                         tools: libraryTools, inherited: environment, timeout: timeout,
                                         onTool: onTool, onText: onText)
        }
        let process = HarnessProcess()
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    try await run(using: harness, executable: executable, model: model, prompt: prompt, libraryTools: libraryTools,
                                  inherited: environment, process: process, onText: onText)
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    process.cancel()
                    throw HarnessFailure(message: String(localized: "The engine took too long to reply. You can retry or choose another engine."))
                }
                defer { group.cancelAll(); process.cancel() }
                guard let answer = try await group.next() else { throw CancellationError() }
                return answer
            }
        } onCancel: {
            process.cancel()
        }
    }

    private static func run(using harness: Harness, executable: URL, model: String, prompt: String,
                            libraryTools: LibraryHarnessTools?, inherited: [String: String], process: HarnessProcess,
                            onText: @escaping @Sendable (String) async -> Void) async throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Leafhour-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }

        // Finder launches without a login shell. Pass only CLI/runtime configuration and model credentials.
        let configKeys = Set(["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "CODEX_HOME",
                              "PI_CODING_AGENT_DIR", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"])
        let providerPrefixes: [String] = switch harness {
        case .claude: ["ANTHROPIC_"]
        case .codex, .codexACP: ["OPENAI_"]
        case .pi, .opencode: ["ANTHROPIC_", "OPENAI_", "OPENROUTER_", "OPENCODE_API_KEY", "GOOGLE_API_KEY",
                             "GEMINI_API_KEY", "MISTRAL_API_KEY", "GROQ_API_KEY", "DEEPSEEK_API_KEY"]
        case .leafhour: []
        }
        var environment = inherited.filter { key, _ in
            configKeys.contains(key) || providerPrefixes.contains { key.hasPrefix($0) }
        }
        environment["PATH"] = ([executable.deletingLastPathComponent().path] + Harness.searchPaths).joined(separator: ":")
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"

        let request = directory.appendingPathComponent("reading-request.txt")
        guard FileManager.default.createFile(atPath: request.path, contents: Data(prompt.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw HarnessFailure(message: "Couldn’t prepare the reading request.")
        }

        let child = Process()
        child.executableURL = executable
        if harness == .opencode {
            let major = try detectOpenCodeMajor(executable, directory: directory, environment: environment, process: process)
            let providerConfig = try openCodeProviderConfig(environment: &environment, directory: directory)
            environment["XDG_CONFIG_HOME"] = directory.path
            environment["XDG_STATE_HOME"] = directory.path
            if major == 2 {
                var policy = providerConfig
                policy["permissions"] = [["action": "*", "resource": "*", "effect": "deny"]]
                policy["policies"] = [["action": "tool.use", "resource": "*", "effect": "deny"]]
                policy["experimental"] = ["subagent_depth": 0]
                try JSONSerialization.data(withJSONObject: policy).write(to: directory.appendingPathComponent("opencode.json"))
            } else {
                environment["OPENCODE_DISABLE_PROJECT_CONFIG"] = "1"
                environment["OPENCODE_DISABLE_AUTOUPDATE"] = "1"
                environment["OPENCODE_DISABLE_DEFAULT_PLUGINS"] = "1"
                var policy = providerConfig
                policy["share"] = "disabled"
                policy["permission"] = ["*": "deny"]
                let configuration = try JSONSerialization.data(withJSONObject: policy)
                let configDirectory = directory.appendingPathComponent("opencode", isDirectory: true)
                try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                let configFile = configDirectory.appendingPathComponent("opencode.json")
                guard FileManager.default.createFile(atPath: configFile.path, contents: configuration, attributes: [.posixPermissions: 0o600]) else {
                    throw HarnessFailure(message: "Couldn’t prepare the OpenCode provider configuration.")
                }
                environment["OPENCODE_CONFIG"] = configFile.path
                environment["OPENCODE_PERMISSION"] = #"{"*":"deny"}"#
            }
            child.arguments = harness.arguments(model: model, attachment: request, openCodeMajor: major)
            child.standardInput = FileHandle.nullDevice
        } else {
            if let libraryTools {
                child.arguments = try libraryTools.arguments(for: harness, model: model, directory: directory, environment: &environment)
            } else {
                child.arguments = harness.arguments(model: model)
            }
            child.standardInput = try FileHandle(forReadingFrom: request)
            try FileManager.default.removeItem(at: request)
        }
        child.currentDirectoryURL = directory
        child.environment = environment
        let output = Pipe()
        child.standardOutput = output
        let diagnostics = directory.appendingPathComponent("diagnostics")
        guard FileManager.default.createFile(atPath: diagnostics.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw HarnessFailure(message: "Couldn’t prepare the local engine.")
        }
        let diagnosticsWriter = try FileHandle(forWritingTo: diagnostics)
        defer { try? diagnosticsWriter.close() }
        child.standardError = diagnosticsWriter
        do { try process.launch(child) }
        catch is CancellationError { throw CancellationError() }
        catch { throw HarnessFailure(message: String(localized: "Couldn’t start \(harness.name). Check its executable in Settings."), requiresReconnect: true) }

        let reader = output.fileHandleForReading
        defer { try? reader.close() }
        var buffer = Data()
        var decoder = HarnessEventDecoder(harness: harness)
        while true {
            try Task.checkCancellation()
            let bytes = reader.availableData
            if bytes.isEmpty { break }
            buffer.append(bytes)
            while let end = buffer.firstIndex(of: 10) {
                if let text = decoder.consume(Data(buffer[..<end])) {
                    guard text.utf8.count < 2_000_000 else { throw HarnessFailure(message: "The reply is too large to display.") }
                    await onText(text)
                }
                buffer.removeSubrange(...end)
            }
            guard buffer.count < 2_000_000 else { throw HarnessFailure(message: "The engine returned an oversized response.") }
        }
        if !buffer.isEmpty { _ = decoder.consume(buffer) }
        child.waitUntilExit()
        try Task.checkCancellation()
        guard child.terminationStatus == 0, !decoder.failed, !decoder.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let file = try? FileHandle(forReadingFrom: diagnostics)
            defer { try? file?.close() }
            let detail = (try? file?.read(upToCount: 12_000)) ?? Data()
            let hint = decoder.failureHint + " " + String(decoding: detail, as: UTF8.self)
            throw failure(for: harness, diagnostics: hint)
        }
        return decoder.answer
    }

    private static func failure(for harness: Harness, diagnostics: String) -> HarnessFailure {
        let message = diagnostics.lowercased()
        if ["unknown option", "unrecognized option", "unknown argument"].contains(where: message.contains) {
            return HarnessFailure(message: String(localized: "This version of \(harness.name) isn’t compatible with the reading adapter. Check the CLI version."), requiresReconnect: true)
        }
        if ["unauthorized", "401", "not logged in", "apikey", "api key", "authentication", "credentials"].contains(where: message.contains) {
            return HarnessFailure(message: String(localized: "\(harness.name) couldn’t authenticate with its model provider. Check the CLI’s sign-in or API key."), requiresReconnect: true)
        }
        if ["modelnotfound", "model not found", "no models", "unknown model"].contains(where: message.contains) {
            return HarnessFailure(message: String(localized: "\(harness.name) couldn’t find the configured model. Check the model in AI Engines settings."), requiresReconnect: true)
        }
        if ["connection", "econnrefused", "fetch failed", "network", "timed out", "dns"].contains(where: message.contains) {
            return HarnessFailure(message: String(localized: "\(harness.name) couldn’t reach its model provider. Check your connection and provider settings."))
        }
        if ["listen", "eaddrinuse", "eacces", "permission denied", "operation not permitted"].contains(where: message.contains) {
            return HarnessFailure(message: String(localized: "\(harness.name) couldn’t start its local runtime. Check that it can run from this Mac."))
        }
        return HarnessFailure(message: String(localized: "\(harness.name) returned no reply. Check its sign-in, model and CLI version in Terminal."))
    }

    private static func openCodeProviderConfig(environment: inout [String: String], directory: URL) throws -> [String: Any] {
        let home = environment["HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        let configRoot = environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".config")
        let configDirectory = configRoot.appendingPathComponent("opencode", isDirectory: true)
        let allowed = Set(["provider", "model", "small_model", "enabled_providers", "disabled_providers"])
        var config: [String: Any] = [:]
        for name in ["opencode.json", "opencode.jsonc"] {
            let url = configDirectory.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            guard let bytes = try? Data(contentsOf: url),
                  let value = (try? JSONSerialization.jsonObject(with: bytes, options: [.json5Allowed])) as? [String: Any] else {
                throw HarnessFailure(message: String(localized: "OpenCode’s provider configuration isn’t a JSON object."), requiresReconnect: true)
            }
            config.merge(value.filter { allowed.contains($0.key) }) { _, current in current }
        }
        let dataRoot = environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".local/share")
        let location = directory.appendingPathComponent("data/opencode", isDirectory: true)
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let login = dataRoot.appendingPathComponent("opencode/auth.json")
        if FileManager.default.fileExists(atPath: login.path) {
            try FileManager.default.copyItem(at: login, to: location.appendingPathComponent("auth.json"))
        }
        environment["XDG_DATA_HOME"] = location.deletingLastPathComponent().path
        return config
    }

    private static func detectOpenCodeMajor(_ executable: URL, directory: URL, environment: [String: String],
                                           process: HarnessProcess) throws -> Int {
        let version = Process()
        let output = Pipe()
        version.executableURL = executable
        version.arguments = ["--version"]
        version.currentDirectoryURL = directory
        version.environment = environment
        version.standardInput = FileHandle.nullDevice
        version.standardError = FileHandle.nullDevice
        version.standardOutput = output
        try process.launch(version)
        // A version probe is independent of provider sign-in.
        let limit = DispatchWorkItem { if version.isRunning { version.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: limit)
        defer { limit.cancel() }
        let bytes = try output.fileHandleForReading.read(upToCount: 4096) ?? Data()
        version.waitUntilExit()
        try Task.checkCancellation()
        let versionText = String(decoding: bytes, as: UTF8.self)
        let major = versionText.split(whereSeparator: \.isNewline).compactMap { line -> Int? in
            let value = line.trimmingCharacters(in: .whitespaces)
            let digits = value.hasPrefix("v") ? value.dropFirst() : value[...]
            guard digits.contains(".") else { return nil }
            return Int(digits.prefix(while: \.isNumber))
        }.last
        guard version.terminationStatus == 0, let major, [1, 2].contains(major) else {
            throw HarnessFailure(message: String(localized: "Choose a supported OpenCode 1.x or 2.x executable in Settings."), requiresReconnect: true)
        }
        return major
    }

}
