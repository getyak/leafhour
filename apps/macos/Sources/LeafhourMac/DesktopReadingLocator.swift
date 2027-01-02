import Foundation
import LeafhourCore

/// Shared Mac locator helpers for translation text layers. Source offsets stay
/// on the original paragraph; translation offsets always use the verified
/// UTF-16 offset in the exact translation layer text.
enum DesktopReadingLocator {
    @MainActor
    static func anchor(passage: Passage, session: ReaderSession, layer: String,
                       targetLanguage: ReadingLanguage?, utf16Offset: Int) -> ReadingAnchor? {
        let translation = session.translations[passage.id]
        let target = layer == "original" ? nil : (targetLanguage ?? session.translationSettings.targetLanguage)
        guard let text = ReadingLocator.layerText(for: passage, layer: layer, targetLanguage: target?.rawValue,
                                                  translation: translation,
                                                  currentTargetLanguage: layer == "original" ? nil : target?.rawValue) else { return nil }
        return ReadingLocator.locatorAnchor(anchor: ReadingAnchor(chapterID: session.chapter.id, passageID: passage.id),
                                            layer: layer, targetLanguage: target?.rawValue, text: text, utf16Offset: utf16Offset)
    }

    static func resolvedTranslationOffset(anchor: ReadingAnchor, passage: Passage, translation: ReadingTranslation?,
                                          variant: ReaderTranslationVariant, targetLanguage: ReadingLanguage,
                                          onIssue: (String) -> Void = { _ in }) -> Int? {
        let result = ReadingLocator.resolveTranslationOffset(anchor: anchor, passage: passage, translation: translation,
            currentVariant: variant, currentTargetLanguage: targetLanguage.rawValue)
        if let message = result.message { onIssue(message) }
        return result.offset
    }
}
