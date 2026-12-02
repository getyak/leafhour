import Foundation
import XCTest
@testable import LeafhourMac

final class HarnessTransportTests: XCTestCase {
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

    private func fixture(_ script: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let executable = directory.appendingPathComponent("engine")
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return executable
    }
}
