import Foundation
import XCTest
@testable import LeafhourMac

final class HarnessTransportTests: XCTestCase {
    func testCodexACPUsesAnInteractiveSessionAndKeepsLibraryGrantOutOfLaunchArguments() async throws {
        let executable = try fixture("""
        #!/bin/sh
        [ "$#" = 0 ] || exit 3
        IFS= read -r frame
        case "$frame" in *initialize*protocolVersion*|*protocolVersion*initialize*) ;; *) exit 4 ;; esac
        printf '%s\\n' '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"mcpCapabilities":{"http":true}}}}'
        IFS= read -r frame
        case "$frame" in *mcpServers*|*session*) ;; *) exit 5 ;; esac
        case "$frame" in *'Bearer fixture-only'*'leafhour'*|*'leafhour'*'Bearer fixture-only'*) ;; *) exit 6 ;; esac
        printf '%s\\n' '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"reading"}}'
        IFS= read -r frame
        case "$frame" in *'Plan this reading.'*) ;; *) exit 7 ;; esac
        printf '%s\\n' '{"jsonrpc":"2.0","id":100,"method":"session/request_permission","params":{"sessionId":"reading"}}'
        IFS= read -r frame
        case "$frame" in *cancelled*) ;; *) exit 8 ;; esac
        printf '%s\\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"reading","update":{"sessionUpdate":"tool_call","toolCallId":"find","title":"leafhour: reader_search_study_questions","status":"in_progress"}}}'
        printf '%s\\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"reading","update":{"sessionUpdate":"tool_call_update","toolCallId":"find","status":"completed"}}}'
        printf '%s\\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"reading","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"A grounded plan."}}}}'
        printf '%s\\n' '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}'
        """)
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let engine = try XCTUnwrap(Harness(rawValue: "codex-acp"))
        XCTAssertFalse(engine.supportsBookConversation)
        XCTAssertTrue(engine.supportsLibraryConversation)
        XCTAssertEqual(engine.libraryProviderID, Harness.codex.id)
        let tools = LibraryHarnessTools(url: URL(string: "https://leafhour.invalid/api/library/mac-harness/mcp")!,
                                        token: "fixture-only")
        let started = expectation(description: "Recognized a reading tool start")
        let completed = expectation(description: "Matched the completion to that same tool")
        let reply = try await LocalHarness.reply(using: engine, executable: executable, model: "", prompt: "Plan this reading.",
            libraryTools: tools, timeout: .seconds(5), onTool: { event in
                XCTAssertEqual(event.kind, .questions)
                XCTAssertEqual(event.id, "find")
                switch event.status {
                case .inProgress: started.fulfill()
                case .completed: completed.fulfill()
                default: XCTFail("Unexpected reading tool state")
                }
            }, onText: { _ in })
        XCTAssertEqual(reply, "A grounded plan.")
        await fulfillment(of: [started, completed], timeout: 1, enforceOrder: true)
    }

    func testStoppingACPNotifiesItsSessionBeforeReturningCancellation() async throws {
        let executable = try fixture("""
        #!/bin/sh
        IFS= read -r frame
        printf '%s\\n' '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"mcpCapabilities":{"http":true}}}}'
        IFS= read -r frame
        printf '%s\\n' '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"reading"}}'
        IFS= read -r frame
        printf '%s\\n' '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"reading","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Started."}}}}'
        IFS= read -r frame
        case "$frame" in *cancel*reading*|*reading*cancel*) ;; *) exit 9 ;; esac
        /usr/bin/touch "$(/usr/bin/dirname "$0")/cancel-observed"
        printf '%s\\n' '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"cancelled"}}'
        """)
        let directory = executable.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = expectation(description: "Adapter began the prompt")
        let work = Task {
            try await LocalHarness.reply(using: .codexACP, executable: executable, model: "",
                                         prompt: "Read this.", timeout: .seconds(5)) { _ in started.fulfill() }
        }
        await fulfillment(of: [started], timeout: 4)
        work.cancel()
        do {
            _ = try await work.value
            XCTFail("Cancellation returned a completed answer")
        } catch is CancellationError { }
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("cancel-observed").path))
    }

    func testDecoderKeepsOnlyAssistantText() throws {
        var claude = HarnessEventDecoder(harness: .claude)
        XCTAssertNil(claude.consume(Data(#"{"type":"system","subtype":"init"}"#.utf8)))
        XCTAssertNil(claude.consume(Data(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"private"}}}"#.utf8)))
        XCTAssertEqual(claude.consume(Data(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"The rabbit"}}}"#.utf8)), "The rabbit")
        XCTAssertEqual(claude.consume(Data(#"{"type":"result","result":"The rabbit interrupts her.","is_error":false}"#.utf8)), "The rabbit interrupts her.")

        var codex = HarnessEventDecoder(harness: .codex)
        XCTAssertNil(codex.consume(Data(#"{"type":"item.completed","item":{"type":"command_execution","aggregated_output":"ignored"}}"#.utf8)))
        XCTAssertEqual(codex.consume(Data(#"{"type":"item.updated","item":{"type":"agent_message","text":"An"}}"#.utf8)), "An")
        XCTAssertEqual(codex.consume(Data(#"{"type":"item.completed","item":{"type":"agent_message","text":"An answer."}}"#.utf8)), "An answer.")

        var pi = HarnessEventDecoder(harness: .pi)
        XCTAssertEqual(pi.consume(Data(#"{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"A passage."}}"#.utf8)), "A passage.")
        XCTAssertNil(pi.consume(Data(#"{"type":"agent_end","messages":[{"role":"assistant","content":[{"type":"text","text":"A passage."},{"type":"thinking","thinking":"hidden"}]}]}"#.utf8)))
        XCTAssertEqual(pi.answer, "A passage.")

        var openCode = HarnessEventDecoder(harness: .opencode)
        XCTAssertEqual(openCode.consume(Data(#"{"type":"text","part":{"type":"text","text":"An"}} "#.utf8)), "An")
        XCTAssertEqual(openCode.consume(Data(#"{"type":"text","part":{"type":"text","text":" answer."}}"#.utf8)), "An answer.")
        XCTAssertNil(openCode.consume(Data(#"{"type":"error","error":{"message":"provider failed"}}"#.utf8)))
        XCTAssertTrue(openCode.failed)
    }

    func testAllHarnessesPassTheQuestionWithoutPuttingItInCommandArguments() async throws {
        let secretMarker = "A private fixture — 東京"
        let records: [Harness: String] = [
            .claude: #"{"type":"result","is_error":false,"result":"Grounded answer."}"#,
            .codex: #"{"type":"item.completed","item":{"type":"agent_message","text":"Grounded answer."}}"#,
            .pi: #"{"type":"agent_end","messages":[{"role":"assistant","content":[{"type":"text","text":"Grounded answer."}]}]}"#,
            .opencode: #"{"type":"text","part":{"type":"text","text":"Grounded answer."}}"#
        ]
        for engine in [Harness.claude, .codex, .pi, .opencode] {
            let versions: [Int?] = engine == .opencode ? [1, 2] : [nil]
            for version in versions {
                let expected = try XCTUnwrap(records[engine])
                let check: String
                if let version {
                    let flag = version == 2 ? "--standalone" : "--pure"
                    check = """
                    if [ "$1" = "--version" ]; then printf '%s\\n' '\(version).3.0'; exit 0; fi
                    seen=0
                    while [ "$#" -gt 0 ]; do
                        if [ "$1" = "\(flag)" ]; then seen=1; fi
                        if [ "$1" = "--file" ]; then shift; payload=$(/bin/cat "$1"); fi
                        shift
                    done
                    [ "$seen" = 1 ] || exit 4
                    """
                } else {
                    check = #"payload=$(/bin/cat)"#
                }
                let credentialCheck = switch engine {
                case .claude: #"[ "$ANTHROPIC_API_KEY" = 'claude-fixture' ] && [ "$ANTHROPIC_BASE_URL" = 'https://claude.invalid' ] && [ -z "$OPENAI_API_KEY" ]"#
                case .codex: #"[ "$OPENAI_API_KEY" = 'codex-fixture' ] && [ "$OPENAI_BASE_URL" = 'https://codex.invalid' ] && [ -z "$ANTHROPIC_API_KEY" ]"#
                default: #"[ "$OPENAI_API_KEY" = 'codex-fixture' ] && [ "$ANTHROPIC_API_KEY" = 'claude-fixture' ]"#
                }
                let executable = try fixture("""
                #!/bin/sh
                case "$*" in *'A private fixture'*) exit 3 ;; esac
                \(check)
                \(credentialCheck) || exit 6
                [ "$payload" = '\(secretMarker)' ] || exit 5
                printf '%s\\n' '\(expected)'
                """)
                defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
                let reply = try await LocalHarness.reply(using: engine, executable: executable, model: "", prompt: secretMarker,
                                                         environment: [
                                                            "HOME": executable.deletingLastPathComponent().path,
                                                            "OPENAI_API_KEY": "codex-fixture", "OPENAI_BASE_URL": "https://codex.invalid",
                                                            "ANTHROPIC_API_KEY": "claude-fixture", "ANTHROPIC_BASE_URL": "https://claude.invalid",
                                                         ]) { _ in }
                XCTAssertEqual(reply, "Grounded answer.")
            }
        }
    }

    func testStoppingLocalEngineCancelsItsProcess() async throws {
        let directory = try fixture("""
        #!/bin/sh
        trap 'exit 0' TERM
        printf '%s\\n' '{"type":"item.completed","item":{"type":"agent_message","text":"Started."}}'
        exec /bin/sleep 20
        """)
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let started = expectation(description: "engine streamed a response")
        let work = Task {
            try await LocalHarness.reply(using: .codex, executable: directory, model: "", prompt: "Read this.") { text in
                if text == "Started." { started.fulfill() }
            }
        }
        await fulfillment(of: [started], timeout: 5)
        work.cancel()
        do {
            _ = try await work.value
            XCTFail("Cancellation returned a completed answer")
        } catch is CancellationError { }
    }

    @MainActor
    func testReadingEngineBecomesSelectableOnlyAfterAConnectionReply() async throws {
        let executable = try fixture("""
        #!/bin/sh
        [ "$(/bin/cat)" = 'Leafhour connection test. Reply with OK.' ] || exit 9
        printf '%s\n' '{"type":"item.completed","item":{"type":"agent_message","text":"OK"}}'
        """)
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let suite = "leafhour-connected-engine-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Harness.codex.rawValue, forKey: "readingEngine")
        defaults.set([Harness.codex.id: executable.path], forKey: "enginePaths")
        let settings = AgentSettings(defaults: defaults)
        XCTAssertNotNil(settings.executable(for: .codex))
        XCTAssertEqual(settings.availableEngines, [.leafhour])
        XCTAssertEqual(settings.selected, .leafhour)
        settings.selected = .codex
        XCTAssertEqual(settings.selected, .leafhour)

        await settings.connect(.codex)
        XCTAssertEqual(settings.availableEngines, [.leafhour, .codex])
        XCTAssertEqual(settings.selected, .leafhour)
        settings.selected = .codex
        let restored = AgentSettings(defaults: defaults)
        XCTAssertEqual(restored.selected, .codex)
        XCTAssertEqual(restored.availableEngines, [.leafhour, .codex])
        restored.models[Harness.codex.id] = "different-model"
        XCTAssertEqual(restored.selected, .leafhour)
        XCTAssertEqual(restored.availableEngines, [.leafhour])

        await restored.connect(.codex)
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: executable)
        XCTAssertEqual(restored.availableEngines, [.leafhour])
        let changed = AgentSettings(defaults: defaults)
        XCTAssertEqual(changed.availableEngines, [.leafhour])
        XCTAssertNil(changed.connected(.codex))
    }

    @MainActor
    func testIncompatibleCLIStaysOutOfReaderOptionsAndShowsAnExplanationInSettings() async throws {
        let executable = try fixture("""
        #!/bin/sh
        printf '%s\n' "Unknown option: --no-mcp" >&2
        exit 1
        """)
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let suite = "leafhour-incompatible-engine-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AgentSettings(defaults: defaults)
        settings.paths[Harness.pi.id] = executable.path
        await settings.connect(.pi)
        XCTAssertEqual(settings.availableEngines, [.leafhour])
        XCTAssertNotNil(settings.connectionErrors[.pi])
        XCTAssertFalse(settings.checking.contains(.pi))
    }

    @MainActor
    func testLibraryEngineSelectionIsIndependentAndRevertsWhenDisconnected() async throws {
        let executable = try fixture("""
        #!/bin/sh
        /bin/cat >/dev/null
        printf '%s\n' '{"type":"item.completed","item":{"type":"agent_message","text":"OK"}}'
        """)
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let suite = "leafhour-library-engine-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AgentSettings(defaults: defaults)
        settings.paths[Harness.codex.id] = executable.path
        await settings.connect(.codex)
        XCTAssertEqual(settings.availableLibraryEngines, [.leafhour, .codex])

        settings.selectedForLibrary = .codex
        XCTAssertEqual(settings.selected, .leafhour)
        XCTAssertEqual(AgentSettings(defaults: defaults).selectedForLibrary, .codex)
        settings.disconnect(.codex)
        XCTAssertEqual(settings.selectedForLibrary, .leafhour)
    }

    func testLibraryToolsUseAnIsolatedCapabilityAndNoAccountCredential() throws {
        let fileSystem = FileManager.default
        let root = fileSystem.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileSystem.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fileSystem.removeItem(at: root) }
        let token = "single-turn-bearer"
        let scope = LibraryHarnessTools(url: URL(string: "https://leafhour.invalid/api/library/mac-harness/mcp")!, token: token)
        for engine in [Harness.codex, .claude, .pi] {
            let directory = root.appendingPathComponent(engine.id)
            try fileSystem.createDirectory(at: directory, withIntermediateDirectories: false)
            var environment = ["PI_CODING_AGENT_DIR": root.appendingPathComponent("profile").path]
            let arguments = try scope.arguments(for: engine, model: "", directory: directory, environment: &environment)
            XCTAssertEqual(environment["LEAFHOUR_LIBRARY_TOOL_TOKEN"], token)
            XCTAssertFalse(arguments.joined(separator: " ").contains(token))
            XCTAssertTrue(arguments.contains(engine == .codex ? "--ignore-user-config" : engine == .pi ? "--no-builtin-tools" : "--strict-mcp-config"))
            if engine == .codex {
                XCTAssertTrue(arguments.contains { $0.contains("default_tools_approval_mode") })
            } else {
                let configuration = engine == .pi ? directory.appendingPathComponent("pi") : directory
                let file = try String(contentsOf: configuration.appendingPathComponent("mcp.json"), encoding: .utf8)
                XCTAssertTrue(file.contains("${LEAFHOUR_LIBRARY_TOOL_TOKEN}"))
                XCTAssertFalse(file.contains(token))
            }
        }
    }

    private func fixture(_ script: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let executable = directory.appendingPathComponent("engine")
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return executable
    }
}
