import Foundation
import LeafhourCore

/// Engine-specific launch policy. The ACP connection knows only the protocol.
enum ACPReadingAgent {
    case codex

    func reply(executable: URL, model: String, prompt: String, tools: LibraryHarnessTools?,
               inherited: [String: String], timeout: Duration,
               onTool: @escaping @Sendable (ReadingToolUpdate) async -> Void,
               onText: @escaping @Sendable (String) async -> Void) async throws -> String {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("Leafhour-ACP-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let workspace = directory.appendingPathComponent("workspace", isDirectory: true)
        try files.createDirectory(at: workspace, withIntermediateDirectories: false)
        let environment = try launchEnvironment(executable: executable, model: model, directory: directory, inherited: inherited)
        let connection = ACPConnection(executable: executable, directory: workspace, environment: environment)
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    try await connection.reply(prompt: prompt, tools: tools, onTool: onTool, onText: onText)
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    connection.cancel()
                    throw HarnessFailure(message: String(localized: "The engine took too long to reply. You can retry or choose another engine."))
                }
                defer { group.cancelAll() }
                guard let reply = try await group.next() else { throw CancellationError() }
                return reply
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private func launchEnvironment(executable: URL, model: String, directory: URL, inherited: [String: String]) throws -> [String: String] {
        let permitted = Set(["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "CODEX_API_KEY"])
        var environment = inherited.filter { permitted.contains($0.key) || $0.key.hasPrefix("OPENAI_") }
        environment["PATH"] = ([executable.deletingLastPathComponent().path] + Harness.searchPaths).joined(separator: ":")
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"

        switch self {
        case .codex:
            // Use the user's file-backed Codex login without loading their
            // project settings, hooks, MCP servers, or previous sessions.
            let home = inherited["HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
            let profile = inherited["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".codex")
            let isolated = directory.appendingPathComponent("codex", isDirectory: true)
            try FileManager.default.createDirectory(at: isolated, withIntermediateDirectories: false)
            let login = profile.appendingPathComponent("auth.json")
            if FileManager.default.fileExists(atPath: login.path) {
                try FileManager.default.createSymbolicLink(at: isolated.appendingPathComponent("auth.json"), withDestinationURL: login)
            }
            let config = """
            cli_auth_credentials_store = "file"
            sandbox_mode = "read-only"
            approval_policy = "never"
            web_search = "disabled"

            [features]
            shell_tool = false
            unified_exec = false
            apps = false
            hooks = false
            plugins = false
            multi_agent = false
            image_generation = false
            memories = false
            skill_mcp_dependency_install = false
            skill_search = false
            skip_host_skill_discovery = true
            """
            try Data(config.utf8).write(to: isolated.appendingPathComponent("config.toml"), options: .atomic)
            environment["CODEX_HOME"] = isolated.path
            environment["INITIAL_AGENT_MODE"] = "read-only"
            environment["NO_BROWSER"] = "1"
            if !model.isEmpty {
                environment["CODEX_CONFIG"] = String(decoding: try CloudJSON.encode(["model": .string(model)]), as: UTF8.self)
            }
        }
        return environment
    }
}

/// One ACP v1 session per reading turn. There is one reader, and the Stop action
/// can write a cancellation notification while the reader awaits a response.
private final class ACPConnection: @unchecked Sendable {
    private let child = Process()
    private let process = HarnessProcess()
    private let input = Pipe()
    private let output = Pipe()
    private let directory: URL
    private let stateLock = NSLock()
    private let writeLock = NSLock()
    private var cancelled = false
    private var sessionID: String?
    private var nextRequestID = 0
    private var buffer = Data()

    init(executable: URL, directory: URL, environment: [String: String]) {
        self.directory = directory
        child.executableURL = executable
        child.currentDirectoryURL = directory
        child.environment = environment
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func reply(prompt: String, tools: LibraryHarnessTools?,
               onTool: @Sendable (ReadingToolUpdate) async -> Void,
               onText: @Sendable (String) async -> Void) async throws -> String {
        defer {
            writeLock.withLock { try? input.fileHandleForWriting.close() }
            // Closing stdin gives the adapter time to shut down Codex App Server.
            if child.isRunning {
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [process] in process.cancel() }
                child.waitUntilExit()
            }
            try? output.fileHandleForReading.close()
        }
        do { try process.launch(child) }
        catch is CancellationError { throw CancellationError() }
        catch { throw HarnessFailure(message: String(localized: "Couldn’t start the ACP adapter. Check its executable in Settings."), requiresReconnect: true) }

        let agent = try await request("initialize", [
            "protocolVersion": .number(1), "clientCapabilities": .object([:]),
            "clientInfo": .object(["name": .string("leafhour"), "version": .string("1")])
        ])
        guard agent["protocolVersion"].number == 1 else {
            throw HarnessFailure(message: String(localized: "The reading engine doesn’t support ACP v1."), requiresReconnect: true)
        }
        guard agent["agentCapabilities"]["mcpCapabilities"]["http"] == .bool(true) else {
            throw HarnessFailure(message: String(localized: "This ACP adapter cannot connect to the library tools."), requiresReconnect: true)
        }
        let session = try await request("session/new", [
            "cwd": .string(directory.path),
            "mcpServers": .array(tools.map { [$0.acpServer] } ?? [])
        ])
        guard let id = session["sessionId"].string, !id.isEmpty else { throw invalidResponse }
        try stateLock.withLock {
            if cancelled { throw CancellationError() }
            sessionID = id
        }
        var answer = ""
        var answerBytes = 0
        var toolCalls: [String: ReadingToolUpdate.Kind] = [:]
        let result = try await request("session/prompt", [
            "sessionId": .string(id),
            "prompt": .array([.object(["type": .string("text"), "text": .string(prompt)])])
        ]) { notification in
            let params = notification["params"]
            guard notification["method"].string == "session/update", params["sessionId"].string == id else { return }
            let update = params["update"]
            switch update["sessionUpdate"].string {
            case "agent_message_chunk":
                let content = update["content"]
                guard content["type"].string == "text", let text = content["text"].string else { return }
                answerBytes += text.utf8.count
                guard answerBytes <= 2_000_000 else { throw HarnessFailure(message: String(localized: "The reply is too large to display.")) }
                answer += text
                await onText(answer)
            case "tool_call", "tool_call_update":
                guard tools != nil, let callID = update["toolCallId"].string,
                      let status = ReadingToolUpdate.Status(rawValue: update["status"].string ?? "") else { return }
                let kind = toolCalls[callID] ?? ReadingToolUpdate.Kind(update: update)
                guard let kind else { return }
                if status.isRunning { toolCalls[callID] = kind }
                else { toolCalls.removeValue(forKey: callID) }
                await onTool(.init(id: callID, kind: kind, status: status))
            default: break
            }
        }
        if result["stopReason"].string == "cancelled" { throw CancellationError() }
        guard result["stopReason"].string == "end_turn", !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw HarnessFailure(message: String(localized: "The ACP engine ended without a complete reply. Check its model and sign-in in Terminal."))
        }
        try Task.checkCancellation()
        return answer
    }

    func cancel() {
        let state = stateLock.withLock {
            let first = !cancelled
            cancelled = true
            return (first, sessionID)
        }
        guard state.0 else { return }
        guard let sessionID = state.1 else { process.cancel(); return }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(600)) { [process] in process.cancel() }
        try? send(["method": .string("session/cancel"), "params": .object(["sessionId": .string(sessionID)])])
    }

    private var invalidResponse: HarnessFailure {
        HarnessFailure(message: String(localized: "The reading engine returned an invalid ACP response."), requiresReconnect: true)
    }

    private func request(_ method: String, _ params: [String: CloudJSON],
                         onNotification: (CloudJSON) async throws -> Void = { _ in }) async throws -> CloudJSON {
        try Task.checkCancellation()
        nextRequestID += 1
        let id = CloudJSON.number(Double(nextRequestID))
        try send(["id": id, "method": .string(method), "params": .object(params)])
        while let message = try receive() {
            try Task.checkCancellation()
            if let incomingMethod = message["method"].string {
                let incomingID = message["id"]
                if incomingID == .null {
                    try await onNotification(message)
                } else if incomingMethod == "session/request_permission" {
                    // Reading grants are enforced by Leafhour MCP. ACP cannot
                    // grant file access, terminal access, or extra MCP rights.
                    try send(["id": incomingID, "result": .object(["outcome": .object(["outcome": .string("cancelled")])])])
                } else {
                    try send(["id": incomingID, "error": .object(["code": .number(-32601), "message": .string("Method not supported")])])
                }
            } else if message["id"] == id {
                if message["error"] != .null {
                    let code = message["error"]["code"].number
                    if code == -32000 {
                        throw HarnessFailure(message: String(localized: "The ACP engine needs a model-provider sign-in. Check its sign-in in Terminal."), requiresReconnect: true)
                    }
                    throw HarnessFailure(message: String(localized: "The ACP engine could not complete the request. Check its model and sign-in in Terminal."))
                }
                guard message["result"] != .null else { throw invalidResponse }
                return message["result"]
            }
        }
        try Task.checkCancellation()
        throw HarnessFailure(message: String(localized: "The ACP adapter closed before responding. Check its version and sign-in in Terminal."), requiresReconnect: true)
    }

    private func send(_ fields: [String: CloudJSON]) throws {
        var message = fields
        message["jsonrpc"] = .string("2.0")
        var packet = try CloudJSON.encode(message)
        packet.append(10)
        try writeLock.withLock { try input.fileHandleForWriting.write(contentsOf: packet) }
    }

    private func receive() throws -> CloudJSON? {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                guard end - buffer.startIndex <= 8_388_608,
                      let message = try? CloudJSON.decode(Data(buffer[..<end])), message["jsonrpc"].string == "2.0" else { throw invalidResponse }
                buffer.removeSubrange(...end)
                return message
            }
            guard buffer.count <= 8_388_608 else { throw invalidResponse }
            let bytes = output.fileHandleForReading.availableData
            if bytes.isEmpty { return nil }
            buffer.append(bytes)
        }
    }
}

struct ReadingToolUpdate: Identifiable, Equatable, Sendable {
    enum Status: String, Sendable {
        case pending, inProgress = "in_progress", completed, failed
        var isRunning: Bool { self == .pending || self == .inProgress }
    }

    enum Kind: Equatable, Sendable {
        case questions, books, sources, citation, plan, save

        init?(update: CloudJSON) {
            let input = update["rawInput"]
            if input["server"].string == LibraryHarnessTools.serverName, let name = input["tool"].string {
                self.init(tool: name)
                return
            }
            let prefix = LibraryHarnessTools.serverName + ": "
            guard let title = update["title"].string, title.hasPrefix(prefix) else { return nil }
            self.init(tool: String(title.dropFirst(prefix.count)))
        }

        private init?(tool: String) {
            switch tool {
            case "reader_search_study_questions": self = .questions
            case "reader_list_books", "reader_get_outline": self = .books
            case "reader_search", "reader_read_chapter", "reader_get_evidence": self = .sources
            case "reader_cite": self = .citation
            case "reader_list_reading_plans", "reader_get_reading_plan": self = .plan
            case "reader_save_study_packet": self = .save
            default: return nil
            }
        }
    }

    let id: String
    let kind: Kind
    let status: Status
}
