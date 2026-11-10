import XCTest
#if canImport(LeafhourCore)
@testable import LeafhourCore
#endif

final class PublicBookPresentationTests: XCTestCase {
    private func alice(_ language: InterfaceLanguage, title: String = "爱丽丝梦游仙境", author: String = "Lewis Carroll", visibility: String? = "public") -> PublicBookPresentation.Value {
        PublicBookPresentation.project(bookID: "gutenberg-alice", visibility: visibility, title: title, author: author,
                                       description: "跟着白兔进入一个熟悉的陌生世界。", scopeNote: "本版保留英文文字及目录；插图请查看原文出处。", language: language)
    }

    func testKnownPublicEditionUsesEnglishAndJapaneseLabels() {
        let english = alice(.english), japanese = alice(.japanese)
        XCTAssertEqual(english.title, "Alice’s Adventures in Wonderland")
        XCTAssertEqual(english.author, "Lewis Carroll")
        XCTAssertEqual(english.description, "Follow the White Rabbit into a world both familiar and strange.")
        XCTAssertEqual(english.originalTitle, "")
        XCTAssertEqual(japanese.title, "不思議の国のアリス")
        XCTAssertEqual(japanese.author, "ルイス・キャロル")
        XCTAssertEqual(japanese.scopeNote, "英語本文と目次を収録しています。挿絵は出典をご覧ください。")
        XCTAssertEqual(japanese.originalTitle, "Alice’s Adventures in Wonderland")
    }

    func testPrivateAndUnprovenCatalogNamesRemainExact() {
        for visibility in [nil, "private", "PUBLIC"] as [String?] {
            let value = alice(.english, visibility: visibility)
            XCTAssertEqual(value.title, "爱丽丝梦游仙境")
            XCTAssertEqual(value.author, "Lewis Carroll")
            XCTAssertEqual(value.description, "跟着白兔进入一个熟悉的陌生世界。")
            XCTAssertEqual(value.originalTitle, "")
        }
        let unknown = PublicBookPresentation.project(bookID: "my-alice", visibility: "public", title: "爱丽丝梦游仙境", author: "Lewis Carroll", language: .japanese)
        XCTAssertEqual(unknown.title, "爱丽丝梦游仙境")
        XCTAssertEqual(unknown.author, "Lewis Carroll")
    }

    func testCustomFieldsAndAIWritingAreNeverReplaced() {
        let title = "我的 Alice {1}", author = "My author override"
        let custom = alice(.japanese, title: title, author: author)
        XCTAssertEqual(custom.title, title)
        XCTAssertEqual(custom.author, author)
        XCTAssertEqual(custom.originalTitle, "")
        let writing = PublicBookPresentation.project(bookID: "gutenberg-alice", visibility: "public", title: "爱丽丝梦游仙境", author: "Lewis Carroll", description: "Saved AI draft 保留原样", scopeNote: "我保存的版本说明", language: .english)
        XCTAssertEqual(writing.description, "Saved AI draft 保留原样")
        XCTAssertEqual(writing.scopeNote, "我保存的版本说明")
        XCTAssertEqual(alice(.english, title: "爱丽丝梦游仙境 ").title, "爱丽丝梦游仙境 ")
    }

    func testKnownEditorialChapterRequiresOriginalTitleAndStructure() {
        for language in [InterfaceLanguage.english, .japanese] {
            XCTAssertEqual(chapter("掉进兔子洞", language: language), "Down the Rabbit-Hole")
        }
        XCTAssertEqual(chapter("掉进兔子洞", language: .chinese), "掉进兔子洞")
        XCTAssertEqual(chapter("自己的章节标题"), "自己的章节标题")
        XCTAssertEqual(chapter("掉进兔子洞", structure: nil), "掉进兔子洞")
        XCTAssertEqual(chapter("掉进兔子洞", structure: "automatic_groups"), "掉进兔子洞")
        XCTAssertEqual(chapter("掉进兔子洞", visibility: "private"), "掉进兔子洞")
    }

    func testDuplicateIDsDoNotAuthorizeWrongChapterLabels() {
        // ch01 is shared by many editions. Neither a familiar ID nor a familiar
        // title from another edition is a reason to rewrite source content.
        XCTAssertEqual(chapter("第 1 卷"), "第 1 卷")
        XCTAssertEqual(PublicBookPresentation.chapterTitle(bookID: "gutenberg-meditations", visibility: "public", chapterID: "ch01", originalTitle: "掉进兔子洞", structure: "source_chapters", language: .english), "掉进兔子洞")
        XCTAssertEqual(PublicBookPresentation.chapterTitle(bookID: "gutenberg-alice", visibility: "public", chapterID: "ch01", originalTitle: "掉进兔子洞", structure: "source_chapters", chapterIDs: ["ch01", "ch01"], language: .english), "掉进兔子洞")
    }

    func testAuthoredChineseHeadingsStaySourceText() {
        let sourceTitle = "第一回 甄士隱夢幻識通靈 賈雨村風塵怀閨秀"
        XCTAssertEqual(PublicBookPresentation.chapterTitle(bookID: "gutenberg-dream-red-chamber-1", visibility: "public", chapterID: "ch01", originalTitle: sourceTitle, structure: "source_chapters", language: .english), sourceTitle)
    }

    func testProjectionDoesNotMutateSourceOrAccumulateAcrossLanguageChanges() {
        let title = "爱丽丝梦游仙境", author = "Lewis Carroll", source = ["ch01", "掉进兔子洞", "Original passage", "Personal note", "source-version"]
        let snapshot = source
        _ = alice(.japanese, title: title, author: author)
        _ = chapter(source[1])
        XCTAssertEqual(source, snapshot)
        XCTAssertEqual(title, "爱丽丝梦游仙境")
        XCTAssertEqual(author, "Lewis Carroll")
        XCTAssertEqual(alice(.chinese).title, title)
        XCTAssertEqual(alice(.english).title, "Alice’s Adventures in Wonderland")
    }

    func testSavedResumeLabelsRequireExactEditorialBaseline() {
        func label(_ source: String, visibility: String = "public", structure: String? = "source_chapters") -> String {
            PublicBookPresentation.resumeLabel(bookID: "gutenberg-alice", visibility: visibility, label: source,
                chapterID: "ch01", structure: structure, language: .english)
        }
        XCTAssertEqual(label("第 1 章 · 掉进兔子洞"), "Chapter 1 · Down the Rabbit-Hole")
        XCTAssertEqual(label("掉进兔子洞"), "Chapter 1 · Down the Rabbit-Hole")
        XCTAssertEqual(label("第 99 章 · 掉进兔子洞"), "第 99 章 · 掉进兔子洞")
        XCTAssertEqual(label("我的掉进兔子洞"), "我的掉进兔子洞")
        XCTAssertEqual(label("掉进兔子洞", visibility: "private"), "掉进兔子洞")
        XCTAssertEqual(label("掉进兔子洞", structure: nil), "掉进兔子洞")
    }

    private func chapter(_ title: String, visibility: String? = "public", structure: String? = "source_chapters", language: InterfaceLanguage = .english) -> String {
        PublicBookPresentation.chapterTitle(bookID: "gutenberg-alice", visibility: visibility, chapterID: "ch01", originalTitle: title, structure: structure, chapterIDs: ["frontmatter", "ch01", "ch02"], language: language)
    }
}
