import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins
import LeafhourCore

@MainActor @Observable final class ShelfShareFilePreparation {
    private(set) var files: [URL] = []
    private(set) var error: String?
    private(set) var preparing = false
    private var cached: [String: URL] = [:]
    private var scope: UUID?
    var preparedCount: Int { cached.count }
    var notice: String? { preparing ? L("正在准备书籍文件…") : error }
    func fail(_ message: String) { error = message }
    func prepare(ids: [String], scope: UUID, currentScope: () -> UUID, export: (String, Int) async throws -> URL) async {
        guard !preparing else { return }
        if self.scope != scope { cached = [:]; files = []; self.scope = scope }
        preparing = true; error = nil
        defer { preparing = false }
        do {
            for (index, id) in ids.enumerated() {
                try Task.checkCancellation()
                guard currentScope() == scope else { throw LibraryError.invalid(L("账号已切换，请在自己的书房重新准备文件。")) }
                if let ready = cached[id], FileManager.default.fileExists(atPath: ready.path) { continue }
                let file = try await export(id, index)
                try Task.checkCancellation()
                guard currentScope() == scope else { throw LibraryError.invalid(L("账号已切换，请在自己的书房重新准备文件。")) }
                cached[id] = file
            }
            files = ids.compactMap { cached[$0] }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
        if currentScope() != scope { files = []; cached = [:] }
    }
}

struct NativeShareContent {
    let title: String
    let author: String
    let text: String
    let attribution: String
    let location: String
    var url: URL?
    var contextBefore: String? = nil
    var contextAfter: String? = nil
    var plainText: String { [contextBefore.map { L("前文\n") + $0 } ?? "", text, contextAfter.map { L("后文\n") + $0 } ?? "", attribution, [title, author].filter { !$0.isEmpty }.joined(separator: " · "), location].filter { !$0.isEmpty }.joined(separator: "\n\n") }
    func selectedOnly(includeCitation: Bool, verifiedPublicURL: URL?) -> NativeShareContent {
        NativeShareContent(title: includeCitation ? title : "", author: includeCitation ? author : "", text: text,
                           attribution: attribution, location: includeCitation ? location : "", url: verifiedPublicURL)
    }
    static func attribution(quote: SelectedQuote, cached: ReadingTranslation?) -> String {
        guard quote.origin == "translation" else { return L("作者原文") }
        guard let variant = quote.variant, ["literal", "interpretive"].contains(variant) else { return L("译文 · 未核对") }
        let label = variant == "literal" ? L("直译") : L("意译")
        guard let cached, let source = quote.sourceText, cached.original == source,
              let offset = quote.translationOffset, offset >= 0,
              let text = variant == "literal" ? cached.literal : cached.interpretive else { return label + L(" · 未核对") }
        let current = text as NSString, length = (quote.text as NSString).length
        guard offset <= current.length, length <= current.length - offset,
              current.substring(with: NSRange(location: offset, length: length)) == quote.text else { return label + L(" · 未核对") }
        let status = variant == "literal" ? cached.literalStatus : cached.interpretiveStatus
        return label + (status == "reviewed" ? "" : status == "draft" ? L(" · 草稿") : L(" · 未核对"))
    }
}

enum NativeShareCardFormat: String, CaseIterable, Identifiable {
    case portrait, square, story
    var id: String { rawValue }
    var label: String { switch self { case .portrait: L("竖卡"); case .square: L("方形"); case .story: L("全屏") } }
    var height: CGFloat { switch self { case .portrait: 1350; case .square: 1080; case .story: 1920 } }
}

enum NativeShareCardStyle: String, CaseIterable, Identifiable {
    case paper, ink, night
    var id: String { rawValue }
    var title: String { switch self { case .paper: L("书页"); case .ink: L("划线"); case .night: L("墨色") } }
    var background: UIColor { switch self { case .paper: UIColor(red: 0.974, green: 0.965, blue: 0.937, alpha: 1); case .ink: UIColor(red: 0.978, green: 0.974, blue: 0.957, alpha: 1); case .night: UIColor(red: 0.10, green: 0.14, blue: 0.12, alpha: 1) } }
    var foreground: UIColor { self == .night ? UIColor(red: 0.92, green: 0.94, blue: 0.90, alpha: 1) : UIColor(red: 0.13, green: 0.17, blue: 0.14, alpha: 1) }
    var secondary: UIColor { self == .night ? UIColor(red: 0.69, green: 0.76, blue: 0.70, alpha: 1) : UIColor(red: 0.34, green: 0.39, blue: 0.35, alpha: 1) }
    var accent: UIColor { self == .night ? UIColor(red: 0.72, green: 0.82, blue: 0.73, alpha: 1) : UIColor(red: 0.24, green: 0.40, blue: 0.31, alpha: 1) }
}

enum NativeShareExportMode: String, CaseIterable, Identifiable { case content, card
    var id: String { rawValue }
    var title: String { self == .content ? L("内容") : L("卡片") }
}
enum NativeShareLineSpacing: String, CaseIterable, Identifiable { case tight, normal, loose
    var id: String { rawValue }
    var title: String { switch self { case .tight: L("紧凑"); case .normal: L("适中"); case .loose: L("舒展") } }
    var points: CGFloat { switch self { case .tight: 8; case .normal: 14; case .loose: 22 } }
}
enum NativeShareTypeface: String, CaseIterable, Identifiable { case reading, soft, plain
    var id: String { rawValue }
    func title(script: NativeShareTextScript) -> String {
        switch (script, self) {
        case (.chinese, .reading): L("宋体"); case (.chinese, .soft): L("楷体"); case (.chinese, .plain): L("黑体")
        case (.japanese, .reading): "明朝"; case (.japanese, .soft): "明朝・太字"; case (.japanese, .plain): "ゴシック"
        case (.latin, .reading): "Georgia"; case (.latin, .soft): "Charter"; case (.latin, .plain): "System"
        }
    }
}
enum NativeShareTextScript: Equatable { case chinese, japanese, latin
    static func dominant(in text: String) -> Self {
        var cjk = 0, kana = 0, latin = 0
        for value in text.unicodeScalars.map(\.value) {
            if (0x3040...0x30FF).contains(value) { kana += 1 }
            else if (0x3400...0x9FFF).contains(value) || (0x20000...0x323AF).contains(value) { cjk += 1 }
            else if (65...90).contains(value) || (97...122).contains(value) || (0xC0...0x24F).contains(value) { latin += 1 }
        }
        if kana > 0 && kana + cjk >= latin { return .japanese }
        return cjk > latin ? .chinese : .latin
    }
}
struct NativeShareCardOptions: Equatable {
    var mode: NativeShareExportMode = .card
    var fontSize: CGFloat = 48
    var spacing: NativeShareLineSpacing = .normal
    var typeface: NativeShareTypeface = .reading
    var includeBrand = false
    var includeQRCode = false
    var renderKey: String { [mode.rawValue, String(describing: fontSize), spacing.rawValue, typeface.rawValue, String(includeBrand), String(includeQRCode)].joined(separator: ":") }
}
@MainActor enum NativeShareTypography {
    static func font(text: String, size: CGFloat, face: NativeShareTypeface) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        switch NativeShareTextScript.dominant(in: text) {
        case .chinese:
            return ReaderTypography.font(style: face == .reading ? .serif : face == .soft ? .kai : .sans, size: Double(size), traits: traits)
        case .japanese:
            let names = face == .plain ? ["HiraginoSans-W3", "HiraKakuProN-W3"] : face == .soft ? ["HiraMinProN-W6", "HiraginoMinchoProN-W6"] : ["HiraMinProN-W3", "HiraginoMinchoProN-W3"]
            return names.compactMap { UIFont(name: $0, size: size) }.first ?? ReaderTypography.font(style: .serif, size: Double(size), traits: traits)
        case .latin:
            return ReaderTypography.font(style: face == .plain ? .sans : .serif, size: Double(size), traits: traits,
                latin: face == .plain ? .system : face == .soft ? .charter : .georgia)
        }
    }
}

struct NativeShareCardPage {
    let text: String
    let image: UIImage
    let quoteFontSize: CGFloat
    let bodyBounds: CGRect
    let footerY: CGFloat
    let citationBounds: CGRect
    let qrCodeBounds: CGRect?
    var brandBounds: CGRect? = nil
}

/// Actual UIKit text measurement and drawing use the same attributed strings.
/// https://developer.apple.com/documentation/uikit/uigraphicsimagerenderer
@MainActor enum NativeShareCardRenderer {
    static func pages(_ content: NativeShareContent, format: NativeShareCardFormat, style: NativeShareCardStyle = .paper, options: NativeShareCardOptions = .init()) throws -> [NativeShareCardPage] {
        guard options.fontSize.isFinite, (36...72).contains(options.fontSize),
              [content.text, content.title, content.author, content.location, content.attribution, content.contextBefore ?? "", content.contextAfter ?? ""].reduce(0, { $0 + $1.utf16.count }) <= 100_000 else {
            throw LibraryError.invalid(L("内容较长或字号无效，请分享完整文字；所选内容已全部保留。"))
        }
        let width: CGFloat = 1080, inset: CGFloat = 90, usable = width - inset * 2
        let qrCode = options.includeQRCode ? try shareQRCode(content.url, excerpt: !content.text.isEmpty) : nil
        let quoteSize = options.fontSize
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = options.spacing.points; paragraph.paragraphSpacing = options.spacing.points + 8
        paragraph.alignment = .natural; paragraph.baseWritingDirection = .natural; paragraph.lineBreakStrategy = .standard
        func attributed(_ text: String, size: CGFloat, color: UIColor, reading: Bool = false) -> NSAttributedString {
            let face = reading ? NativeShareTypography.font(text: content.text.isEmpty ? content.title : content.text, size: size, face: options.typeface) : UIFont.systemFont(ofSize: size)
            return NSAttributedString(string: text, attributes: [.font: face, .foregroundColor: color, .paragraphStyle: paragraph])
        }
        func height(_ value: NSAttributedString, width: CGFloat = usable) -> CGFloat {
            ceil(value.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height) + 2
        }
        let bodyText = content.text.isEmpty ? content.title : content.text
        let quote = NSMutableAttributedString(attributedString: attributed(bodyText, size: quoteSize, color: style.foreground, reading: true))
        if style == .ink && options.mode == .card && quote.length > 0 {
            quote.addAttribute(.backgroundColor, value: UIColor(red: 0.82, green: 0.79, blue: 0.42, alpha: 0.18), range: NSRange(location: 0, length: quote.length))
        }
        let contextSize: CGFloat = options.mode == .card ? 32 : quoteSize
        let contextWidth = options.mode == .card ? usable - 48 : usable
        let before = content.contextBefore.flatMap { $0.isEmpty ? nil : attributed($0, size: contextSize, color: style.secondary, reading: true) }
        let after = content.contextAfter.flatMap { $0.isEmpty ? nil : attributed($0, size: contextSize, color: style.secondary, reading: true) }
        let beforeHeight = before.map { height($0, width: contextWidth) + (options.mode == .card ? 48 : 0) } ?? 0
        let afterHeight = after.map { height($0, width: contextWidth) + (options.mode == .card ? 48 : 0) } ?? 0
        let brandBounds = options.includeBrand ? CGRect(x: inset, y: 58, width: 220, height: 42) : nil
        let top: CGFloat = options.mode == .content ? 64 : 110
        let beforeY = top + (brandBounds == nil ? 0 : 70)
        let bodyY = beforeY + (before == nil ? 0 : beforeHeight + 36)
        let bodyHeight = height(quote)
        let afterY = bodyY + bodyHeight + 36
        let contentEnd = afterY + (after == nil ? 0 : afterHeight + 28)
        let citationWidth = usable - (qrCode.map { $0.size.width + 44 } ?? 0)
        let citationText = [content.text.isEmpty ? "" : content.title, content.author, content.location, content.attribution].filter { !$0.isEmpty }.joined(separator: " · ")
        let citation = attributed(citationText, size: 27, color: style.secondary)
        let citationHeight = height(citation, width: citationWidth)
        let footerHeight = max(citationHeight, qrCode?.size.height ?? 0)
        let imageHeight = ceil(max(options.mode == .card ? format.height : 0, contentEnd + 54 + footerHeight + 80))
        // Keep the existing bitmap budget; never shrink, truncate or return a partial image.
        guard imageHeight <= 18_000 else { throw LibraryError.invalid(L("这段内容超出单张长图的安全尺寸，请分享完整文字；内容没有截断。")) }
        let footerY = imageHeight - footerHeight - 80
        let body = CGRect(x: inset, y: bodyY, width: usable, height: bodyHeight)
        let citationBounds = CGRect(x: inset, y: footerY, width: citationWidth, height: citationHeight)
        let qrBounds = qrCode.map { CGRect(x: width - inset - $0.size.width, y: footerY, width: $0.size.width, height: $0.size.height) }
        let imageFormat = UIGraphicsImageRendererFormat(); imageFormat.scale = 1; imageFormat.opaque = true; imageFormat.preferredRange = .standard
        func draw(_ value: NSAttributedString, y: CGFloat, width: CGFloat = usable) {
            value.draw(with: CGRect(x: inset, y: y, width: width, height: height(value, width: width)), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        func drawContext(_ value: NSAttributedString, y: CGFloat, h: CGFloat, context: CGContext) {
            guard options.mode == .card else { draw(value, y: y); return }
            let bounds = CGRect(x: inset, y: y, width: usable, height: h)
            let plate = UIGraphicsImageRenderer(size: bounds.size, format: imageFormat).image { renderer in
                style.background.setFill(); renderer.fill(CGRect(origin: .zero, size: bounds.size))
                value.draw(with: CGRect(x: 24, y: 24, width: contextWidth, height: h - 48), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
            context.saveGState(); UIBezierPath(roundedRect: bounds, cornerRadius: 20).addClip()
            if let source = CIImage(image: plate), let cg = CIContext().createCGImage(source.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 2.5]).cropped(to: source.extent), from: source.extent) {
                UIImage(cgImage: cg).draw(in: bounds)
            }
            style.background.withAlphaComponent(0.30).setFill(); context.fill(bounds)
            context.restoreGState()
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: imageHeight), format: imageFormat).image { renderer in
            style.background.setFill(); renderer.fill(CGRect(x: 0, y: 0, width: width, height: imageHeight))
            if let brandBounds { draw(attributed("Leafhour", size: 28, color: style.accent), y: brandBounds.minY, width: brandBounds.width) }
            if let before { drawContext(before, y: beforeY, h: beforeHeight, context: renderer.cgContext) }
            draw(quote, y: bodyY)
            if let after { drawContext(after, y: afterY, h: afterHeight, context: renderer.cgContext) }
            draw(citation, y: citationBounds.minY, width: citationWidth)
            if let qrCode, let qrBounds {
                renderer.cgContext.interpolationQuality = .none; qrCode.draw(in: qrBounds)
            }
        }
        return [NativeShareCardPage(text: content.text, image: image, quoteFontSize: quoteSize, bodyBounds: body, footerY: footerY, citationBounds: citationBounds, qrCodeBounds: qrBounds, brandBounds: brandBounds)]
    }

    /// Only existing content links are encoded; unknown parameters (including account tokens) are rejected.
    /// https://developer.apple.com/documentation/coreimage/cifilter-swift.class/qrcodegenerator()
    static func shareQRCode(_ url: URL?, excerpt: Bool, origin: URL = URL(string: "https://leafhour.com")!) throws -> UIImage? {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil, url.fragment == nil,
              let link = try? NativeBookLink(url, origin: origin) else { return nil }
        if excerpt {
            guard case .read(_, let passage, _) = link, passage != nil else { return nil }
        }
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(url.absoluteString.utf8); filter.correctionLevel = "M"
        guard let output = filter.outputImage, let code = CIContext().createCGImage(output, from: output.extent) else {
            throw LibraryError.invalid(L("二维码暂时无法生成，请使用完整文字或链接分享。"))
        }
        // Four white modules per side; integer scaling keeps every exported module sharp.
        let scale = max(1, 216 / (code.width + 8)), quiet = 4 * scale
        let size = CGSize(width: CGFloat((code.width + 8) * scale), height: CGFloat((code.height + 8) * scale))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true; format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(origin: .zero, size: size))
            renderer.cgContext.interpolationQuality = .none
            renderer.cgContext.setShouldAntialias(false)
            UIImage(cgImage: code).draw(in: CGRect(x: CGFloat(quiet), y: CGFloat(quiet), width: CGFloat(code.width * scale), height: CGFloat(code.height * scale)))
        }
    }
}

struct NativeActivityItems: Identifiable {
    let id = UUID()
    let values: [Any]
}

/// Each activity receives one chosen representation. The system lists installed destinations.
/// https://developer.apple.com/documentation/uikit/uiactivityviewcontroller
@MainActor struct NativeActivitySheet: UIViewControllerRepresentable {
    let selection: NativeActivityItems
    let completion: (Bool, Error?) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: selection.values, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in completion(completed, error) }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = controller.view; popover.sourceRect = CGRect(x: 1, y: 1, width: 1, height: 1); popover.permittedArrowDirections = []
        }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) { }
}

@MainActor struct ReaderSharePanel: View {
    @Environment(\.locale) private var interfaceLocale
    let session: ReaderSession
    let quote: SelectedQuote?
    let cloud: CloudLibraryClient?
    var paragraphBatch: ReaderParagraphBatch? = nil
    private var content: NativeShareContent {
        if let paragraphBatch {
            let labels = paragraphBatch.quotes.map { quote in
                NativeShareContent.attribution(quote: quote, cached: session.translations[quote.anchor.passageID])
            }
            let commonLabel = Set(labels).count == 1 ? labels.first : nil
            let text = commonLabel != nil ? paragraphBatch.text : zip(labels, paragraphBatch.quotes).map {
                $0.0 + "\n" + $0.1.text
            }.joined(separator: "\n\n")
            return NativeShareContent(title: session.book.title, author: session.book.author, text: text,
                attribution: commonLabel ?? L("选中的段落"), location: "", url: nil)
        }
        let chapter = quote.flatMap { selected in session.book.chapters.first { $0.id == selected.anchor.chapterID } }
        let cached = quote.flatMap { session.translations[$0.anchor.passageID] }
        let label = quote.map { NativeShareContent.attribution(quote: $0, cached: cached) } ?? L("书籍信息")
        return NativeShareContent(title: session.book.title, author: session.book.author, text: quote?.text ?? "", attribution: quote == nil ? L("书籍信息") : label, location: chapter?.title ?? "", url: nil)
    }
    private var cover: BookCoverResource? {
        guard quote == nil, let cloud, let book = session.book.cloud else { return nil }
        let path = "/api/library/books/" + CloudJSON.component(book.bookID) + "/cover?v=" + CloudJSON.component(book.contentVersion)
        return BookCoverResource(key: book.ownerID + ":" + path, book: nil, path: path,
                                 ownerID: book.ownerID, cloud: cloud, library: nil)
    }
    var body: some View {
        let _ = interfaceLocale
        NativeBookSharePanel(initial: content, cloud: cloud, cloudBookID: session.book.cloud?.bookID, passageID: quote?.anchor.passageID, contentVersion: session.book.cloud?.contentVersion, chapterID: quote?.anchor.chapterID, allowsGift: quote == nil && paragraphBatch == nil, giftCover: cover, embedded: true, closingBlocked: session.saving || session.saveError != nil)
    }
}

@MainActor struct NativeBookSharePanel: View {
    @Environment(\.locale) private var interfaceLocale
    let initial: NativeShareContent
    let cloud: CloudLibraryClient?
    let cloudBookID: String?
    var passageID: String? = nil
    var contentVersion: String? = nil
    var chapterID: String? = nil
    var allowsGift = true
    var giftCover: BookCoverResource? = nil
    var files: [URL] = []
    var fileNotice: String? = nil
    var retryFiles: (() -> Void)? = nil
    var embedded = false
    var closingBlocked = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.readerContinueReading) private var readerContinueReading
    @State private var content: NativeShareContent?
    @State private var format: NativeShareCardFormat = .portrait
    @State private var cardStyle: NativeShareCardStyle = .paper
    @State private var pages: [NativeShareCardPage] = []
    @State private var themePages: [String: [NativeShareCardPage]] = [:]
    @State private var options = NativeShareCardOptions()
    @State private var renderedKey: String?
    @State private var renderFailure: String?
    @State private var choseInitialTheme = false
    private enum ShareSheet: Identifiable {
        case gift(bookID: String, ownerID: String, session: UUID)
        case activity(NativeActivityItems)

        var id: String {
            switch self {
            case .gift: "gift"
            case .activity(let selection): selection.id.uuidString
            }
        }
    }

    @State private var shareSheet: ShareSheet?
    @State private var status: String?
    @State private var rendering = false
    @State private var giftSession: UUID?
    @State private var giftDraft = BookGiftDraft()
    @State private var ownerID: String?
    @State private var scopeReady = false
    @State private var includeCitation = false
    @State private var publicVerified = false
    private var current: NativeShareContent {
        let value = content ?? initial
        return initial.text.isEmpty ? value : value.selectedOnly(includeCitation: includeCitation || publicVerified, verifiedPublicURL: publicVerified ? value.url : nil)
    }
    private var textItems: [Any] { [current.plainText] + (current.url.map { [$0 as Any] } ?? []) }
    private var imageItems: [Any] { (themePages[cardStyle.rawValue] ?? pages).map { $0.image as Any } + (current.url.map { [$0 as Any] } ?? []) }
    private var renderKey: String { format.rawValue + ":" + options.renderKey }
    private var canExportImage: Bool { !rendering && renderedKey == renderKey && !pages.isEmpty && (cloud == nil || scopeReady) }
    private var effectiveOptions: NativeShareCardOptions {
        var result = options
        result.includeQRCode = options.includeQRCode && publicVerified
        return result
    }
    @ViewBuilder var body: some View {
        let _ = interfaceLocale
        if embedded { shareContent }
        else { NavigationStack { shareContent } }
    }
    private var shareContent: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if allowsGift, let cloudBookID, let cloud {
                        Button {
                            Task {
                                guard let ownerID, let session = try? await cloud.bookGiftSession(ownerID: ownerID) else { return }
                                if giftSession != session { giftDraft = BookGiftDraft() }
                                giftSession = session
                                shareSheet = .gift(bookID: cloudBookID, ownerID: ownerID, session: session)
                            }
                        } label: {
                            GiftLetterPaper {
                                Label(L("送出这本书"), systemImage: "envelope")
                                    .font(.headline).foregroundStyle(Color.accentColor)
                                Text(L("写下赠言，送出一封可以收进书房的信。"))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(ownerID == nil)
                            .accessibilityIdentifier("book-share-open-gift")
                    }
                    if rendering { ProgressView(L("正在排版…")).frame(maxWidth: .infinity, minHeight: 180) }
                    else if let image = pages.first?.image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
                            .accessibilityLabel(L("最终分享图预览")).accessibilityIdentifier("book-share-preview")
                    }
                    Picker(L("分享形式"), selection: $options.mode) {
                        ForEach(NativeShareExportMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("book-share-export-mode")
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(NativeShareCardStyle.allCases) { style in
                            Button { cardStyle = style } label: {
                                VStack(spacing: 6) {
                                    GeometryReader { geometry in
                                        if let image = themePages[style.rawValue]?.first?.image {
                                            Image(uiImage: image).resizable().scaledToFill()
                                                .frame(width: geometry.size.width, height: 72).clipped()
                                        } else { Color(uiColor: style.background) }
                                    }.frame(height: 72).clipShape(RoundedRectangle(cornerRadius: 6))
                                    Text(style.title).font(.caption)
                                }.frame(maxWidth: .infinity).padding(4)
                                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(cardStyle == style ? Color.leafInk : .clear, lineWidth: 1) }
                            }.buttonStyle(.plain).accessibilityLabel(style.title)
                                .accessibilityIdentifier("share-style-" + style.rawValue).accessibilityAddTraits(cardStyle == style ? .isSelected : [])
                        }
                    }
                    DisclosureGroup("Aa") {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack { Text(L("字号")); Spacer(); Text("\(Int(options.fontSize / 3)) pt").monospacedDigit() }
                            Slider(value: $options.fontSize, in: 36...72, step: 3).accessibilityLabel(L("分享字号")).accessibilityIdentifier("share-font-size")
                            Picker(L("行距"), selection: $options.spacing) {
                                ForEach(NativeShareLineSpacing.allCases) { Text($0.title).tag($0) }
                            }.pickerStyle(.segmented)
                            Picker(L("字体"), selection: $options.typeface) {
                                ForEach(NativeShareTypeface.allCases) { Text($0.title(script: NativeShareTextScript.dominant(in: current.text.isEmpty ? current.title : current.text))).tag($0) }
                            }
                            Toggle(L("Leafhour 标记"), isOn: $options.includeBrand)
                            if publicVerified {
                                Toggle(L("原文二维码"), isOn: $options.includeQRCode)
                            }
                        }.font(.subheadline).padding(.top, 12)
                    }
                    if !initial.text.isEmpty && !publicVerified {
                        Toggle(L("附上书名与作者"), isOn: $includeCitation).onChange(of: includeCitation) { _, _ in render() }
                        Text(L("默认只分享所选文字；私人书籍不会生成公开试读链接。")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if publicVerified, let url = current.url {
                        Link(destination: url) { Label(L("从这里试读公版原文"), systemImage: "arrow.up.right") }.frame(minHeight: 44)
                        Text(L("无需登录。链接定位公版原文；二维码默认关闭，可在 Aa 中打开。")).font(.footnote).foregroundStyle(.secondary)
                    }
                    DisclosureGroup(L("查看完整文字与出处")) {
                        Text(current.plainText).font(.subheadline).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                    }
                    VStack(spacing: 12) {
                        HStack {
                            Button { Task { await presentShare(images: false) } } label: { Label(L("分享文字"), systemImage: "text.quote").frame(minHeight: 44) }.accessibilityIdentifier("book-share-text")
                            Spacer()
                        }
                        HStack {
                            Button { Task { await copyText() } } label: { Label(L("复制完整文字"), systemImage: "doc.on.doc").frame(minHeight: 44) }.accessibilityIdentifier("book-share-copy-text")
                            Spacer()
                            Button { Task { await copyImage() } } label: { Label(L("复制图片"), systemImage: "photo.on.rectangle").frame(minHeight: 44) }.disabled(!canExportImage).accessibilityIdentifier("book-share-copy-image")
                        }
                    }
                    Text(L("卡片与文字只包含上方预览的内容，不包含私人笔记、草稿或阅读记录。系统会显示此设备可用的分享 App。")).font(.footnote).foregroundStyle(.secondary)
                    if allowsGift, cloudBookID == nil {
                        Text(L("此书只在这台设备上，还没有可供他人导入的链接。可分享书籍信息，或在书籍详情中导出文件。")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if !files.isEmpty {
                        DisclosureGroup(L("分享书籍文件")) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(L("本机书籍按原格式分享；云端正文阅读副本导出整本原文 TXT。不会带上私人笔记、草稿或阅读记录。")).font(.footnote).foregroundStyle(.secondary).padding(.top, 10)
                                ShareLink(items: files) { Label(L("分享这些文件"), systemImage: "doc").frame(minHeight: 44) }
                            }
                        }
                    } else if let fileNotice {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(fileNotice).font(.footnote).foregroundStyle(.secondary)
                            if let retryFiles { Button(L("重试准备文件"), action: retryFiles).frame(minHeight: 44).accessibilityIdentifier("book-share-retry-files") }
                        }
                    }
                    if let message = renderFailure ?? status { Text(message).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("book-share-status") }
                }.padding(22)
            }.background(Color.shelfPaper).accessibilityIdentifier("book-share-scroll")
                .safeAreaInset(edge: .bottom) {
                    Button { Task { await presentShare(images: true) } } label: {
                        Label(options.mode == .content ? L("分享内容长图") : L("分享卡片"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }.buttonStyle(.borderedProminent).disabled(!canExportImage)
                        .accessibilityIdentifier("book-share-image").padding(.horizontal, 22).padding(.vertical, 10).background(.bar)
                }
                .navigationTitle(initial.text.isEmpty ? L("分享本书") : L("分享摘录")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("完成")) {
                            if embedded { readerContinueReading?() }
                            else { dismiss() }
                        }.disabled(embedded && readerContinueReading == nil)
                            .accessibilityIdentifier("book-share-complete")
                    }
                }
                .interactiveDismissDisabled(closingBlocked)
                .task(id: renderKey) {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard !Task.isCancelled, renderedKey != renderKey else { return }; render()
                }
                .onChange(of: cardStyle) { _, value in pages = themePages[value.rawValue] ?? [] }
                .task {
                    if !choseInitialTheme {
                        choseInitialTheme = true
                        cardStyle = !initial.text.isEmpty && initial.text.count <= 200 ? .ink : .paper
                    }
                    await loadPublicLink()
                }
                .sheet(item: $shareSheet) { sheet in
                    switch sheet {
                    case .gift(let bookID, let ownerID, let session):
                        if let cloud {
                            BookGiftComposer(title: initial.title, author: initial.author, bookID: bookID,
                                             contentVersion: contentVersion, ownerID: ownerID, session: session,
                                             cloud: cloud, draft: $giftDraft, cover: giftCover)
                        }
                    case .activity(let selection):
                        NativeActivitySheet(selection: selection) { completed, error in
                            status = error == nil ? (completed ? L("已交给所选 App。") : nil) : L("分享暂未完成，可重试或分享完整文字。")
                        }
                    }
                }
    }
    private func render() {
        rendering = true
        defer { rendering = false }
        do {
            // Drop previous large bitmaps before rendering the next typography set.
            pages = []; themePages = [:]
            let value = current, selectedOptions = effectiveOptions
            var rendered: [String: [NativeShareCardPage]] = [:]
            for theme in NativeShareCardStyle.allCases {
                rendered[theme.rawValue] = try NativeShareCardRenderer.pages(value, format: format, style: theme, options: selectedOptions)
            }
            themePages = rendered; pages = rendered[cardStyle.rawValue] ?? []
            renderedKey = renderKey; renderFailure = nil
        } catch { pages = []; themePages = [:]; renderedKey = nil; renderFailure = error.localizedDescription }
    }
    private func validateShareScope() async -> Bool {
        guard cloud == nil || scopeReady else { return false }
        if let cloud, await cloud.activeAccount()?.id != ownerID {
            pages = []; themePages = [:]; content = nil; renderedKey = nil
            status = L("账号已切换，请回到自己的书房重新选择。"); return false
        }
        return true
    }
    private func copyText() async {
        guard await validateShareScope() else { return }
        UIPasteboard.general.string = current.plainText; status = L("已复制完整文字。")
    }
    private func copyImage() async {
        guard await validateShareScope(), canExportImage, let image = themePages[cardStyle.rawValue]?.first?.image else { return }
        UIPasteboard.general.image = image; status = L("已复制图片。")
    }
    private func presentShare(images: Bool) async {
        guard await validateShareScope(), !images || canExportImage else { return }
        shareSheet = .activity(NativeActivityItems(values: images ? imageItems : textItems))
    }
    private func loadPublicLink() async {
        guard let cloud else { scopeReady = true; return }
        defer { scopeReady = true }
        let account = await cloud.activeAccount()?.id
        ownerID = account
        guard let id = cloudBookID else { return }
        if let passageID, let contentVersion {
            do {
                let verified = try await cloud.publicReadingExcerpt(bookID: id, passageID: passageID, contentVersion: contentVersion, chapterID: chapterID)
                guard !Task.isCancelled, await cloud.activeAccount()?.id == account else { return }
                var next = initial; next.url = verified.url; content = next; publicVerified = true; render()
            } catch { /* Only a local selected-text card remains; no private fallback link. */ }
            return
        }
        guard let owner = account else { return }
        do {
            let remote = try await cloud.readableBook(bookID: id, ownerID: owner)
            guard !Task.isCancelled, await cloud.activeAccount()?.id == owner else { return }
            if let url = remote.publicReadingURL(origin: cloud.baseURL, passageID: passageID) {
                var next = initial; next.url = url; content = next; render()
            }
        } catch { /* Offline cards and complete text remain available. */ }
    }
}
