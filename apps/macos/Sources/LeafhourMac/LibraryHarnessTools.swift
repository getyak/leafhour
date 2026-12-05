import Foundation
import LeafhourCore

/// A short-lived, single-turn capability. Only its environment variable name
/// appears in the CLI configuration. The account credential stays with the app.
struct LibraryHarnessTools: Sendable {
    let url: URL
    let token: String

    private static let tokenKey = "LEAFHOUR_LIBRARY_TOOL_TOKEN"
    static let serverName = "leafhour"

    var acpServer: CloudJSON {
        .object(["type": .string("http"), "name": .string(Self.serverName), "url": .string(url.absoluteString),
                 "headers": .array([.object(["name": .string("Authorization"), "value": .string("Bearer " + token)])])])
    }

    func arguments(for engine: Harness, model: String, directory: URL, environment: inout [String: String]) throws -> [String] {
        environment[Self.tokenKey] = token
        let modelOption = model.isEmpty ? [] : ["--model", model]
        switch engine {
        case .codex:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            let address = String(decoding: try encoder.encode(url.absoluteString), as: UTF8.self)
            let server = "mcp_servers={\(Self.serverName)={url=\(address),bearer_token_env_var=\"\(Self.tokenKey)\",default_tools_approval_mode=\"approve\",required=true}}"
            return ["-a", "never", "exec", "--json", "--ephemeral", "--ignore-user-config", "--ignore-rules",
                    "--skip-git-repo-check", "--sandbox", "read-only", "-c", server, "-c", "features.shell_tool=false",
                    "-c", "features.unified_exec=false", "--disable", "apps"] + modelOption + ["-"]
        case .claude:
            let configuration = directory.appendingPathComponent("mcp.json")
            try writeConfig(mcp(type: "http"), to: configuration)
            return ["--print", "--restricted", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--no-session-persistence", "--strict-mcp-config", "--mcp-config", configuration.path,
                    "--tools", "", "--allowedTools", "mcp__\(Self.serverName)__*", "--permission-mode", "dontAsk"] + modelOption
        case .pi:
            try preparePi(directory: directory, environment: &environment)
            return ["--mode", "json", "--print", "--no-builtin-tools", "--no-extensions", "-e", "builtin:mcp",
                    "--no-skills", "--no-prompt-templates", "--no-context-files", "--no-session", "--no-approve"] + modelOption
        case .leafhour, .opencode, .codexACP:
            throw HarnessFailure(message: String(localized: "This engine is unavailable for library conversations."))
        }
    }

    private func mcp(type: String, exposure: String? = nil) -> [String: Any] {
        var server: [String: Any] = [
            "type": type, "url": url.absoluteString,
            "headers": ["Authorization": "Bearer ${\(Self.tokenKey)}"]
        ]
        if let exposure { server["exposure"] = exposure }
        return ["mcpServers": [Self.serverName: server]]
    }

    private func writeConfig(_ configuration: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: configuration, options: [.sortedKeys])
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw HarnessFailure(message: String(localized: "Couldn’t prepare the library tools."))
        }
    }

    private func preparePi(directory: URL, environment: inout [String: String]) throws {
        let manager = FileManager.default
        let isolated = directory.appendingPathComponent("pi", isDirectory: true)
        try manager.createDirectory(at: isolated, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let home = environment["HOME"].map { URL(fileURLWithPath: $0) } ?? manager.homeDirectoryForCurrentUser
        let profile = environment["PI_CODING_AGENT_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".pi/agent")
        for name in ["auth.json", "models.json"] {
            let original = profile.appendingPathComponent(name)
            if manager.fileExists(atPath: original.path) {
                try manager.createSymbolicLink(at: isolated.appendingPathComponent(name), withDestinationURL: original)
            }
        }
        let modelKeys = ["defaultProvider", "defaultModel", "defaultThinkingLevel"]
        if let data = try? Data(contentsOf: profile.appendingPathComponent("settings.json")),
           let settings = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            try writeConfig(settings.filter { modelKeys.contains($0.key) }, to: isolated.appendingPathComponent("settings.json"))
        }
        try writeConfig(mcp(type: "streamable-http", exposure: "direct"), to: isolated.appendingPathComponent("mcp.json"))
        environment["PI_CODING_AGENT_DIR"] = isolated.path
    }
}
