import CryptoKit
import Foundation
import LeafhourCore

/// Packaged references to public catalogue paragraphs. The local book keeps
/// its own identity and offsets, including when the speaker uses the catalogue.
struct DesktopClassicAudio: Decodable {
    struct Chapter: Decodable {
        struct Row: Decodable {
            let id: String
            let digest: String
        }

        let id: String
        let title: String
        let passages: [Row]
    }

    struct Match {
        let chapterID: String
        let passageID: String
        let text: String
    }

    let localSourceVersion: String
    let bookID: String
    let contentVersion: String
    let sourceFormat: String
    let chapters: [Chapter]

    static func bundled(for book: LocalBook, in bundle: Bundle) -> Self? {
        guard book.cloud == nil, book.kind == .markdown else { return nil }
        for classic in DesktopClassic.allCases {
            guard let url = bundle.url(forResource: classic.resourceName + ".audio", withExtension: "json"),
                  let data = try? Data(contentsOf: url), let index = try? JSONDecoder().decode(Self.self, from: data),
                  index.localSourceVersion == book.sourceVersion else { continue }
            return index
        }
        return nil
    }

    func identity(ownerID: String) -> CloudBookIdentity {
        CloudBookIdentity(ownerID: ownerID, bookID: bookID, contentVersion: contentVersion, sourceFormat: sourceFormat)
    }

    func match(_ passage: Passage, in chapter: BookChapter) -> Match? {
        let text = passage.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Import adds block separators. Only a trailing separator can be
        // removed without moving the source's UTF-16 anchors.
        guard !text.isEmpty, passage.text.utf8.starts(with: text.utf8) else { return nil }
        let digest = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        let candidates = chapters.filter { $0.title == chapter.title }
        guard candidates.count == 1, let catalogChapter = candidates.first else { return nil }
        let rows = catalogChapter.passages.filter { $0.digest == digest }
        if rows.count == 1, let row = rows.first {
            return Match(chapterID: catalogChapter.id, passageID: row.id, text: text)
        }
        let occurrences = chapter.passages.filter {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines).utf8.elementsEqual(text.utf8)
        }
        guard occurrences.count == rows.count,
              let position = occurrences.firstIndex(where: { $0.id == passage.id }) else { return nil }
        return Match(chapterID: catalogChapter.id, passageID: rows[position].id, text: text)
    }
}
