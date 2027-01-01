import XCTest
import UIKit
import SwiftUI
import CoreImage
import CoreText
@testable import Leafhour
import LeafhourCore

@MainActor final class BookShareCardTests: XCTestCase {
    private func decodedLinks(in image: UIImage) throws -> [String] {
        let exported = try XCTUnwrap(CIImage(data: XCTUnwrap(image.pngData())))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        return detector.features(in: exported).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    func testBackCoverRendersReaderWordsAndLocationsWithoutLinksAndExtendsForLongCopy() throws {
        let copy = JacketCopy(language: .chinese)
        let locale = Locale(identifier: "zh-Hans")
        func render(_ thought: String) throws -> UIImage {
            try XCTUnwrap(JacketImprint(title: "一张书页", author: "匿名", thought: thought,
                places: ["开篇  ·  第 2 段", "终章  ·  第 3 段"], finished: nil,
                tint: BookBinding.cloth("一张书页"), copy: copy).render(locale: locale))
        }
        let short = try render("读到这里，我想到下一次见面。")
        let long = try render(String(repeating: "反复读过的地方，每次都会有新的理解。", count: 14))
        XCTAssertEqual(short.size.width, 396, accuracy: 1)
        XCTAssertGreaterThan(short.size.height, short.size.width)
        XCTAssertGreaterThan(long.size.height, short.size.height)
        XCTAssertTrue(try decodedLinks(in: short).isEmpty)
        let proof = XCTAttachment(image: short)
        proof.name = "Personal-back-cover"
        proof.lifetime = .keepAlways
        add(proof)
    }

    func testExcerptQRCodeIsOffUntilExplicitlySelected() throws {
        let content = NativeShareContent(title: "Synthetic book", author: "Synthetic author", text: "A small excerpt stays on the page.", attribution: "作者原文", location: "Chapter", url: URL(string: "https://leafhour.com/read?book=gutenberg-alice&passage=ch01-p002"))
        let page = try XCTUnwrap(NativeShareCardRenderer.pages(content, format: .portrait).first)
        XCTAssertNil(page.qrCodeBounds)
        XCTAssertTrue(try decodedLinks(in: page.image).isEmpty)
    }

    func testOnlyOriginalPassageLinksCanBeEnabledForExcerptQRCodes() throws {
        for raw in ["https://leafhour.com", "https://leafhour.com/read?book=alice", "https://leafhour.com/gift/" + String(repeating: "a", count: 43), "https://leafhour.com/auth/callback?code=synthetic-code"] {
            let content = NativeShareContent(title: "Synthetic", author: "", text: "Only these words.", attribution: "作者原文", location: "", url: URL(string: raw))
            let page = try XCTUnwrap(NativeShareCardRenderer.pages(content, format: .portrait, options: .init(includeQRCode: true)).first)
            XCTAssertNil(page.qrCodeBounds); XCTAssertTrue(try decodedLinks(in: page.image).isEmpty)
        }
        let gift = NativeShareContent(title: "An explicitly shared whole book", author: "", text: "", attribution: "书籍信息", location: "", url: URL(string: "https://leafhour.com/gift/" + String(repeating: "a", count: 43)))
        let page = try XCTUnwrap(NativeShareCardRenderer.pages(gift, format: .portrait, options: .init(includeQRCode: true)).first)
        XCTAssertEqual(try decodedLinks(in: page.image), [gift.url!.absoluteString])
    }

    func testContentAndCardKeepReadableSizeAndCompleteSelectionAcrossLanguages() throws {
        let samples = ["一句书页旁的合成摘录。", "One invented sentence. A second sentence stays beside it.", String(repeating: "一页合成文字，保留标点和换行。", count: 15), "朝の光がページに落ちる。これは合成の文章です。\n\n二つ目の段落も残ります。", "合成摘录与 a small orchard，保留 👩🏽‍💻、café 和 e\u{301}。"]
        for (index, sample) in samples.enumerated() {
            let content = NativeShareContent(title: String(repeating: "A long synthetic book title ", count: 3), author: "Synthetic author", text: sample, attribution: "作者原文", location: "A chapter", url: nil)
            let card = try XCTUnwrap(NativeShareCardRenderer.pages(content, format: .portrait, style: sample.count > 200 ? .paper : .ink).first)
            let clip = try XCTUnwrap(NativeShareCardRenderer.pages(content, format: .portrait, style: .paper, options: .init(mode: .content)).first)
            XCTAssertEqual(card.text, sample); XCTAssertEqual(clip.text, sample)
            XCTAssertEqual(card.quoteFontSize, clip.quoteFontSize)
            XCTAssertNil(card.brandBounds); XCTAssertNil(card.qrCodeBounds)
            XCTAssertLessThanOrEqual(clip.image.size.height, card.image.size.height)
            for (name, page) in [("card", card), ("content", clip)] {
                XCTAssertLessThan(page.bodyBounds.maxY, page.citationBounds.minY)
                let image = XCTAttachment(image: page.image); image.name = "GET435-\(index)-\(name)"; image.lifetime = .keepAlways; add(image)
            }
        }
    }

    func testTextScriptSelectsRealReadingGlyphsAndExplicitBrandIsOptional() throws {
        XCTAssertEqual(NativeShareTextScript.dominant(in: "中文合成文字。"), .chinese)
        XCTAssertEqual(NativeShareTextScript.dominant(in: "朝の光がページに落ちる。"), .japanese)
        XCTAssertEqual(NativeShareTextScript.dominant(in: "An English passage and 中文."), .latin)
        for (text, allowed) in [("中文合成文字。", ["NotoSerifSC"]), ("朝の光がページに落ちる。", ["HiraMin", "NotoSerifSC"]), ("An English passage.", ["Georgia"])] {
            let font = NativeShareTypography.font(text: text, size: 48, face: .reading)
            let source = NSAttributedString(string: text, attributes: [.font: font])
            let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(source)) as! [CTRun]
            let names = runs.map { CTFontCopyPostScriptName((CTRunGetAttributes($0) as NSDictionary)[kCTFontAttributeName] as! CTFont) as String }
            XCTAssertTrue(names.contains { name in allowed.contains { name.hasPrefix($0) } }, "Actual glyph faces: \(names)")
        }
        let content = NativeShareContent(title: "Synthetic", author: "", text: "A complete thought.", attribution: "作者原文", location: "", url: nil)
        let branded = try XCTUnwrap(NativeShareCardRenderer.pages(content, format: .portrait, options: .init(includeBrand: true)).first)
        XCTAssertNotNil(branded.brandBounds)
    }

    func testPrivateExcerptProjectionContainsOnlyExplicitSelectionAndOptInCitation() throws {
        let initial = NativeShareContent(title: "PRIVATE FILE", author: "PRIVATE AUTHOR", text: "selected words", attribution: "作者原文", location: "PRIVATE CHAPTER", url: URL(string: "https://leafhour.com/gift/secret"), contextBefore: "PRIVATE BEFORE", contextAfter: "PRIVATE AFTER")
        let selected = initial.selectedOnly(includeCitation: false, verifiedPublicURL: nil)
        XCTAssertEqual(selected.text, "selected words")
        XCTAssertFalse(selected.plainText.contains("PRIVATE")); XCTAssertNil(selected.url)
        let card = try XCTUnwrap(NativeShareCardRenderer.pages(selected, format: .portrait).first)
        XCTAssertNil(card.qrCodeBounds); XCTAssertEqual(try decodedLinks(in: card.image), [])
        let cited = initial.selectedOnly(includeCitation: true, verifiedPublicURL: nil)
        XCTAssertTrue(cited.plainText.contains("PRIVATE FILE")); XCTAssertFalse(cited.plainText.contains("PRIVATE BEFORE"))
    }

    func testEveryCardStylePreservesCompleteMultilingualTextAndReadableInk() throws {
        let text = String(repeating: "阅读的片段与原文都应完整保留。 A quiet page 👩🏽‍💻 café.\n", count: 28)
        let content = NativeShareContent(title: "A real title", author: "Author", text: text, attribution: "作者原文", location: "Chapter", url: nil)
        for style in NativeShareCardStyle.allCases {
            let pages = try NativeShareCardRenderer.pages(content, format: .portrait, style: style)
            XCTAssertEqual(pages.count, 1)
            XCTAssertEqual(pages.map(\.text).joined(), text)
            for page in pages {
                XCTAssertLessThan(page.bodyBounds.maxY, page.footerY)
                XCTAssertLessThanOrEqual(page.citationBounds.maxY, page.image.size.height - 30)
            }
            func luminance(_ color: UIColor) -> Double {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                color.getRed(&r, green: &g, blue: &b, alpha: &a)
                func linear(_ v: CGFloat) -> Double { v <= 0.04045 ? Double(v / 12.92) : pow(Double((v + 0.055) / 1.055), 2.4) }
                return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
            }
            for ink in [style.foreground, style.secondary, style.accent] {
                let a = luminance(style.background), b = luminance(ink)
                XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5, style.rawValue)
            }
        }
    }

    func testExplicitExcerptQRDecodesToTheExactPublicPassageInEveryFormat() throws {
        for url in [URL(string: "https://leafhour.com/read?book=gutenberg-alice&passage=ch01-p002&contentVersion=v1&layer=original")!, URL(string: "https://leafhour.com/read?book=gutenberg-alice&passage=ch01-p002")!] {
            for format in NativeShareCardFormat.allCases {
                let content = NativeShareContent(title: "A book whose full title stays in the citation", author: String(repeating: "Long Author Name ", count: 8), text: String(repeating: "每一段所选文字都保留。Read the actual words. ", count: 12), attribution: "作者原文", location: "Chapter 1", url: url)
                let pages = try NativeShareCardRenderer.pages(content, format: format, options: .init(includeQRCode: true))
                XCTAssertEqual(pages.map(\.text).joined(), content.text)
                for (index, page) in pages.enumerated() {
                    XCTAssertEqual(try decodedLinks(in: page.image), [url.absoluteString], format.rawValue)
                    if index == 0 {
                        let attachment = XCTAttachment(image: page.image)
                        attachment.name = "GET352-card-\(format.rawValue)-\(url.path.hasPrefix("/gift/") ? "gift" : "public")"
                        attachment.lifetime = .keepAlways; add(attachment)
                    }
                    let code = try XCTUnwrap(page.qrCodeBounds)
                    XCTAssertFalse(code.intersects(page.citationBounds))
                    XCTAssertGreaterThan(code.minY, page.bodyBounds.maxY)
                    XCTAssertLessThanOrEqual(code.maxY, page.image.size.height - 30)
                    XCTAssertEqual(code.origin.x.rounded(), code.origin.x)
                    XCTAssertEqual(code.width.rounded(), code.width)
                }
            }
        }
    }

    func testPrivateCardsKeepTheWholeQuoteAndHaveNoFabricatedQRCode() throws {
        let content = NativeShareContent(title: "A private book", author: "An author", text: "A private selection 👨‍👩‍👧‍👦", attribution: "作者原文", location: "Chapter 1", url: nil)
        for format in NativeShareCardFormat.allCases {
            let pages = try NativeShareCardRenderer.pages(content, format: format)
            XCTAssertEqual(pages.map(\.text).joined(), content.text)
            for page in pages { XCTAssertNil(page.qrCodeBounds); XCTAssertTrue(try decodedLinks(in: page.image).isEmpty) }
        }
    }

    func testAccountTokensAndAuthenticationRoutesCannotBecomeQRCodePayloads() throws {
        for raw in ["https://leafhour.com/read?book=alice&access_token=synthetic-token", "https://leafhour.com/auth/callback?code=synthetic-code"] {
            let content = NativeShareContent(title: "A book", author: "Author", text: "Keep the full text.", attribution: "作者原文", location: "", url: URL(string: raw))
            let page = try XCTUnwrap(NativeShareCardRenderer.pages(content, format: .portrait).first)
            XCTAssertNil(page.qrCodeBounds)
            XCTAssertTrue(try decodedLinks(in: page.image).isEmpty)
            XCTAssertEqual(page.text, content.text)
        }
    }

    func testLongCardPagesRetainEveryGraphemeAndUseReadableType() throws {
        let text = String(repeating: "读一段话。Read every word. 👨‍👩‍👧‍👦 e\u{301}\n", count: 90)
        let content = NativeShareContent(title: "A book", author: "An author", text: text, attribution: "作者原文", location: "Chapter 1", url: nil)
        let pages = try NativeShareCardRenderer.pages(content, format: .portrait)
        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages.map(\.text).joined(), text)
        for page in pages {
            XCTAssertEqual(page.image.size.width, 1080)
            XCTAssertGreaterThan(page.image.size.height, 1350)
            XCTAssertGreaterThanOrEqual(page.quoteFontSize, 40)
            XCTAssertLessThanOrEqual(page.bodyBounds.maxY, page.footerY)
            XCTAssertLessThanOrEqual(page.citationBounds.maxY, page.image.size.height - 30)
        }
    }

    func testLongAttributionAndActualShareURLHaveReservedSpaceBelowTheQuote() throws {
        let content = NativeShareContent(title: "A book whose subtitle belongs in the citation", author: String(repeating: "Long Author Name ", count: 10), text: String(repeating: "A complete thought. ", count: 45), attribution: "作者原文", location: "Chapter 1", url: URL(string: "https://leafhour.com/gift/" + String(repeating: "a", count: 43)))
        let pages = try NativeShareCardRenderer.pages(content, format: .portrait)
        XCTAssertEqual(pages.map(\.text).joined(), content.text)
        for page in pages {
            XCTAssertLessThan(page.bodyBounds.maxY, page.footerY)
            XCTAssertLessThanOrEqual(page.citationBounds.maxY, page.image.size.height - 30)
        }
    }

    func testShareTextContainsTheExactQuoteAndAttributionOnly() {
        let content = NativeShareContent(title: "A book", author: "An author", text: "Selected words 👩🏽‍💻", attribution: "直译 · 草稿", location: "Chapter 1", url: nil)
        XCTAssertTrue(content.plainText.contains("Selected words 👩🏽‍💻"))
        XCTAssertTrue(content.plainText.contains("直译 · 草稿"))
        XCTAssertFalse(content.plainText.contains("https://"))
        XCTAssertEqual(content.text, "Selected words 👩🏽‍💻")
    }

    func testContextIsExplicitAndLongImagePreservesSelectedText() throws {
        let content = NativeShareContent(title: "A quiet conversation", author: "", text: "The selected passage", attribution: "AI 回答", location: "", url: URL(string: "https://leafhour.com"), contextBefore: "An earlier question", contextAfter: "The next thought")
        let page = try XCTUnwrap(NativeShareCardRenderer.pages(content, format: .portrait).first)
        XCTAssertEqual(page.text, content.text)
        let previousLanguage = UserDefaults.standard.string(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { InterfaceLanguage.saveSelection(previousLanguage) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        for (language, before, after) in [
            (InterfaceLanguage.chinese, "前文", "后文"),
            (.english, "Before", "After"),
            (.japanese, "前の文脈", "後の文脈")
        ] {
            InterfaceLanguage.saveSelection(language.rawValue)
            XCTAssertTrue(content.plainText.contains(before + "\nAn earlier question"), language.rawValue)
            XCTAssertTrue(content.plainText.contains(after + "\nThe next thought"), language.rawValue)
            XCTAssertTrue(content.plainText.contains(content.text), language.rawValue)
        }
        XCTAssertFalse(content.plainText.contains("https://"))
        XCTAssertTrue(try decodedLinks(in: page.image).isEmpty)
        for style in NativeShareCardStyle.allCases {
            let image = try XCTUnwrap(NativeShareCardRenderer.pages(content, format: .portrait, style: style).first?.image)
            let attachment = XCTAttachment(image: image); attachment.name = "experience-share-" + style.rawValue; attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testOversizedImageFailsExplicitlyWithoutPartialPages() {
        let content = NativeShareContent(title: "A book", author: "", text: String(repeating: "每一段都不应被悄悄截断。", count: 2000), attribution: "原文", location: "", url: nil)
        XCTAssertThrowsError(try NativeShareCardRenderer.pages(content, format: .portrait))
    }

    func testIncomingIntentsAreQueuedWithoutImportingAndInvalidHostsCannotReplaceThem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(root: root, cloud: CloudLibraryClient(), monitorNetwork: false)
        let first = URL(string: "leafhour://gift/" + String(repeating: "a", count: 43))!
        let second = URL(string: "leafhour://gift/" + String(repeating: "b", count: 43))!
        model.busy = true
        model.receiveIncomingURL(first); model.receiveIncomingURL(first); model.receiveIncomingURL(second)
        let request = try XCTUnwrap(model.incomingBookRequest)
        XCTAssertEqual(request.link, .gift(String(repeating: "a", count: 43)))
        XCTAssertEqual(model.queuedBookRequests.count, 1)
        XCTAssertTrue(model.books.isEmpty)
        model.receiveIncomingURL(URL(string: "https://evil.invalid/gift/" + String(repeating: "c", count: 43))!)
        XCTAssertEqual(model.incomingBookRequest?.id, request.id)
        XCTAssertEqual(model.queuedBookRequests.count, 1)
        model.dismissIncomingBookPresentation(presentationAvailable: false)
        XCTAssertEqual(model.incomingBookRequest?.id, request.id, "Another sheet or reader presentation must not consume the pending import")
        model.finishIncomingBook(request); model.nextIncomingBook()
        XCTAssertEqual(model.incomingBookRequest?.link, .gift(String(repeating: "b", count: 43)))
    }

    func testASelectedDraftCannotInheritTheReviewStatusOfANewerTranslation() {
        let quote = SelectedQuote(anchor: ReadingAnchor(chapterID: "chapter", passageID: "passage"), text: "旧稿 👨‍👩‍👧‍👦", sourceText: "Source paragraph", origin: "translation", variant: "literal", translationOffset: 2)
        let draft = ReadingTranslation(original: "Source paragraph", literal: "前文旧稿 👨‍👩‍👧‍👦后文", literalStatus: "draft")
        let newer = ReadingTranslation(original: "Source paragraph", literal: "前文新修订文字后文", literalStatus: "reviewed")
        let reviewed = ReadingTranslation(original: "Source paragraph", literal: "前文旧稿 👨‍👩‍👧‍👦后文", literalStatus: "reviewed")
        let changedSource = ReadingTranslation(original: "A different source", literal: "前文旧稿 👨‍👩‍👧‍👦后文", literalStatus: "reviewed")
        let previousLanguage = UserDefaults.standard.string(forKey: InterfaceLanguage.preferenceKey)
        defer {
            if let previousLanguage { InterfaceLanguage.saveSelection(previousLanguage) }
            else { UserDefaults.standard.removeObject(forKey: InterfaceLanguage.preferenceKey) }
        }
        for (language, literal, draftSuffix, unverifiedSuffix) in [
            (InterfaceLanguage.chinese, "直译", " · 草稿", " · 未核对"),
            (.english, "Literal", " · draft", " · unverified"),
            (.japanese, "直訳", "・下書き", "・未確認")
        ] {
            InterfaceLanguage.saveSelection(language.rawValue)
            XCTAssertEqual(NativeShareContent.attribution(quote: quote, cached: draft), literal + draftSuffix, language.rawValue)
            XCTAssertEqual(NativeShareContent.attribution(quote: quote, cached: newer), literal + unverifiedSuffix, language.rawValue)
            XCTAssertEqual(NativeShareContent.attribution(quote: quote, cached: reviewed), literal, language.rawValue)
            XCTAssertEqual(NativeShareContent.attribution(quote: quote, cached: changedSource), literal + unverifiedSuffix, language.rawValue)
        }
    }

    func testAFilePreparationFailureCanRetryWithoutExportingReadyPayloadsAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let preparation = ShelfShareFilePreparation(), scope = UUID()
        var failSecond = true, exports: [String] = []
        func export(_ id: String, _ index: Int) async throws -> URL {
            exports.append(id)
            if id == "second", failSecond { throw LibraryError.invalid("The second file is not ready") }
            let file = root.appendingPathComponent(id + ".txt")
            try Data((id + ":" + UUID().uuidString).utf8).write(to: file)
            return file
        }
        await preparation.prepare(ids: ["first", "second"], scope: scope, currentScope: { scope }, export: export)
        XCTAssertFalse(preparation.preparing)
        XCTAssertNotNil(preparation.error)
        XCTAssertEqual(preparation.preparedCount, 1)
        XCTAssertTrue(preparation.files.isEmpty, "A partial batch cannot pretend all selected files are ready")
        let first = try Data(contentsOf: root.appendingPathComponent("first.txt"))
        failSecond = false
        await preparation.prepare(ids: ["first", "second"], scope: scope, currentScope: { scope }, export: export)
        XCTAssertNil(preparation.error)
        XCTAssertEqual(preparation.files.count, 2)
        XCTAssertEqual(exports, ["first", "second", "second"])
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("first.txt")), first)
    }

    func testAFilePreparedAfterAnAccountChangeCannotBecomeASharePayload() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("Source file".utf8).write(to: file)
        let preparation = ShelfShareFilePreparation(), original = UUID()
        var current = original
        await preparation.prepare(ids: ["book"], scope: original, currentScope: { current }) { _, _ in
            current = UUID()
            return file
        }
        XCTAssertTrue(preparation.files.isEmpty)
        XCTAssertEqual(preparation.preparedCount, 0)
        XCTAssertNotNil(preparation.error)
    }
}
