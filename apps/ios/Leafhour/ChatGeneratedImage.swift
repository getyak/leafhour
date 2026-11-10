import SwiftUI
import CryptoKit
import LeafhourCore

struct ChatGeneratedImage: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let prompt: String
    let model: String
    let mimeType: String
    let bytes: Int
    let sha256: String
    let width: Int
    let height: Int
    let url: String
    var isValid: Bool {
        UUID(uuidString: id) != nil && url == "/api/library/chat-images/" + id && mimeType == "image/png"
        && bytes > 0 && bytes <= 12 * 1024 * 1024 && width > 0 && width <= 4096 && height > 0 && height <= 4096
        && width * height <= 12_000_000 && sha256.count == 64 && sha256.allSatisfy { "0123456789abcdef".contains($0) }
        && !title.isEmpty && title.count <= 120 && !prompt.isEmpty && prompt.utf16.count <= 4000
    }
    func verified(_ data: Data) throws -> Data {
        guard isValid, data.count == bytes, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw CloudRequestError(status: 422, message: L("图片校验失败。"))
        }
        return data
    }
}

struct ChatGeneratedImageView: View {
    @Environment(\.locale) private var interfaceLocale
    let image: ChatGeneratedImage
    let resolve: () async throws -> Data
    @State private var content: UIImage?
    @State private var failed = false
    @State private var attempt = UUID()
    var body: some View {
        let _ = interfaceLocale
        VStack(alignment: .leading, spacing: 5) {
            if let content {
                Image(uiImage: content).resizable().scaledToFit()
                    .accessibilityLabel(image.title)
            } else if failed {
                Button { attempt = UUID() } label: { Label(L("重试加载图片"), systemImage: "arrow.clockwise") }
                    .frame(minHeight: 44)
            } else {
                ProgressView().frame(maxWidth: .infinity).frame(height: 140)
            }
            Text("AI · " + image.title).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("chat-generated-image-" + image.id)
        .task(id: attempt) {
            content = nil; failed = false
            do {
                let bytes = try image.verified(await resolve())
                try Task.checkCancellation()
                guard let decoded = UIImage(data: bytes) else {
                    throw CloudRequestError(status: 422, message: L("图片无法加载。"))
                }
                content = decoded
            } catch is CancellationError { }
            catch { failed = true }
        }
    }
}
