import Foundation

/// Presentation of recognized product errors only; unrecognized service text is opaque.
public enum NarrationErrorPresentation {
    public static func text(_ raw: String, language: InterfaceLanguage = .current(), bundle: Bundle = .main) -> String {
        guard let copy = recognized(raw) else { return raw }
        return InterfaceCopy.text(copy, language: language, bundle: bundle)
    }

    private enum Provider: String { case miniMax = "MiniMax", qwen = "Qwen", elevenLabs = "ElevenLabs", gemini = "Gemini" }
    private enum Failure { case connection, credentials, credits, rateLimit, configuration, generation, preparation, audioFormat, responseFormat }
    private static func copy(_ failure: Failure, _ provider: Provider) -> InterfaceText {
        switch failure {
        case .connection: return "\(provider.rawValue) 连接失败或超时。"
        case .credentials: return "\(provider.rawValue) 凭据无法使用。"
        case .credits: return "\(provider.rawValue) 额度不足。"
        case .rateLimit: return "\(provider.rawValue) 请求过于频繁。"
        case .configuration: return "\(provider.rawValue) 尚未配置。"
        case .generation: return "\(provider.rawValue) 生成失败。"
        case .preparation: return "\(provider.rawValue) 声音未能准备好，请稍后重试。"
        case .audioFormat: return "\(provider.rawValue) 返回音频格式无效。"
        case .responseFormat: return "\(provider.rawValue) 返回数据格式无效。"
        }
    }

    // Match the complete product-owned message. No trimming, substring replacement,
    // provider-name parsing or localization of arbitrary server/user content.
    private static func recognized(_ raw: String) -> InterfaceText? {
        switch raw {
        case "MiniMax 连接失败或超时。": return copy(.connection, .miniMax)
        case "Qwen 连接失败或超时。": return copy(.connection, .qwen)
        case "ElevenLabs 连接失败或超时。": return copy(.connection, .elevenLabs)
        case "Gemini 声音服务连接失败或超时，请稍后重试。": return copy(.connection, .gemini)
        case "MiniMax API key 无效。": return copy(.credentials, .miniMax)
        case "Qwen API key 无效。": return copy(.credentials, .qwen)
        case "ElevenLabs API key 无效。", "ElevenLabs 凭据无法使用。": return copy(.credentials, .elevenLabs)
        case "ElevenLabs 额度不足。": return copy(.credits, .elevenLabs)
        case "MiniMax 请求过于频繁。": return copy(.rateLimit, .miniMax)
        case "Qwen 请求过于频繁。": return copy(.rateLimit, .qwen)
        case "ElevenLabs 请求过于频繁。": return copy(.rateLimit, .elevenLabs)
        case "MiniMax API 配置不完整。": return copy(.configuration, .miniMax)
        case "Qwen API key 未配置。": return copy(.configuration, .qwen)
        case "ElevenLabs API key 未配置。", "ElevenLabs 尚未配置。": return copy(.configuration, .elevenLabs)
        case "声音服务尚未配置，请填写 GEMINI_API_KEY。": return copy(.configuration, .gemini)
        case "MiniMax 生成失败。": return copy(.generation, .miniMax)
        case "Qwen 生成失败。": return copy(.generation, .qwen)
        case "ElevenLabs 生成失败。": return copy(.generation, .elevenLabs)
        case "ElevenLabs 声音未能准备好，请稍后重试。": return copy(.preparation, .elevenLabs)
        case "ElevenLabs 返回音频格式无效。", "ElevenLabs 返回的不是有效 MP3。": return copy(.audioFormat, .elevenLabs)
        case "Qwen 声音文件格式无效。": return copy(.audioFormat, .qwen)
        case "MiniMax 返回数据格式无效。": return copy(.responseFormat, .miniMax)
        case "Qwen 返回数据格式无效。": return copy(.responseFormat, .qwen)
        case "Qwen 音频地址无效。": return "Qwen 音频地址无效。"
        case "Qwen 音频下载失败。": return "Qwen 音频下载失败。"
        case "自然声音文件无效。": return "自然声音文件无效。"
        case "自然声音文件格式无效。": return "自然声音文件格式无效。"
        case "声音格式无效，没有开始播放。": return "声音格式无效，没有开始播放。"
        case "声音文件超过存储上限，请缩短范围。": return "声音文件超过存储上限，请缩短范围。"
        case "朗读制作额度不足。": return "朗读制作额度不足。"
        case "朗读服务凭据无法使用。": return "朗读服务凭据无法使用。"
        case "这次声音制作未能确认，请稍后核对。": return "这次声音制作未能确认，请稍后核对。"
        case "Gemini 声音服务额度不足，请检查 Google 配置。": return "Gemini 声音服务额度不足，请检查 Google 配置。"
        case "Gemini 额度已用完或请求较多，请检查配额后重试。": return "Gemini 额度已用完或请求较多，请检查配额后重试。"
        case "Gemini API Key 无效或没有模型权限，请检查 Google 官方配置。": return "Gemini API Key 无效或没有模型权限，请检查 Google 官方配置。"
        case "Gemini 模型或语音配置无效，请检查服务配置。": return "Gemini 模型或语音配置无效，请检查服务配置。"
        case "Gemini 声音生成失败，文字仍已保留。": return "Gemini 声音生成失败，文字仍已保留。"
        case "Gemini 声音接收中断，请重新生成这一段。": return "Gemini 声音接收中断，请重新生成这一段。"
        default: return nil
        }
    }
}
