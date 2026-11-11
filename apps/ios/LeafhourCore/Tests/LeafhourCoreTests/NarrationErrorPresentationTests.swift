import XCTest
@testable import LeafhourCore

final class NarrationErrorPresentationTests: XCTestCase {
    private var appResources: Bundle {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return Bundle(path: ios.appendingPathComponent("Leafhour/Resources").path)!
    }

    func testKnownProviderFailuresHaveDistinctLocalizedRecoveryMessages() {
        let samples: [(raw: String, zh: String, en: String, ja: String)] = [
            ("MiniMax 连接失败或超时。", "MiniMax 连接失败或超时。", "MiniMax could not connect or timed out.", "MiniMax に接続できないか、タイムアウトしました。"),
            ("Qwen 连接失败或超时。", "Qwen 连接失败或超时。", "Qwen could not connect or timed out.", "Qwen に接続できないか、タイムアウトしました。"),
            ("ElevenLabs 连接失败或超时。", "ElevenLabs 连接失败或超时。", "ElevenLabs could not connect or timed out.", "ElevenLabs に接続できないか、タイムアウトしました。"),
            ("MiniMax API key 无效。", "MiniMax 凭据无法使用。", "MiniMax credentials cannot be used.", "MiniMax の認証情報を使用できません。"),
            ("Qwen API key 无效。", "Qwen 凭据无法使用。", "Qwen credentials cannot be used.", "Qwen の認証情報を使用できません。"),
            ("ElevenLabs 凭据无法使用。", "ElevenLabs 凭据无法使用。", "ElevenLabs credentials cannot be used.", "ElevenLabs の認証情報を使用できません。"),
            ("ElevenLabs 额度不足。", "ElevenLabs 额度不足。", "ElevenLabs has insufficient credits.", "ElevenLabs の利用残高が不足しています。"),
            ("Qwen 请求过于频繁。", "Qwen 请求过于频繁。", "Too many requests to Qwen. Try again later.", "Qwen へのリクエストが多すぎます。しばらくしてから再試行してください。"),
            ("MiniMax API 配置不完整。", "MiniMax 尚未配置。", "MiniMax is not configured.", "MiniMax が設定されていません。"),
            ("MiniMax 生成失败。", "MiniMax 生成失败。", "MiniMax generation failed.", "MiniMax の生成に失敗しました。"),
            ("ElevenLabs 声音未能准备好，请稍后重试。", "ElevenLabs 声音未能准备好，请稍后重试。", "ElevenLabs could not prepare the audio. Try again later.", "ElevenLabs の音声を準備できませんでした。しばらくしてから再試行してください。"),
            ("Qwen 返回数据格式无效。", "Qwen 返回数据格式无效。", "Qwen returned an invalid response format.", "Qwen の応答形式が無効です。"),
            ("Qwen 声音文件格式无效。", "Qwen 返回音频格式无效。", "Qwen returned an invalid audio format.", "Qwen の音声形式が無効です。"),
            ("Qwen 音频下载失败。", "Qwen 音频下载失败。", "The Qwen audio download failed.", "Qwen の音声をダウンロードできませんでした。"),
            ("自然声音文件格式无效。", "自然声音文件格式无效。", "The cloud audio file format is invalid.", "クラウド音声のファイル形式が無効です。"),
            ("Gemini 声音服务连接失败或超时，请稍后重试。", "Gemini 连接失败或超时。", "Gemini could not connect or timed out.", "Gemini に接続できないか、タイムアウトしました。"),
            ("Gemini 声音服务额度不足，请检查 Google 配置。", "Gemini 声音服务额度不足，请检查 Google 配置。", "Gemini has insufficient credits. Check your Google configuration.", "Gemini の利用残高が不足しています。Google の設定を確認してください。"),
            ("Gemini 模型或语音配置无效，请检查服务配置。", "Gemini 模型或语音配置无效，请检查服务配置。", "The Gemini model or voice configuration is invalid. Check the service configuration.", "Gemini のモデルまたは音声の設定が無効です。サービスの設定を確認してください。"),
            ("Gemini 声音生成失败，文字仍已保留。", "Gemini 声音生成失败，文字仍已保留。", "Gemini audio generation failed. Your text is still saved.", "Gemini の音声生成に失敗しました。テキストは保持されています。"),
            ("Gemini 声音接收中断，请重新生成这一段。", "Gemini 声音接收中断，请重新生成这一段。", "Gemini audio reception was interrupted. Generate this passage again.", "Gemini の音声受信が中断されました。この段落の音声を再生成してください。"),
            ("Gemini API Key 无效或没有模型权限，请检查 Google 官方配置。", "Gemini API Key 无效或没有模型权限，请检查 Google 官方配置。", "Gemini credentials are invalid or lack model access. Check your Google configuration.", "Gemini の認証情報が無効か、モデルへのアクセス権がありません。Google の設定を確認してください。"),
            ("Gemini 额度已用完或请求较多，请检查配额后重试。", "Gemini 额度已用完或请求较多，请检查配额后重试。", "Gemini quota is exhausted or too many requests were sent. Check your quota before retrying.", "Gemini の割り当てを使い切ったか、リクエストが多すぎます。割り当てを確認してから再試行してください。")
        ]
        for sample in samples {
            for (language, expected) in [(InterfaceLanguage.chinese, sample.zh), (.english, sample.en), (.japanese, sample.ja)] {
                XCTAssertEqual(NarrationErrorPresentation.text(sample.raw, language: language, bundle: appResources), expected, sample.raw)
            }
        }
    }

    func testUnknownMessagesAndNearMatchesRemainVerbatim() {
        let literals = ["My book {0}: MiniMax 连接失败或超时。", "MiniMax 连接失败或超时。\n用户备注 {1} 100%", "MiniMax 连接失败或超时", " Custom provider {0} {1} %s ", "", "Qwen API key 无效。 "]
        for language in InterfaceLanguage.allCases {
            for raw in literals {
                XCTAssertEqual(NarrationErrorPresentation.text(raw, language: language, bundle: appResources), raw)
            }
        }
    }

    func testSameRawFailureRendersAgainAfterAnExplicitLanguageChange() {
        let suite = "NarrationErrorPresentationTests.\(UUID())", raw = "MiniMax 连接失败或超时。"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        InterfaceLanguage.saveSelection("en", defaults: defaults)
        XCTAssertEqual(NarrationErrorPresentation.text(raw, language: .current(defaults: defaults), bundle: appResources), "MiniMax could not connect or timed out.")
        InterfaceLanguage.saveSelection("ja", defaults: defaults)
        XCTAssertEqual(NarrationErrorPresentation.text(raw, language: .current(defaults: defaults), bundle: appResources), "MiniMax に接続できないか、タイムアウトしました。")
    }
}
