import SwiftUI
import UIKit
import ImageIO
import LeafhourCore

private struct ReaderPagePreviewStore: ReaderStateStore {
    func saveState(_ state: ReaderState, bookID: String) async throws { throw CocoaError(.fileWriteNoPermission) }
}

/// UIKit owns selection/copy and accessibility. Source XHTML never executes or loads remote resources.
struct TextReadingView: UIViewRepresentable {
    let session: ReaderSession
    var pageInsets = UIEdgeInsets(top: 64, left: 24, bottom: 24, right: 24)
    var selectionDismissalID = UUID()
    let onNote: (SelectedQuote) -> Void
    let onSource: (SelectedQuote) -> Void
    var onExplain: ((SelectedQuote) -> Void)? = nil
    let onWake: (ReaderChrome) -> Void
    let onReadingScroll: () -> Void
    var onTranslate: ((SelectedQuote) -> Void)? = nil
    var onDiscuss: ((SelectedQuote) -> Void)? = nil
    var onShare: ((SelectedQuote) -> Void)? = nil
    var onSelectionChange: ((SelectedQuote?, Bool) -> Void)? = nil
    var onParagraphCandidate: ((SelectedQuote?) -> Void)? = nil
    var paragraphBatch: ReaderParagraphBatch? = nil
    var onToggleParagraph: ((SelectedQuote, SelectedQuote?) -> Void)? = nil
    var onPageChange: ((ReaderPagePosition) -> Void)? = nil
    var onVisiblePage: ((ReaderVisiblePage?) -> Void)? = nil
    var preparesFollowingTranslations = false
    var translatingPassageIDs: Set<String> = []
    var revealedTranslationIDs: Set<String> = []
    var speechHighlight: ReaderSpeechHighlight? = nil
    var followsSpeech = false
    var onReadingPosition: ((ReaderSpeechLocation) -> Void)? = nil
    var onTouchActivity: ((Bool) -> Void)? = nil
    var isReadingSurfaceActive = true
    var isSurfaceVisible = true
    var translatedPassageIDs: Set<String> = []
    var originalRevealNavigationID: UUID? = nil
    var feedEmphasis: ReadingAnchor? = nil
    var pageRequest: ReaderPageRequest? = nil
    var onPageRequestResult: ((UUID, ReaderPageRequestOutcome) -> Void)? = nil
    var onBookmark: ((ReadingAnchor) -> Void)? = nil
    var onBookmarkPull: ((ReaderBookmarkPullVisual) -> Void)? = nil
    var onBookmarkViewport: (([ReaderBookmarkVisibleRange]) -> Void)? = nil
    var onBookmarkCapture: ((ReaderBookmarkCapture) -> Void)? = nil
    var onAIPullBegin: (() -> Bool)? = nil
    var onAIPull: ((ReaderAIPullVisual) -> Void)? = nil
    var onAIPullCommit: (() -> Void)? = nil
    var onAIPullCancel: (() -> Void)? = nil
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> UITextView {
        let view = ReflowTextView()
        view.isEditable = false; view.isSelectable = true; view.backgroundColor = .clear
        // Entry tools overlay the page. A stable first-page margin keeps the title
        // below navigation without reflowing the text when those tools go to sleep.
        view.textContainerInset = pageInsets
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true; view.alwaysBounceVertical = true
        view.delegate = context.coordinator; view.accessibilityIdentifier = "leafhour-epub-reader"
        context.coordinator.view = view
        view.onSizeChange = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }; coordinator.aiPullGesture?.cancel(); coordinator.updateContent(view)
        }
        context.coordinator.edgeTap = ReaderEdgeTapHandler(view: view, blocked: { [weak coordinator = context.coordinator] in
            coordinator?.blocksEdgeTaps != false
        }, onWake: { [weak coordinator = context.coordinator] edge in coordinator?.wake(edge) },
        isPaged: { [weak coordinator = context.coordinator] in coordinator?.parent.session.state.preferences.navigationMode == .paged },
        isScrolling: { [weak coordinator = context.coordinator] in coordinator?.parent.session.state.preferences.navigationMode == .scroll },
        hasSelection: { [weak view] in (view?.selectedRange.length ?? 0) > 0 },
        onDismissSelection: { [weak coordinator = context.coordinator] in coordinator?.clearSelection() },
        onTextContact: { [weak coordinator = context.coordinator] in coordinator?.toggleParagraph(at: $0) ?? false },
        onTurn: { [weak coordinator = context.coordinator] direction in _ = coordinator?.turnPage(direction) },
        delay: { 0 },
        context: { [weak coordinator = context.coordinator] in
            guard let session = coordinator?.parent.session else { return nil }
            return ReaderTapContext(owner: ObjectIdentifier(session), navigation: session.navigationID, preferences: session.state.preferences, size: coordinator?.view?.bounds.size ?? .zero)
        })
        context.coordinator.configurePageGesture(view)
        view.readerEdgeTapHandler = context.coordinator.edgeTap
        view.readerTapRecognizer = context.coordinator.edgeTap?.recognizer
        view.readerPageRecognizer = context.coordinator.pageTurn?.recognizer
        context.coordinator.configureNavigation(view)
        let coordinator = context.coordinator
        let observer = ReaderParagraphSelectionObserver(view: view, eligible: { [weak view, weak coordinator] point in
            guard let view, let coordinator, coordinator.parent.isReadingSurfaceActive,
                  !coordinator.restoring, !view.isReaderSelectionHandle(at: point),
                  let character = coordinator.paragraphCharacter(at: point),
                  !ReaderEdgeTapHandler.isLink(at: point, in: view) else { return false }
            return view.selectedRange.length == 0 || coordinator.canAppendParagraph(at: character)
        }, context: { [weak coordinator, weak view] in
            guard let coordinator, let view, !coordinator.restoring else { return nil }
            return coordinator.parent.session.navigationID.uuidString + coordinator.signature + String(describing: view.bounds.width)
        }, selectionActive: { [weak view] in (view?.selectedRange.length ?? 0) > 0 }, expand: { [weak view, weak coordinator] in
            guard let view, let coordinator else { return false }
            return coordinator.selectParagraph(containing: view.selectedRange)
        }, activity: { [weak coordinator] in coordinator?.touchActivity($0) }, finalized: { [weak coordinator] in coordinator?.presentParagraphMenu() }, initialSelection: { [weak coordinator] point in
            guard let coordinator, let character = coordinator.paragraphCharacter(at: point) else { return false }
            if coordinator.toggleParagraph(at: point) { return false }
            return coordinator.selectParagraph(containing: NSRange(location: character, length: 1))
        })
        coordinator.paragraphSelection = observer; view.paragraphSelection = observer; observer.install()
        coordinator.configureBookmarkGesture(view)
        coordinator.configureAIPullGesture(view)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        guard !coordinator.isInvalidated else { return }
        coordinator.parent = self
        coordinator.configureBookmarkGesture(view)
        coordinator.configureAIPullGesture(view)
        if !isReadingSurfaceActive { coordinator.edgeTap?.cancelPending(); coordinator.cancelQueuedUserTurns(); coordinator.cancelHeldPageDrag() }
        coordinator.updatePresentation(in: view)
        coordinator.updateContent(view)
        coordinator.dismissSelection(in: view, id: selectionDismissalID)
        coordinator.updateSpeech(view)
        coordinator.consumePageRequest()
        coordinator.updateTranslationMarkers()
        coordinator.updateTranslationFeedback()
        coordinator.updateParagraphHighlights(in: view)
    }
    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        (view as? ReflowTextView)?.onSizeChange = nil
        coordinator.invalidate(); view.delegate = nil
    }
    struct Span { var passage: Passage; var range: NSRange; var sourceOffsets: SourceTextOffsets; var sourceRange: NSRange? = nil; var isTranslation = false; var sourceUTF16Start = 0; var sourceUTF16End: Int? = nil; var bookmarkPresentation: ReaderBookmarkPresentation? = nil; var presentationTextLength: Int? = nil }
    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        private func layout(for view: UITextView) -> (contentWidth: CGFloat, insets: UIEdgeInsets) {
            let viewport = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
            var insets = parent.pageInsets
            let available = max(1, viewport - insets.left - insets.right)
            let width = min(680, available)
            let extraMargin = max(0, (available - width) / 2)
            insets.left += extraMargin; insets.right += extraMargin
            return (width, insets)
        }
        private(set) var textWindow: ReadingTextWindow?
        private var nextWindowEndsAtAnchor = false
        private var revealedSources = Set<String>()
        private var viewedTranslations = Set<String>()
        private var translationMarkers: [String: UIButton] = [:]
        private var translationRails: [String: UIView] = [:]
        private var animatedTranslations = Set<String>()
        private var displayOwner: ObjectIdentifier?
        private var displayLanguage: ReadingLanguage?
        func updateContent(_ view: UITextView) {
            guard !isInvalidated else { return }
            configureAIPullGesture(view)
            let coordinator = self, session = parent.session
            if displayOwner != ObjectIdentifier(session) || displayLanguage != session.translationSettings.targetLanguage {
                revealedSources = []; viewedTranslations = []
                translationMarkers.values.forEach { $0.removeFromSuperview() }; translationMarkers = [:]
                translationRails.values.forEach { $0.removeFromSuperview() }; translationRails = [:]
                animatedTranslations = parent.revealedTranslationIDs
                displayOwner = ObjectIdentifier(session); displayLanguage = session.translationSettings.targetLanguage
            }
            viewedTranslations.formUnion(parent.translatedPassageIDs)
            if renderedChapterID == nil { view.alpha = 0 }
            let column = layout(for: view)
            let layoutChanged = coordinator.renderedSize != view.bounds.size || coordinator.renderedInsets != column.insets
            var anchor = session.currentAnchor
            // UIKit can clamp the scroll offset while changing its container or
            // viewport. Keep those intermediate callbacks out of reading progress.
            if layoutChanged { coordinator.invalidateVisiblePage(); coordinator.restoring = true; coordinator.cancelPendingCapture() }
            if view.textContainerInset != column.insets {
                view.textContainerInset = column.insets
            }
            coordinator.renderedSize = view.bounds.size; coordinator.renderedInsets = column.insets
            let preferences = session.state.preferences
            if coordinator.navigationID != session.navigationID, parent.originalRevealNavigationID == session.navigationID,
               preferences.viewMode == .translation, let anchor, anchor.chapterID == session.chapter.id {
                revealedSources.insert(anchor.passageID)
            }
            let width = column.contentWidth
            var followingNewWindow = false
            if parent.followsSpeech, view.selectedRange.length == 0, let highlight = parent.speechHighlight,
               highlight.location.chapterID == session.chapter.id {
                let offsets = textWindow?.slices.first(where: { $0.original.id == highlight.location.passageID })?.offsets ?? SourceTextOffsets(highlight.location.snapshot)
                let scalar = highlight.location.layer == "original" ? offsets.scalarOffset(forUTF16Offset: highlight.wordRange.location) : 0
                let spoken = ReadingAnchor(chapterID: session.chapter.id, passageID: highlight.location.passageID, characterOffset: scalar)
                if textWindow?.contains(spoken) != true,
                   let passage = session.chapter.passages.first(where: { $0.id == spoken.passageID }),
                   (highlight.location.layer != "original" || passage.text == highlight.location.snapshot) {
                    anchor = spoken; followingNewWindow = true
                }
            }
            let windowSourceChanged = coordinator.indexedSessionID != ObjectIdentifier(session) || coordinator.indexedChapterIndex != session.chapterIndex
            if windowSourceChanged || textWindow == nil || followingNewWindow || (coordinator.navigationID != session.navigationID && anchor.map { textWindow?.contains($0) != true } == true) {
                let prepared = session.preparedTextWindow
                if textWindow == nil, !nextWindowEndsAtAnchor, let prepared,
                   prepared.chapterID == session.chapter.id,
                   anchor.map({ prepared.contains($0) }) ?? (prepared.previousAnchor == nil) {
                    textWindow = prepared
                } else {
                    textWindow = ReadingTextWindow(chapter: session.chapter, anchor: anchor, endingAtAnchor: nextWindowEndsAtAnchor,
                                                   reusing: coordinator.indexedSessionID == ObjectIdentifier(session) ? textWindow : prepared)
                }
                nextWindowEndsAtAnchor = false
            }
            guard let window = textWindow else { return }
            let displayedChapter = window.chapter(from: session.chapter)
            let signature = contentSignature(in: view, width: Int(width))
            let navigationModeChanged = renderedNavigationMode != preferences.navigationMode
            let navigating = coordinator.navigationID != session.navigationID
            // A session owns an immutable book/source version. Never carry indices into another source.
            let sameSource = coordinator.indexedSessionID == ObjectIdentifier(session) && coordinator.indexedChapterIndex == session.chapterIndex
            if sameSource, !navigating, !layoutChanged, !navigationModeChanged, coordinator.pageCurl.isActive,
               coordinator.sameTypography(coordinator.renderedPreferences, preferences), coordinator.signature != signature {
                coordinator.deferredContentUpdate = true
                return
            }
            if coordinator.pendingPageTransition != nil, !coordinator.pendingTransitionIsCurrent {
                coordinator.cancelPageTransition(.notReady)
            }
            if layoutChanged || navigating || navigationModeChanged || !sameSource || coordinator.signature != signature {
                coordinator.invalidateVisiblePage()
                if coordinator.pendingPageTransition == nil { coordinator.pageCurl.cancel(); coordinator.cancelQueuedUserTurns() }
                if coordinator.pendingPageTransition == nil { coordinator.finishPageRequest(.notReady) }
            }
            // A background result must not rebuild UIKit's selected text or its
            // native edit menu. The selection-ending callback requests a fresh render.
            if sameSource, !navigating, !layoutChanged, view.selectedRange.length > 0,
               coordinator.sameTypography(coordinator.renderedPreferences, preferences), coordinator.signature != signature { return }
            let bookmarkViewport = coordinator.requestedBookmarkViewport()
            let translatedViewport = bookmarkViewport ?? (sameSource && !navigating
                && coordinator.renderedPreferences?.viewMode == preferences.viewMode
                && coordinator.renderedPreferences?.translationVariant == preferences.translationVariant
                ? (coordinator.pendingTranslatedViewport ?? coordinator.translatedViewport()) : nil)
            if !sameSource || coordinator.signature != signature {
                deferredContentUpdate = false
                contentBuildCount += 1
                coordinator.protectRestoration(in: view)
                func sourceOffsets(for passage: Passage, at index: Int) -> SourceTextOffsets {
                    window.slices.indices.contains(index) ? window.slices[index].offsets : SourceTextOffsets(passage.text)
                }
                let selection = !navigating && sameSource ? coordinator.selectedText() : nil
                // Real scrolling and committed page turns already checkpoint
                // immediately. Re-sampling a restored line for a preference
                // change would replace its canonical scalar with a new line start.
                coordinator.signature = signature; coordinator.restoring = true
                coordinator.renderedPreferences = preferences; coordinator.pendingTranslatedViewport = translatedViewport
                coordinator.cancelPendingCapture()
                coordinator.renderedChapterID = session.chapter.id; coordinator.renderedWidth = Int(width)
                coordinator.indexedSessionID = ObjectIdentifier(session); coordinator.indexedChapterIndex = session.chapterIndex
                let result = NSMutableAttributedString(string: "")
                coordinator.spans = []; coordinator.markdownDisplayPrefix = 0
                let font = ReaderTypography.font(style: preferences.fontStyle, size: preferences.fontSize, traits: view.traitCollection, latin: preferences.latinFont)
                if session.book.rendersMarkdown && window.isComplete && window.slices.allSatisfy({ $0.sourceRange.length == $0.offsets.utf16Count }) && preferences.viewMode == .source {
                    if !sameSource || coordinator.markdownChapterID != session.chapter.id + window.signature {
                        coordinator.markdown = MarkdownChapterLayout(book: session.book, chapter: displayedChapter, original: session.original, useRetainedSource: window.isComplete)
                        coordinator.markdownChapterID = session.chapter.id + window.signature
                    }
                    if let layout = coordinator.markdown {
                        let sourceScale = preferences.viewMode == .parallel ? preferences.parallelSourceScale : 1
                        result.append(layout.attributed(font: font, size: preferences.fontSize,
                            lineSpacing: preferences.lineSpacing, contentWidth: width,
                            sourceOpacity: preferences.viewMode == .parallel ? preferences.parallelSourceOpacity : 1, sourceScale: sourceScale,
                            paragraphSpacing: preferences.viewMode == .parallel ? preferences.parallelSpacing : nil))
                        coordinator.spans = zip(displayedChapter.passages, layout.sourceRanges).enumerated().map { index, pair in
                            let (passage, source) = pair
                            let start = coordinator.markdownDisplayPrefix + layout.document.displayedUTF16Offset(forSourceUTF16Offset: source.location)
                            let end = coordinator.markdownDisplayPrefix + layout.document.displayedUTF16Offset(forSourceUTF16Offset: NSMaxRange(source))
                            return Span(passage: passage, range: NSRange(location: start, length: max(0, end - start)), sourceOffsets: sourceOffsets(for: passage, at: index), sourceRange: source)
                        }
                    }
                } else {
                coordinator.markdown = nil; coordinator.markdownChapterID = nil
                for (passageIndex, passage) in displayedChapter.passages.enumerated() {
                    let slice = window.slices[passageIndex]
                    let start = result.length
                    let style = NSMutableParagraphStyle(); style.lineSpacing = preferences.lineSpacing; style.paragraphSpacing = preferences.viewMode == .parallel ? preferences.parallelSpacing : 20; style.baseWritingDirection = .natural
                    if let resource = passage.resourcePath {
                        let source = session.directory.appendingPathComponent("assets").appendingPathComponent(resource)
                        if session.canReadResource(resource), let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil), let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary) {
                            let image = UIImage(cgImage: cgImage), attachment = NSTextAttachment()
                            attachment.image = image
                            attachment.bounds = CGRect(x: 0, y: 0, width: width, height: width * image.size.height / max(1, image.size.width))
                            result.append(NSAttributedString(attachment: attachment))
                            let alternative = passage.alternative?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            let next = displayedChapter.passages.indices.contains(passageIndex + 1) ? displayedChapter.passages[passageIndex + 1].text.trimmingCharacters(in: .whitespacesAndNewlines) : nil
                            if !alternative.isEmpty && alternative != next {
                                // Keep source image metadata reachable to system reading and
                                // selection, without inventing prose or an author-text anchor.
                                let captionFont = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: max(14, preferences.fontSize * 0.72)), compatibleWith: view.traitCollection)
                                result.append(NSAttributedString(string: L("\n插图说明 · ") + alternative + "\n\n", attributes: [.font: captionFont, .foregroundColor: UIColor.secondaryLabel, .paragraphStyle: style]))
                            } else { result.append(NSAttributedString(string: "\n\n")) }
                        } else {
                            result.append(NSAttributedString(string: L("[插图：\(passage.alternative ?? L("此设备暂不支持显示，原件仍保留"))]\n\n"), attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel, .paragraphStyle: style]))
                        }
                    } else {
                        let actualFont = passage.heading ? UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: preferences.fontSize + 5, weight: .semibold), compatibleWith: view.traitCollection) : font
                        // A source window can split a long paragraph. Its real cached translation
                        // still belongs to the complete immutable source, never to a made-up slice.
                        let saved = session.translations[passage.id].flatMap { $0.original == slice.original.text ? $0 : nil }
                        let wholeLayer = preferences.viewMode != .source && saved?.text(preferences.translationVariant) != nil
                        let layerPassage = wholeLayer ? slice.original : passage
                        let sourceStart = wholeLayer ? 0 : slice.sourceRange.location
                        let sourceEnd = wholeLayer ? slice.offsets.utf16Count : NSMaxRange(slice.sourceRange)
                        let layers = ReadingLayers.segments(passage: layerPassage, preferences: preferences, translation: saved, showingSource: revealedSources.contains(passage.id))
                        for (layerIndex, layer) in layers.enumerated() {
                            let revealedSource = preferences.viewMode == .translation && !layer.isTranslation && !layer.translationMissing && !passage.heading && revealedSources.contains(passage.id)
                            if revealedSource {
                                let caption = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12), compatibleWith: view.traitCollection)
                                let heading = NSMutableAttributedString(string: L("收起原文"), attributes: [.font: caption, .foregroundColor: UIColor.secondaryLabel])
                                if let url = readerURL("source", passageID: passage.id) { heading.addAttribute(.link, value: url, range: NSRange(location: 0, length: heading.length)) }
                                heading.append(NSAttributedString(string: "\n", attributes: [.font: caption]))
                                result.append(heading)
                            }
                            let layerStart = result.length
                            let comparisonSource = preferences.viewMode == .parallel && !layer.isTranslation && !passage.heading
                            let ink = revealedSource ? UIColor.secondaryLabel : comparisonSource ? UIColor.label.withAlphaComponent(preferences.parallelSourceOpacity) : UIColor.label
                            let layerFont = comparisonSource ? actualFont.withSize(actualFont.pointSize * preferences.parallelSourceScale) : actualFont
                            let prefix = !layer.isTranslation && sourceStart == 0 ? ReaderParagraphPresentation.leadingIndentUTF16(layer.text, kind: session.book.kind, heading: passage.heading) : 0
                            let displayed = (layer.text as NSString).substring(from: prefix)
                            let bodyStyle = style.mutableCopy() as! NSMutableParagraphStyle
                            if preferences.viewMode == .parallel, layerIndex + 1 < layers.count {
                                bodyStyle.paragraphSpacing = min(8, preferences.parallelSpacing)
                            }
                            if !passage.heading && (layer.isTranslation || sourceStart == 0) { bodyStyle.firstLineHeadIndent = preferences.firstLineIndent == .twoCharacters ? layerFont.pointSize * 2 : 0 }
                            result.append(NSAttributedString(string: displayed, attributes: [.font: layerFont, .foregroundColor: ink, .paragraphStyle: bodyStyle]))
                            result.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: style]))
                            let presentation = layer.isTranslation ? ReaderBookmarkPresentation(layer: preferences.translationVariant, targetLanguage: session.translationSettings.targetLanguage, text: layer.text, utf16Offset: 0, viewMode: preferences.viewMode) : nil
                            coordinator.spans.append(Span(passage: slice.original, range: NSRange(location: layerStart, length: result.length - layerStart), sourceOffsets: sourceOffsets(for: passage, at: passageIndex), isTranslation: layer.isTranslation, sourceUTF16Start: sourceStart + prefix, sourceUTF16End: sourceEnd, bookmarkPresentation: presentation, presentationTextLength: layer.isTranslation ? layer.text.utf16.count : nil))
                        }
                    }
                    if passage.resourcePath != nil {
                        coordinator.spans.append(Span(passage: passage, range: NSRange(location: start, length: result.length - start), sourceOffsets: sourceOffsets(for: passage, at: passageIndex)))
                    }
                }
                }
                // TextKit's extra trailing line also needs the real body font on
                // its first layout. Set the default before restoring every run's
                // own heading, caption and link attributes below.
                view.font = font
                coordinator.speechFollower.invalidate(in: view)
                view.attributedText = result
                if let selection, NSMaxRange(selection.range) <= result.length,
                   (result.string as NSString).substring(with: selection.range) == selection.text {
                    view.selectedRange = selection.range
                } else { view.selectedRange = NSRange(location: 0, length: 0) }
                coordinator.navigationID = session.navigationID
                coordinator.restore(anchor, translatedViewport: translatedViewport, persistCheckpoint: !navigating)
            } else if navigating || layoutChanged || navigationModeChanged {
                coordinator.protectRestoration(in: view)
                coordinator.navigationID = session.navigationID
                coordinator.restoring = true
                if navigating { view.selectedRange = NSRange(location: 0, length: 0) }
                coordinator.restore(anchor, translatedViewport: bookmarkViewport, persistCheckpoint: !navigating)
            }
            coordinator.renderedNavigationMode = preferences.navigationMode
            coordinator.configureNavigation(view)
            coordinator.reportVisiblePage()
        }
        private var restorationCover = false
        private var deferredContentUpdate = false
        private func protectRestoration(in view: UITextView) {
            guard pendingPageTransition == nil, view.attributedText.length > 0, !pageCurl.isActive else { return }
            if let snapshot = pageCurl.snapshot(from: view) {
                pageCurl.protect(snapshot, over: view, paper: pagePaper); restorationCover = true
            }
        }
        private var renderedNavigationMode: ReaderNavigationMode?
        private func sameTypography(_ rendered: ReaderPreferences?, _ current: ReaderPreferences) -> Bool {
            guard let rendered else { return false }
            return rendered.fontStyle == current.fontStyle && rendered.latinFont == current.latinFont && rendered.fontSize == current.fontSize
                && rendered.lineSpacing == current.lineSpacing && rendered.viewMode == current.viewMode
                && rendered.firstLineIndent == current.firstLineIndent
                && rendered.translationVariant == current.translationVariant
                && rendered.parallelOrder == current.parallelOrder && rendered.parallelSourceScale == current.parallelSourceScale
                && rendered.parallelSourceOpacity == current.parallelSourceOpacity && rendered.parallelSpacing == current.parallelSpacing
        }
        private func contentSignature(in view: UITextView, width: Int) -> String {
            let session = parent.session, p = session.state.preferences
            return "\(InterfaceLanguage.current().rawValue)-\(textWindow?.signature ?? "")-\(session.chapter.id)-\(p.fontStyle)-\(p.latinFont)-\(p.fontSize)-\(p.lineSpacing)-\(p.firstLineIndent)-\(p.viewMode)-\(p.translationVariant)-\(p.parallelOrder)-\(p.parallelSourceScale)-\(p.parallelSourceOpacity)-\(p.parallelSpacing)-\(p.viewMode == .source ? 0 : session.contentRevision)-\(p.viewMode != .source && session.followingTranslationEnabled)-\(revealedSources.sorted().joined(separator: ","))-\(session.packageVerificationPending)-\(view.traitCollection.preferredContentSizeCategory.rawValue)-\(width)"
        }
        var parent: TextReadingView
        weak var view: UITextView?
        private(set) var contentBuildCount = 0
        private(set) var paginationBuildCount = 0
        var spans: [Span] = []
        var markdown: MarkdownChapterLayout?
        var markdownChapterID: String?
        private(set) var markdownDisplayPrefix = 0
        private let speechFollower = ReaderSpeechTextFollower()
        var paragraphSelection: ReaderParagraphSelectionObserver?
        private var paragraphMenu: ReaderParagraphEditMenu?
        struct TranslatedViewport {
            let passageID: String
            let offset: Int
            let text: String
            var bookmarkPresentation: ReaderBookmarkPresentation? = nil
        }
        private func requestedBookmarkViewport() -> TranslatedViewport? {
            guard let request = parent.session.bookmarkNavigation, request.navigationID == parent.session.navigationID,
                  let text = parent.session.verifiedBookmarkText(anchor: request.anchor, presentation: request.presentation) else { return nil }
            return TranslatedViewport(passageID: request.anchor.passageID, offset: request.presentation.utf16Offset,
                text: text, bookmarkPresentation: request.presentation)
        }
        private var renderedPreferences: ReaderPreferences?
        private var pendingTranslatedViewport: TranslatedViewport?
        private func translatedViewport() -> TranslatedViewport? {
            guard let view, view.bounds.width > 0, view.attributedText.length > 0 else { return nil }
            let readingTop = max(0, parent.pageInsets.top)
            let point = CGPoint(x: 1, y: max(0, view.contentOffset.y + readingTop + 1 - view.textContainerInset.top))
            let index = view.layoutManager.characterIndex(for: point, in: view.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
            guard let span = spans.last(where: { $0.range.location <= index }), span.isTranslation,
                  NSMaxRange(span.range) <= view.attributedText.length else { return nil }
            return TranslatedViewport(passageID: span.passage.id, offset: min(max(0, index - span.range.location), max(0, span.range.length - 1)),
                                      text: (view.attributedText.string as NSString).substring(with: span.range))
        }
        var signature = ""
        var navigationID: UUID?
        var renderedChapterID: String?
        var renderedWidth = 0
        private var renderedSize = CGSize.zero
        private var renderedInsets = UIEdgeInsets.zero
        private var indexedSessionID: ObjectIdentifier?
        private var indexedChapterIndex: Int?
        var restoring = false
        private(set) var isInvalidated = false
        private var presentationRequest = UUID()
        var edgeTap: ReaderEdgeTapHandler?
        var pageTurn: ReaderPageTurnGestureHandler?
        private var bookmarkGesture: ReaderBookmarkGestureHandler?
        private(set) var aiPullGesture: ReaderAIPullGestureHandler?
        private var lastBookmarkViewport: [ReaderBookmarkVisibleRange] = []
        var selectionDismissalID: UUID?
        private var pagination: ReaderTextPagination?
        private var paginationKey: String?
        private var lastReportedPage: ReaderPagePosition?
        private let visiblePageLayout = ReaderVisiblePageLayout()
        private var visiblePageGeometry: String?
        private var lastVisiblePage: ReaderVisiblePage?
        private var visiblePageReportGeneration = 0
        private struct PendingPageTransition {
            let direction: ReaderPageDirection
            let snapshot: UIView?
            let navigation: UUID
            let owner: ObjectIdentifier
            let chapterID: String
            let preferences: ReaderPreferences
            let size: CGSize
            let insets: UIEdgeInsets
            var restorationGeneration: Int?
        }
        private var pendingPageTransition: PendingPageTransition?
        private var pendingTransitionIsCurrent: Bool {
            guard let pending = pendingPageTransition, let view else { return false }
            return pending.navigation == parent.session.navigationID && pending.owner == ObjectIdentifier(parent.session)
                && pending.chapterID == parent.session.chapter.id && sameTypography(pending.preferences, parent.session.state.preferences)
                && pending.preferences.navigationMode == parent.session.state.preferences.navigationMode
                && pending.size == view.bounds.size && pending.insets == parent.pageInsets
        }
        private let pageCurl = ReaderPageCurlTransition()
        private var consumedPageRequests = Set<UUID>()
        private var pendingPageRequest: ReaderPageRequest?
        private var delayed: DispatchWorkItem?
        private var restorationGeneration = 0
        private var resignObserver: NSObjectProtocol?
        init(parent: TextReadingView) {
            self.parent = parent
            super.init()
            resignObserver = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated {
                self?.aiPullGesture?.cancel(); self?.bookmarkGesture?.cancel(); self?.cancelPageTransition(.notReady); self?.capture()
            } }
        }
        deinit { delayed?.cancel(); if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) } }
        func updatePresentation(in textView: UITextView) {
            let request = UUID(); presentationRequest = request
            let hidden = !parent.isSurfaceVisible
            let interactive = parent.isSurfaceVisible && parent.isReadingSurfaceActive
            guard textView.isHidden != hidden || textView.isUserInteractionEnabled != interactive || textView.accessibilityElementsHidden != !interactive else { return }
            let owner = ObjectIdentifier(parent.session)
            // Disabling or hiding a selected UITextView resigns focus, which
            // asks SwiftUI for the next responder. Leave its active graph update
            // before UIKit makes that request, just as selection dismissal does.
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, !self.isInvalidated, let textView, self.view === textView,
                      self.presentationRequest == request, ObjectIdentifier(self.parent.session) == owner,
                      !self.parent.isSurfaceVisible == hidden,
                      (self.parent.isSurfaceVisible && self.parent.isReadingSurfaceActive) == interactive else { return }
                if textView.isHidden != hidden { textView.isHidden = hidden }
                if textView.isUserInteractionEnabled != interactive { textView.isUserInteractionEnabled = interactive }
                if textView.accessibilityElementsHidden != !interactive { textView.accessibilityElementsHidden = !interactive }
            }
        }
        func dismissSelection(in textView: UITextView, id: UUID) {
            guard !isInvalidated else { return }
            guard selectionDismissalID != id else { return }
            selectionDismissalID = id
            guard let window = textView.window else { return }
            let owner = ObjectIdentifier(parent.session), navigation = parent.session.navigationID
            let chapterIndex = parent.session.chapterIndex, chapter = parent.session.chapter.id
            let generation = restorationGeneration, range = textView.selectedRange
            // Resigning here synchronously can ask SwiftUI for its next responder
            // while updateUIView is still updating that same responder graph.
            DispatchQueue.main.async { [weak self, weak textView, weak window] in
                guard let self, !self.isInvalidated, let textView, let window, self.view === textView,
                      self.selectionDismissalID == id, textView.window === window,
                      self.indexedSessionID == owner, owner == ObjectIdentifier(self.parent.session),
                      self.indexedChapterIndex == chapterIndex, chapterIndex == self.parent.session.chapterIndex,
                      self.renderedChapterID == chapter, chapter == self.parent.session.chapter.id,
                      self.navigationID == navigation, navigation == self.parent.session.navigationID,
                      self.restorationGeneration == generation, textView.selectedRange == range else { return }
                if textView.selectedRange != NSRange(location: 0, length: 0) {
                    textView.selectedRange = NSRange(location: 0, length: 0)
                }
                if textView.isFirstResponder { textView.resignFirstResponder() }
            }
        }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            guard !isInvalidated else { return }
            invalidateVisiblePage()
            cancelPageTransition(.blocked)
            paragraphSelection?.cancel()
            restorationGeneration += 1; restoring = false; pendingTranslatedViewport = nil; cancelPendingCapture()
            parent.session.clearTransientSelection()
            parent.onReadingScroll()
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            updateTranslationMarkers()
            invalidateVisiblePage()
            guard checkpointVisible() else { return }
            schedulePersistence()
            reportPagePosition()
        }
        func cancelPendingCapture() { delayed?.cancel(); delayed = nil }
        private func schedulePersistence() {
            cancelPendingCapture()
            let generation = restorationGeneration, navigation = navigationID, chapter = renderedChapterID
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.isInvalidated, self.restorationGeneration == generation, self.navigationID == navigation,
                      self.renderedChapterID == chapter else { return }
                self.persistCheckpoint()
            }; delayed = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { capture(); continueScrollingWindow() }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { capture(); continueScrollingWindow() } }
        private func continueScrollingWindow() {
            guard !restoring, let view, view.selectedRange.length == 0,
                  parent.session.state.preferences.navigationMode != .paged, let current = textWindow,
                  let anchor = parent.session.currentAnchor else { return }
            let nearEnd = view.contentOffset.y + view.bounds.height * 2 >= view.contentSize.height && current.nextAnchor != nil
            let nearStart = view.contentOffset.y <= view.bounds.height && current.previousAnchor != nil
            guard nearEnd || nearStart else { return }
            let next = ReadingTextWindow(chapter: parent.session.chapter, anchor: anchor, reusing: current)
            guard next.signature != current.signature else { return }
            let navigation = parent.session.navigationID
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, !self.isInvalidated, !self.restoring,
                      self.parent.session.navigationID == navigation, view.selectedRange.length == 0 else { return }
                self.textWindow = next; self.updateContent(view)
            }
        }
        func capture() {
            if checkpointVisible() { cancelPendingCapture(); persistCheckpoint() }
            reportVisiblePage()
        }
        private func currentVisiblePageGeometry() -> String? {
            guard !isInvalidated, !restoring, !pageCurl.isActive, pendingPageTransition == nil,
                  let view, view.window != nil, !view.isDragging, !view.isDecelerating,
                  view.bounds.width > 0, view.bounds.height > 0, !spans.isEmpty,
                  indexedSessionID == ObjectIdentifier(parent.session), indexedChapterIndex == parent.session.chapterIndex,
                  renderedChapterID == parent.session.chapter.id, navigationID == parent.session.navigationID,
                  renderedSize == view.bounds.size, renderedInsets == view.textContainerInset,
                  renderedInsets == layout(for: view).insets,
                  signature == contentSignature(in: view, width: renderedWidth) else { return nil }
            return "\(signature)-\(view.bounds)-\(view.textContainerInset)-\(parent.pageInsets)-\(parent.session.state.preferences)-\(parent.session.contentRevision)"
        }
        func visiblePage() -> ReaderVisiblePage? {
            guard let geometry = currentVisiblePageGeometry(), let view else { return nil }
            view.layoutManager.ensureLayout(for: view.textContainer)
            let viewport = (view as? ReflowTextView)?.visibleReadingRect ?? view.bounds.inset(by: parent.pageInsets)
            guard viewport.width > 0, viewport.height > 0,
                  let ids = passageIDs(in: [viewport], textView: view).first, !ids.isEmpty else { return nil }
            let (following, unloaded) = parent.preparesFollowingTranslations
                ? followingTranslationPages(in: view, viewport: viewport) : ([], nil)
            if visiblePageGeometry != geometry { visiblePageLayout.invalidate(); visiblePageGeometry = geometry }
            visiblePageLayout.bind { [weak self] in self?.currentVisiblePageGeometry() == geometry }
            return ReaderVisiblePage(session: parent.session, chapterID: parent.session.chapter.id, passageIDs: ids,
                                     followingPages: following, nextUnloadedChapter: unloaded,
                                     measuredLookahead: parent.preparesFollowingTranslations, layout: visiblePageLayout)
        }
        private func passageIDs(in viewports: [CGRect], textView view: UITextView) -> [[String]] {
            let rects = viewports.map { $0.offsetBy(dx: -view.textContainerInset.left, dy: -view.textContainerInset.top) }
            let displayed = view.attributedText.string as NSString
            var ids = rects.map { _ in Set<String>() }
            for span in spans where ReadingTranslationPlan.isPageText(span.passage, in: parent.session.book) && span.range.length > 0 {
                guard span.range.location >= 0, NSMaxRange(span.range) <= displayed.length else { continue }
                var range = span.range
                while range.length > 0, let scalar = UnicodeScalar(displayed.character(at: NSMaxRange(range) - 1)), CharacterSet.whitespacesAndNewlines.contains(scalar) { range.length -= 1 }
                guard range.length > 0 else { continue }
                let glyphs = view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                view.layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: view.textContainer) { rect, _ in
                    for index in rects.indices {
                        let overlap = rect.intersection(rects[index])
                        if !overlap.isNull, overlap.width > 0, overlap.height > 0 { ids[index].insert(span.passage.id) }
                    }
                }
            }
            return ids.map { page in
                parent.session.chapter.passages.compactMap { page.contains($0.id) ? $0.id : nil }
            }
        }
        private func followingTranslationPages(in view: UITextView, viewport: CGRect) -> ([[String]], Int?) {
            var result = measuredTranslationPages(in: view, viewport: viewport, skippingCurrent: true, limit: 5)
            let session = parent.session
            var index = session.chapterIndex
            var next = textWindow?.nextAnchor
            var previewed = 0
            while result.count < 5, previewed < 6 {
                previewed += 1
                if next == nil { index += 1 }
                guard session.book.chapters.indices.contains(index) else { break }
                let chapter = session.book.chapters[index]
                guard !chapter.passages.isEmpty else { return (result, index) }
                let start = next
                let (preview, renderer) = pageMeasurementView(like: view, chapterIndex: index, anchor: start)
                let previewViewport = (preview as? ReflowTextView)?.visibleReadingRect ?? preview.bounds.inset(by: parent.pageInsets)
                result += renderer.measuredTranslationPages(in: preview, viewport: previewViewport, skippingCurrent: false, limit: 5 - result.count)
                next = renderer.textWindow?.nextAnchor
                renderer.invalidate()
                if next != nil, next == start { break }
            }
            return (result, nil)
        }
        private func measuredTranslationPages(in view: UITextView, viewport: CGRect, skippingCurrent: Bool, limit: Int) -> [[String]] {
            guard viewport.width > 0, viewport.height > 0, limit > 0 else { return [] }
            if parent.session.state.preferences.navigationMode == .paged {
                refreshPagination()
                guard let pagination else { return [] }
                let index = pagination.index(at: view.contentOffset.y)
                let pages = pagination.origins.indices.dropFirst(index + (skippingCurrent ? 1 : 0)).prefix(limit)
                let height = max(0, view.bounds.height - parent.pageInsets.top - parent.pageInsets.bottom)
                let rects = pages.map { page in
                    let top = pagination.origins[page] + parent.pageInsets.top
                    let room = pagination.origins.indices.contains(page + 1)
                        ? min(height, pagination.origins[page + 1] + parent.pageInsets.top - top) : height
                    return CGRect(x: viewport.minX, y: top, width: viewport.width, height: room)
                }
                return passageIDs(in: rects, textView: view)
            }
            let lastText = view.layoutManager.usedRect(for: view.textContainer).maxY + view.textContainerInset.top
            let start = skippingCurrent ? 1 : 0
            let rects = (start..<(start + limit)).map { viewport.offsetBy(dx: 0, dy: CGFloat($0) * viewport.height) }
                .prefix { $0.minY < lastText }
            return passageIDs(in: Array(rects), textView: view)
        }
        private func pageMeasurementView(like view: UITextView, chapterIndex: Int, anchor: ReadingAnchor?) -> (UITextView, Coordinator) {
            let session = parent.session
            var state = session.state
            state.anchor = anchor ?? session.book.chapters[chapterIndex].passages.first.map {
                ReadingAnchor(chapterID: session.book.chapters[chapterIndex].id, passageID: $0.id)
            }
            let local = ReaderSession(book: session.book, state: state, original: session.original, directory: session.directory, library: ReaderPagePreviewStore())
            local.updateTranslations(session.translations)
            let preview = ReflowTextView()
            preview.frame = CGRect(origin: .zero, size: view.bounds.size)
            preview.isEditable = false; preview.isSelectable = false
            preview.contentInsetAdjustmentBehavior = .never
            preview.textContainer.lineFragmentPadding = view.textContainer.lineFragmentPadding
            preview.traitOverrides.preferredContentSizeCategory = view.traitCollection.preferredContentSizeCategory
            let parent = TextReadingView(session: local, pageInsets: parent.pageInsets, onNote: { _ in }, onSource: { _ in }, onWake: { _ in }, onReadingScroll: {})
            let renderer = parent.makeCoordinator(); renderer.view = preview
            renderer.updateContent(preview)
            renderer.restore(state.anchor, immediately: true)
            return (preview, renderer)
        }
        private func invalidateVisiblePage() {
            visiblePageLayout.invalidate(); visiblePageGeometry = nil
            publishVisiblePage(nil)
            publishBookmarkViewport([])
        }
        private func reportVisiblePage() {
            publishVisiblePage(visiblePage()); reportBookmarkViewport()
            if UIAccessibility.isVoiceOverRunning, let view { refreshParagraphAccessibility(in: view) }
        }
        private func publishVisiblePage(_ page: ReaderVisiblePage?) {
            guard page != lastVisiblePage else { return }
            lastVisiblePage = page; visiblePageReportGeneration += 1
            let generation = visiblePageReportGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isInvalidated, self.visiblePageReportGeneration == generation else { return }
                guard page?.isCurrent(self.parent.session) != false else { return }
                self.parent.onVisiblePage?(page)
            }
        }
        private func renderedImageRect(in span: Span, view: UITextView) -> CGRect? {
            guard span.passage.resourcePath != nil, span.range.length > 0,
                  span.range.location < view.attributedText.length,
                  let attachment = view.attributedText.attribute(.attachment, at: span.range.location, effectiveRange: nil) as? NSTextAttachment,
                  attachment.image != nil else { return nil }
            let glyphs = view.layoutManager.glyphRange(forCharacterRange: NSRange(location: span.range.location, length: 1), actualCharacterRange: nil)
            let rect = view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
            guard rect.minY.isFinite, rect.height.isFinite, rect.height > 0 else { return nil }
            return rect
        }
        @discardableResult func checkpointVisible() -> Bool {
            guard !restoring, let view, view.bounds.width > 0, !spans.isEmpty,
                  indexedSessionID == ObjectIdentifier(parent.session), indexedChapterIndex == parent.session.chapterIndex,
                  renderedChapterID == parent.session.chapter.id, navigationID == parent.session.navigationID,
                  renderedWidth == Int(layout(for: view).contentWidth), renderedSize == view.bounds.size,
                  renderedInsets == view.textContainerInset, renderedInsets == layout(for: view).insets,
                  signature == contentSignature(in: view, width: renderedWidth) else { return false }
            // Sample inside the visible line. Its exact top edge may resolve to
            // the previous paragraph's trailing newline after a width reflow.
            let readingTop = max(0, parent.pageInsets.top)
            let point = CGPoint(x: 1, y: max(0, view.contentOffset.y + readingTop + 1 - view.textContainerInset.top))
            let index = view.layoutManager.characterIndex(for: point, in: view.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
            let span = spans.last(where: { $0.range.location <= index }) ?? spans[0]
            var anchor = locatorAnchor(for: span, displayedIndex: index)
            // The image's rendered height changes with column width. Preserve a
            // source-relative point, not a page number or old display offset.
            let readingY = view.contentOffset.y + readingTop - view.textContainerInset.top
            // An image span also contains its displayed alternative and trailing
            // spacing. Keep those at the source-image endpoint, never an invented
            // author-text scalar or a fallback to the top of a tall illustration.
            if let image = renderedImageRect(in: span, view: view), readingY >= image.minY {
                anchor.characterOffset = 0
                anchor.resourceY = min(1, max(0, Double((readingY - image.minY) / image.height)))
            }
            parent.session.recordVisible(anchor, navigationID: parent.session.navigationID)
            reportReadingPosition(span: span, displayedIndex: index)
            return true
        }
        private func reportReadingPosition(span: Span, displayedIndex: Int) {
            guard !isInvalidated, span.passage.resourcePath == nil else { return }
            let layer = span.isTranslation ? parent.session.state.preferences.translationVariant.rawValue : "original"
            let text = span.isTranslation ? parent.session.translations[span.passage.id]?.text(parent.session.state.preferences.translationVariant) : span.passage.text
            guard let text else { return }
            let offset = span.isTranslation ? min(text.utf16.count, max(0, displayedIndex - span.range.location)) : sourceOffset(in: span, displayedIndex: displayedIndex)
            parent.onReadingPosition?(ReaderSpeechLocation(chapterID: parent.session.chapter.id, passageID: span.passage.id, layer: layer, snapshot: text, utf16Offset: offset))
        }
        private func reportReadingPosition(in view: UITextView) {
            guard !restoring, !spans.isEmpty else { return }
            let point = CGPoint(x: 1, y: max(0, view.contentOffset.y + parent.pageInsets.top + 1 - view.textContainerInset.top))
            let index = view.layoutManager.characterIndex(for: point, in: view.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
            let span = spans.last(where: { $0.range.location <= index }) ?? spans[0]
            reportReadingPosition(span: span, displayedIndex: index)
        }
        func updateSpeech(_ view: UITextView) {
            guard !isInvalidated, !restoring else { return }
            var target: ReaderSpeechTextTarget?
            if view.selectedRange.length == 0, let highlight = parent.speechHighlight,
               highlight.location.chapterID == parent.session.chapter.id,
               let span = spans.first(where: { $0.passage.id == highlight.location.passageID && ($0.isTranslation == (highlight.location.layer != "original")) }) {
                let snapshot = span.isTranslation ? parent.session.translations[span.passage.id]?.text(parent.session.state.preferences.translationVariant) : span.passage.text
                let layerMatches = !span.isTranslation || parent.session.state.preferences.translationVariant.rawValue == highlight.location.layer
                func displayed(_ range: NSRange) -> NSRange? {
                    guard range.location >= 0, range.length > 0, NSMaxRange(range) <= highlight.location.snapshot.utf16.count else { return nil }
                    if let source = span.sourceRange, let markdown {
                        let start = self.markdownDisplayPrefix + markdown.document.displayedUTF16Offset(forSourceUTF16Offset: source.location + range.location)
                        let end = self.markdownDisplayPrefix + markdown.document.displayedUTF16Offset(forSourceUTF16Offset: source.location + NSMaxRange(range))
                        return NSRange(location: start, length: max(0, end - start))
                    }
                    let visible = span.isTranslation ? range : NSIntersectionRange(range, NSRange(location: span.sourceUTF16Start, length: (span.sourceUTF16End ?? span.sourceOffsets.utf16Count) - span.sourceUTF16Start))
                    guard visible.length > 0 else { return nil }
                    let start = span.range.location + visible.location - (span.isTranslation ? 0 : span.sourceUTF16Start)
                    guard start >= span.range.location, start + visible.length <= NSMaxRange(span.range) else { return nil }
                    return NSRange(location: start, length: visible.length)
                }
                if snapshot == highlight.location.snapshot, layerMatches, let sentence = displayed(highlight.sentenceRange), let word = displayed(highlight.wordRange) {
                    target = ReaderSpeechTextTarget(sentence: sentence, word: word)
                }
            }
            let viewport = (view as? ReflowTextView)?.visibleReadingRect ?? CGRect(x: view.bounds.minX, y: view.bounds.minY + parent.pageInsets.top, width: view.bounds.width, height: max(1, view.bounds.height - parent.pageInsets.top - parent.pageInsets.bottom))
            let wasRestoring = restoring; restoring = true
            speechFollower.apply(to: view, target: target, following: parent.followsSpeech, viewport: viewport, pages: parent.session.state.preferences.navigationMode == .paged ? pagination : nil)
            restoring = wasRestoring
            if target != nil {
                let generation = restorationGeneration, navigation = navigationID
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isInvalidated, self.restorationGeneration == generation, self.navigationID == navigation else { return }
                    self.capture(); self.reportPagePosition()
                }
            }
        }
        private func locatorAnchor(for span: Span, displayedIndex: Int) -> ReadingAnchor {
            let chapterID = parent.session.chapter.id, passage = span.passage
            if span.isTranslation {
                let variant = parent.session.state.preferences.translationVariant
                let target = parent.session.translationSettings.targetLanguage.rawValue
                let translation = parent.session.translations[passage.id]
                if let text = ReadingLocator.layerText(for: passage, layer: variant.rawValue, targetLanguage: target, translation: translation, currentTargetLanguage: target) {
                    let offset = min(max(0, displayedIndex - span.range.location), text.utf16.count)
                    return ReadingLocator.locatorAnchor(anchor: ReadingAnchor(chapterID: chapterID, passageID: passage.id), layer: variant.rawValue, targetLanguage: target, text: text, utf16Offset: offset)
                }
                return ReadingAnchor(chapterID: chapterID, passageID: passage.id, characterOffset: 0)
            }
            let utf16 = sourceOffset(in: span, displayedIndex: displayedIndex)
            let scalar = span.sourceOffsets.scalarOffset(forUTF16Offset: utf16)
            var anchor = ReadingAnchor(chapterID: chapterID, passageID: passage.id, characterOffset: scalar)
            if passage.resourcePath == nil,
               let text = ReadingLocator.layerText(for: passage, layer: "original", targetLanguage: nil, translation: nil),
               text == passage.text, utf16 >= 0, utf16 <= text.utf16.count {
                anchor = ReadingLocator.locatorAnchor(anchor: anchor, layer: "original", targetLanguage: nil, text: text, utf16Offset: utf16)
            }
            return anchor
        }

        private func translationDisplayedOffset(for anchor: ReadingAnchor, span: Span) -> Int? {
            let preferences = parent.session.state.preferences
            let target = parent.session.translationSettings.targetLanguage.rawValue
            guard let passage = parent.session.book.chapters.first(where: { $0.id == anchor.chapterID })?.passages.first(where: { $0.id == anchor.passageID }) else { return nil }
            let result = ReadingLocator.resolveTranslationOffset(anchor: anchor, passage: passage,
                translation: parent.session.translations[passage.id], currentVariant: preferences.translationVariant,
                currentTargetLanguage: target, displayedVariant: span.bookmarkPresentation?.layer)
            if let message = result.message { parent.session.message = message }
            guard let offset = result.offset else { return nil }
            return span.range.location + offset
        }

        private func sourceOffset(in span: Span, displayedIndex: Int) -> Int {
            if span.isTranslation { return 0 }
            if let source = span.sourceRange, let markdown {
                return min(max(span.sourceUTF16Start, span.sourceUTF16Start + markdown.document.sourceUTF16Offset(at: max(0, displayedIndex - markdownDisplayPrefix)) - source.location), span.sourceUTF16End ?? span.sourceOffsets.utf16Count)
            }
            return min(max(span.sourceUTF16Start, span.sourceUTF16Start + displayedIndex - span.range.location), span.sourceUTF16End ?? span.sourceOffsets.utf16Count)
        }
        private func persistCheckpoint() {
            guard !restoring, renderedChapterID == parent.session.chapter.id, navigationID == parent.session.navigationID,
                  indexedSessionID == ObjectIdentifier(parent.session), indexedChapterIndex == parent.session.chapterIndex,
                  let anchor = parent.session.currentAnchor else { return }
            parent.session.moved(anchor)
        }
        func selectedText() -> (range: NSRange, text: String)? {
            guard let view, view.selectedRange.length > 0, NSMaxRange(view.selectedRange) <= view.attributedText.length else { return nil }
            return (view.selectedRange, (view.attributedText.string as NSString).substring(with: view.selectedRange))
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isInvalidated else { return }
            if textView.selectedRange.length > 0 { edgeTap?.cancelPending(); cancelPageTransition(.blocked) }
            paragraphSelection?.selectionChanged()
            let range = textView.selectedRange, navigation = navigationID
            // UIKit can notify synchronously during representable updates. Publish
            // only the latest user selection after that update has completed.
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, !self.isInvalidated, let textView, self.view === textView, !self.restoring,
                      self.indexedSessionID == ObjectIdentifier(self.parent.session),
                      self.indexedChapterIndex == self.parent.session.chapterIndex,
                      self.navigationID == navigation, self.parent.session.navigationID == navigation,
                      self.renderedChapterID == self.parent.session.chapter.id,
                      textView.selectedRange == range else { return }
                let paragraph = self.paragraphRange(containing: range).flatMap { self.selectedQuote(in: textView, range: $0) }
                self.parent.onParagraphCandidate?(paragraph)
                self.parent.onSelectionChange?(self.selectedQuote(in: textView, range: range), range.length > 0)
            }
        }
        func invalidate() {
            aiPullGesture?.invalidate(); aiPullGesture = nil
            translationMarkers.values.forEach { $0.removeFromSuperview() }; translationMarkers = [:]
            bookmarkGesture?.invalidate(); bookmarkGesture = nil
            edgeTap?.invalidate(); edgeTap = nil
            queuedPages = []
            guard !isInvalidated else { return }
            // SwiftUI may be invalidating its graph while native observers are
            // removed. Stop every host callback before any removal can reenter.
            isInvalidated = true; restoring = true
            visiblePageLayout.invalidate(); visiblePageGeometry = nil
            let onVisiblePage = parent.onVisiblePage; parent.onVisiblePage = nil
            DispatchQueue.main.async { onVisiblePage?(nil) }
            let onBookmarkViewport = parent.onBookmarkViewport
            parent.onBookmark = nil; parent.onBookmarkPull = nil; parent.onBookmarkViewport = nil; parent.onBookmarkCapture = nil
            DispatchQueue.main.async { onBookmarkViewport?([]) }
            parent.onTouchActivity = nil; parent.onSelectionChange = nil
            parent.onPageChange = nil; parent.onReadingPosition = nil; parent.onPageRequestResult = nil
            view?.delegate = nil
            cancelPageTransition(.notReady)
            paragraphMenu?.invalidate(); paragraphMenu = nil
            paragraphSelection?.invalidate(); paragraphSelection = nil
            restorationGeneration += 1; cancelPendingCapture(); view = nil
            spans = []; textWindow = nil; indexedSessionID = nil; indexedChapterIndex = nil
            markdown = nil; markdownChapterID = nil
            pageTurn?.invalidate(); pageTurn = nil; pagination = nil; paginationKey = nil
        }
        private var bookmarkBlocked: Bool {
            isInvalidated || !parent.isReadingSurfaceActive || parent.session.packageVerificationError != nil
                || restoring || pageCurl.isActive || pendingPageTransition != nil || view?.selectedRange.length != 0
                || UIMenuController.shared.isMenuVisible || aiPullGesture?.ownsTouch == true
        }
        private var aiPullBlocked: Bool {
            isInvalidated || !parent.isReadingSurfaceActive || parent.session.packageVerificationError != nil
                || restoring || pageCurl.isActive || pendingPageTransition != nil || view?.selectedRange.length != 0
                || bookmarkGesture?.recognizer.state == .began || bookmarkGesture?.recognizer.state == .changed
                || pageTurn?.recognizer.state == .began || pageTurn?.recognizer.state == .changed
                || UIMenuController.shared.isMenuVisible
        }
        private var aiPullContext: String? {
            guard !aiPullBlocked, let view, renderedChapterID == parent.session.chapter.id,
                  indexedSessionID == ObjectIdentifier(parent.session), navigationID == parent.session.navigationID else { return nil }
            return "\(ObjectIdentifier(parent.session))-\(parent.session.navigationID)-\(parent.session.book.sourceVersion)-\(parent.session.state.preferences)-\(parent.session.contentRevision)-\(view.bounds)-\(parent.pageInsets)"
        }
        func configureAIPullGesture(_ view: UITextView) {
            guard parent.onAIPullBegin != nil, parent.onAIPullCommit != nil,
                  parent.session.state.preferences.navigationMode == .paged else {
                aiPullGesture?.invalidate(); aiPullGesture = nil
                (view as? ReflowTextView)?.readerAIPullRecognizer = nil
                return
            }
            if aiPullGesture == nil {
                aiPullGesture = ReaderAIPullGestureHandler(view: view, blocked: { [weak self] in self?.aiPullBlocked != false },
                    context: { [weak self] in self?.aiPullContext }, readingRect: { [weak self, weak view] in
                        guard let self, let view else { return .zero }
                        return (view as? ReflowTextView)?.visibleReadingRect ?? view.bounds.inset(by: self.parent.pageInsets)
                    }, onBegin: { [weak self] in
                        guard let self, !self.aiPullBlocked else { return false }
                        self.edgeTap?.cancelPending(); self.cancelQueuedUserTurns(); self.bookmarkGesture?.cancel()
                        return self.parent.onAIPullBegin?() == true
                    }, onChange: { [weak self] in self?.parent.onAIPull?($0) },
                    onCommit: { [weak self] in self?.parent.onAIPullCommit?() },
                    onCancel: { [weak self] in self?.parent.onAIPullCancel?() })
                (view as? ReflowTextView)?.readerAIPullRecognizer = aiPullGesture?.recognizer
            }
            aiPullGesture?.configure(enabled: parent.isReadingSurfaceActive)
        }
        private var bookmarkContext: String? {
            guard !bookmarkBlocked, let view, renderedChapterID == parent.session.chapter.id,
                  navigationID == parent.session.navigationID else { return nil }
            return "\(ObjectIdentifier(parent.session))-\(parent.session.navigationID)-\(parent.session.book.sourceVersion)-\(parent.session.state.preferences)-\(parent.session.contentRevision)-\(view.bounds.size)-\(parent.pageInsets)"
        }
        func configureBookmarkGesture(_ view: UITextView) {
            if bookmarkGesture == nil {
                bookmarkGesture = ReaderBookmarkGestureHandler(view: view, blocked: { [weak self] in self?.bookmarkBlocked != false },
                    isPaged: { [weak self] in self?.parent.session.state.preferences.navigationMode == .paged },
                    isTrueTop: { [weak self] scroll in
                        guard let self, self.textWindow?.previousAnchor == nil else { return false }
                        return scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1
                    }, capture: { [weak self] in
                        guard let self, let capture = self.bookmarkCapture(), let context = self.bookmarkContext else { return nil }
                        return ReaderBookmarkGestureCapture(anchor: capture.anchor, context: context, presentation: capture.presentation)
                    }, context: { [weak self] in self?.bookmarkContext }, readingRect: { [weak self, weak view] in
                        guard let self, let view else { return .zero }
                        return (view as? ReflowTextView)?.visibleReadingRect ?? view.bounds.inset(by: self.parent.pageInsets)
                    }, onBookmark: { [weak self] anchor in self?.parent.onBookmark?(anchor) },
                    onFeedback: { [weak self] value in self?.parent.onBookmarkPull?(value) },
                    onBookmarkCapture: { [weak self] value in _ = self?.emitBookmark(value) })
                (view as? ReflowTextView)?.readerBookmarkRecognizer = bookmarkGesture?.recognizer
            }
            bookmarkGesture?.observe(scroll: view)
            bookmarkGesture?.configure(enabled: (parent.onBookmark != nil || parent.onBookmarkCapture != nil) && parent.isReadingSurfaceActive)
        }
        @discardableResult private func emitBookmark(_ capture: ReaderBookmarkCapture) -> Bool {
            if let callback = parent.onBookmarkCapture { callback(capture); return true }
            guard capture.presentation == nil, let callback = parent.onBookmark else { return false }
            callback(capture.anchor); return true
        }
        func bookmarkCapture() -> ReaderBookmarkCapture? {
            guard !bookmarkBlocked, checkpointVisible(), let view else { return nil }
            let point = CGPoint(x: 1, y: max(0, view.contentOffset.y + max(0, parent.pageInsets.top) + 1 - view.textContainerInset.top))
            let index = view.layoutManager.characterIndex(for: point, in: view.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
            guard let span = spans.first(where: { NSMaxRange($0.range) > index }) ?? spans.last else { return nil }
            if var presentation = span.bookmarkPresentation, let length = span.presentationTextLength {
                presentation.utf16Offset = min(max(0, index - span.range.location), max(0, length - 1))
                let anchor = ReadingAnchor(chapterID: parent.session.chapter.id, passageID: span.passage.id)
                guard parent.session.verifiedBookmarkText(anchor: anchor, presentation: presentation) != nil else { return nil }
                return ReaderBookmarkCapture(anchor: anchor, presentation: presentation)
            }
            guard let anchor = parent.session.currentAnchor else { return nil }
            return ReaderBookmarkCapture(anchor: anchor)
        }
        private func reportBookmarkViewport() {
            guard parent.onBookmarkViewport != nil, currentVisiblePageGeometry() != nil, let view else { return }
            let viewport = (view as? ReflowTextView)?.visibleReadingRect ?? view.bounds.inset(by: parent.pageInsets)
            let reading = viewport.offsetBy(dx: -view.textContainerInset.left, dy: -view.textContainerInset.top)
            guard reading.width > 0, reading.height > 0 else { publishBookmarkViewport([]); return }
            let manager = view.layoutManager
            let glyphs = manager.glyphRange(forBoundingRect: reading, in: view.textContainer)
            let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            var ranges: [ReaderBookmarkVisibleRange] = []
            for span in spans where span.range.length > 0 {
                let overlap = NSIntersectionRange(span.range, characters)
                guard overlap.length > 0 else { continue }
                var start = ReadingAnchor(chapterID: parent.session.chapter.id, passageID: span.passage.id,
                    characterOffset: span.sourceOffsets.scalarOffset(forUTF16Offset: sourceOffset(in: span, displayedIndex: overlap.location)))
                var end = ReadingAnchor(chapterID: start.chapterID, passageID: start.passageID,
                    characterOffset: span.sourceOffsets.scalarOffset(forUTF16Offset: sourceOffset(in: span, displayedIndex: NSMaxRange(overlap) - 1)))
                if let image = renderedImageRect(in: span, view: view) {
                    let visible = image.intersection(reading)
                    guard !visible.isNull, !visible.isEmpty else { continue }
                    start.characterOffset = 0; end.characterOffset = 0
                    start.resourceY = Double(min(1, max(0, (visible.minY - image.minY) / image.height)))
                    end.resourceY = Double(min(1, max(0, (visible.maxY - image.minY) / image.height)))
                }
                if var presentation = span.bookmarkPresentation, let length = span.presentationTextLength {
                    let first = max(0, overlap.location - span.range.location)
                    guard first < length else { continue }
                    presentation.utf16Offset = first
                    let last = min(length - 1, NSMaxRange(overlap) - span.range.location - 1)
                    ranges.append(ReaderBookmarkVisibleRange(start: start, end: end, presentation: presentation, displayEndOffset: last))
                } else { ranges.append(ReaderBookmarkVisibleRange(start: start, end: end)) }
            }
            publishBookmarkViewport(ranges)
        }
        private func publishBookmarkViewport(_ ranges: [ReaderBookmarkVisibleRange]) {
            guard lastBookmarkViewport != ranges else { return }
            lastBookmarkViewport = ranges
            let owner = ObjectIdentifier(parent.session), navigation = parent.session.navigationID
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isInvalidated, ObjectIdentifier(self.parent.session) == owner,
                      self.parent.session.navigationID == navigation, self.lastBookmarkViewport == ranges else { return }
                self.parent.onBookmarkViewport?(ranges)
            }
        }
        func configureNavigation(_ view: UITextView) {
            guard !isInvalidated else { return }
            let paged = parent.session.state.preferences.navigationMode == .paged
            configurePageGesture(view)
            pageTurn?.validateContext()
            bookmarkGesture?.configure(enabled: (parent.onBookmark != nil || parent.onBookmarkCapture != nil) && parent.isReadingSurfaceActive)
            pageTurn?.isEnabled = paged && parent.session.state.preferences.pageInput.allowsSwipe
            // Preserve UITextView's selection/editing recognizers and native
            // autoscroll. Only ordinary content-drag navigation changes mode.
            view.panGestureRecognizer.isEnabled = !paged
            if let reflow = view as? ReflowTextView {
                reflow.onPageScroll = paged ? { [weak self] direction in self?.turnPage(direction) ?? false } : nil
                reflow.pagedReadingInsets = paged ? UIEdgeInsets(top: max(0, parent.pageInsets.top), left: 0, bottom: parent.pageInsets.bottom, right: 0) : nil
            }
            view.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: paged ? L("下一页") : L("下一屏")) { [weak self] _ in self?.turnPage(.next) ?? false },
                UIAccessibilityCustomAction(name: paged ? L("上一页") : L("上一屏")) { [weak self] _ in self?.turnPage(.previous) ?? false }
            ]
            if paged {
                refreshPagination()
                reportPagePosition()
            } else {
                setPaginationBottomAllowance(nil)
                pagination = nil; paginationKey = nil; lastReportedPage = nil
            }
            if parent.onBookmark != nil || parent.onBookmarkCapture != nil {
                var actions = view.accessibilityCustomActions ?? []
                actions.append(UIAccessibilityCustomAction(name: L("添加当前位置书签")) { [weak self] _ in
                    guard let self, let capture = self.bookmarkCapture() else { return false }
                    return self.emitBookmark(capture)
                })
                view.accessibilityCustomActions = actions
            }
        }
        private var dragPageDirection: ReaderPageDirection?
        func cancelHeldPageDrag() {
            let held = dragPageDirection != nil
            dragPageDirection = nil; pageTurn?.cancel()
            if held { pageCurl.cancel() }
        }
        func configurePageGesture(_ view: UITextView) {
            guard pageTurn == nil else { return }
            let handler = ReaderPageTurnGestureHandler(view: view, blocked: { [weak self, weak view] in
                guard let self else { return true }
                return self.isInvalidated || (view?.selectedRange.length ?? 0) > 0 || self.restoring
                    || !self.parent.isReadingSurfaceActive || self.parent.session.packageVerificationError != nil
                    || self.aiPullGesture?.ownsTouch == true
            }, onTurn: { [weak self] direction in _ = self?.turnPage(direction) })
            handler.onBegin = { [weak self] in self?.beginPageDrag($0) ?? false }
            handler.onChange = { [weak self] in self?.pageCurl.updateInteractive(translation: $0) }
            handler.onEnd = { [weak self] in self?.endPageDrag(commit: $0) }
            handler.context = { [weak self, weak view] in
                guard let self, let view else { return nil }
                return ReaderTapContext(owner: ObjectIdentifier(self.parent.session), navigation: self.parent.session.navigationID,
                    preferences: self.parent.session.state.preferences, size: view.bounds.size)
            }
            pageTurn = handler
            (view as? ReflowTextView)?.readerPageRecognizer = handler.recognizer
        }
        private func beginPageDrag(_ direction: ReaderPageDirection) -> Bool {
            guard !isInvalidated, !restoring, !pageCurl.isActive, pendingPageTransition == nil,
                  let view, parent.isReadingSurfaceActive, view.selectedRange.length == 0,
                  parent.session.state.preferences.navigationMode == .paged,
                  parent.session.state.preferences.pageAnimation != .none, !UIAccessibility.isReduceMotionEnabled,
                  let destination = pagePreview(direction) else { return false }
            cancelPendingCapture()
            guard pageCurl.beginInteractive(over: view, direction: direction, destination: destination, paper: pagePaper) else { return false }
            dragPageDirection = direction
            invalidateVisiblePage()
            return true
        }
        private func endPageDrag(commit: Bool) {
            guard let direction = dragPageDirection, pageCurl.isInteractive else { dragPageDirection = nil; return }
            dragPageDirection = nil
            if commit, turnPage(direction, fromDrag: true) { return }
            pageCurl.returnInteractive { [weak self] in
                self?.reportVisiblePage(); self?.drainQueuedPage(); self?.flushDeferredContentIfIdle()
            }
        }
        private func pagePreview(_ direction: ReaderPageDirection) -> UIView? {
            guard let view else { return nil }
            refreshPagination()
            guard let pagination else { return nil }
            let preview = ReflowTextView()
            preview.frame = CGRect(origin: .zero, size: view.bounds.size)
            preview.isEditable = false; preview.isSelectable = false
            preview.contentInsetAdjustmentBehavior = .never
            preview.textContainer.lineFragmentPadding = view.textContainer.lineFragmentPadding
            preview.textContainerInset = view.textContainerInset
            preview.font = view.font
            preview.backgroundColor = pagePaper
            preview.overrideUserInterfaceStyle = view.traitCollection.userInterfaceStyle
            preview.traitOverrides.preferredContentSizeCategory = view.traitCollection.preferredContentSizeCategory
            preview.pagedReadingInsets = (view as? ReflowTextView)?.pagedReadingInsets
            if let offset = pagination.destination(direction, from: view.contentOffset.y) {
                preview.attributedText = view.attributedText
                preview.contentInset = view.contentInset
                preview.layoutManager.ensureLayout(for: preview.textContainer); preview.layoutIfNeeded()
                preview.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                return ReaderPageCurlTransition.renderedPage(preview, paper: pagePaper)
            }
            let session = parent.session
            guard !session.packageVerificationPending, session.packageVerificationError == nil else { return nil }
            let windowAnchor = windowDestination(direction)
            let chapter = windowAnchor == nil ? session.chapterIndex + (direction == .next ? 1 : -1) : session.chapterIndex
            guard session.book.chapters.indices.contains(chapter) else { return nil }
            let passages = session.book.chapters[chapter].passages
            guard let passage = direction == .next ? passages.first : passages.last else { return nil }
            var state = session.state
            state.anchor = windowAnchor ?? ReadingAnchor(chapterID: session.book.chapters[chapter].id, passageID: passage.id,
                characterOffset: direction == .previous ? max(0, passage.text.unicodeScalars.count - 1) : 0)
            let local = ReaderSession(book: session.book, state: state, original: session.original, directory: session.directory, library: ReaderPagePreviewStore())
            local.updateTranslations(session.translations)
            local.setPublicCatalogPresentation(session.publicCatalogPresentation)
            let parent = TextReadingView(session: local, pageInsets: self.parent.pageInsets, onNote: { _ in }, onSource: { _ in }, onWake: { _ in }, onReadingScroll: {})
            let renderer = parent.makeCoordinator(); renderer.view = preview
            renderer.displayOwner = ObjectIdentifier(local); renderer.displayLanguage = local.translationSettings.targetLanguage
            renderer.revealedSources = revealedSources; renderer.viewedTranslations = viewedTranslations
            renderer.nextWindowEndsAtAnchor = windowAnchor != nil && direction == .previous
            renderer.updateContent(preview)
            // Use exactly the live reader's anchor restoration, including the
            // context preceding a bounded text window and Markdown offsets.
            renderer.restore(state.anchor, immediately: true)
            if direction == .previous, let offset = renderer.pagination?.origins.last {
                preview.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            }
            let image = ReaderPageCurlTransition.renderedPage(preview, paper: pagePaper)
            renderer.invalidate()
            return image
        }
        private func refreshPagination() {
            // Restoration needs the new last line-aligned origin and its scroll
            // allowance before positioning the saved source glyph.
            guard let view, parent.session.state.preferences.navigationMode == .paged else { return }
            let key = "\(ObjectIdentifier(parent.session))-\(signature)-\(view.bounds.size)-\(view.textContainerInset)-\(parent.pageInsets)"
            guard key != paginationKey else { return }
            paginationKey = key
            paginationBuildCount += 1
            pagination = ReaderTextPagination(textView: view, readingTop: max(0, parent.pageInsets.top), bottomInset: parent.pageInsets.bottom)
            setPaginationBottomAllowance(pagination?.origins.last)
        }
        private var paginationBottomAllowance: CGFloat = 0
        private func setPaginationBottomAllowance(_ lastOrigin: CGFloat?) {
            guard let view else { return }
            let minimum = -view.adjustedContentInset.top
            let naturalMaximum = max(minimum, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom - paginationBottomAllowance)
            let allowance = lastOrigin.map { max(0, $0 - naturalMaximum) } ?? 0
            guard allowance != paginationBottomAllowance else { return }
            let offset = view.contentOffset, wasRestoring = restoring
            restoring = true; defer { restoring = wasRestoring }
            let change = allowance - paginationBottomAllowance
            paginationBottomAllowance = allowance
            view.contentInset.bottom += change
            // Changing insets must not record UIKit's intermediate adjustment as
            // new reading progress. Returning to scrolling clamps naturally; the
            // same saved source remains visible within the continuous viewport.
            view.setContentOffset(CGPoint(x: offset.x, y: min(max(minimum, offset.y), naturalMaximum + allowance)), animated: false)
        }
        private func reportPagePosition() {
            reportVisiblePage()
            guard !restoring, let view, parent.session.state.preferences.navigationMode == .paged else { return }
            refreshPagination()
            guard let pagination else { return }
            let position = ReaderPagePosition(index: pagination.index(at: view.contentOffset.y), count: pagination.origins.count, chapterIndex: parent.session.chapterIndex, isChapterComplete: textWindow?.isComplete ?? true)
            guard position != lastReportedPage else { return }
            lastReportedPage = position
            let navigation = navigationID, generation = restorationGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isInvalidated, self.navigationID == navigation, self.restorationGeneration == generation,
                      self.lastReportedPage == position, self.parent.session.state.preferences.navigationMode == .paged else { return }
                self.parent.onPageChange?(position)
            }
        }
        func consumePageRequest() {
            guard !isInvalidated else { return }
            guard let request = parent.pageRequest else { return }
            if request.origin == .user && restoring && request.expectedNavigationID == parent.session.navigationID { return }
            guard consumedPageRequests.insert(request.id).inserted else { return }
            if request.origin == .user {
                VideoAcceptanceFixture.traceReaderNavigation("paragraph turn received restoring=\(restoring) length=\(view?.selectedRange.length ?? -1)")
            }
            guard request.expectedNavigationID == parent.session.navigationID,
                  navigationID == parent.session.navigationID, !restoring,
                  let view, view.bounds.width > 0, view.bounds.height > 0 else {
                respond(to: request, with: .notReady); return
            }
            guard pendingPageRequest == nil, !pageCurl.isActive,
                  view.selectedRange.length == 0, paragraphSelection?.isTouchActive != true,
                  parent.session.state.preferences.navigationMode == .paged else {
                respond(to: request, with: .blocked); return
            }
            pendingPageRequest = request
            let generation = restorationGeneration, navigation = navigationID, owner = ObjectIdentifier(parent.session)
            let source = signature, size = view.bounds.size, insets = parent.pageInsets
            // updateUIView is inside SwiftUI's rendering transaction. Native
            // snapshotView(afterScreenUpdates: true) must run after that call
            // returns, otherwise it can wait on the transaction it is blocking.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, !self.isInvalidated, self.pendingPageRequest?.id == request.id else { return }
                guard let view, self.view === view, self.parent.pageRequest?.id == request.id,
                      ObjectIdentifier(self.parent.session) == owner,
                      self.navigationID == navigation, self.parent.session.navigationID == navigation,
                      self.restorationGeneration == generation, self.signature == source,
                      view.bounds.size == size, self.parent.pageInsets == insets else {
                    self.finishPageRequest(.notReady); return
                }
                guard !self.restoring, !self.pageCurl.isActive, view.selectedRange.length == 0,
                      self.paragraphSelection?.isTouchActive != true,
                      self.parent.session.state.preferences.navigationMode == .paged else {
                    self.finishPageRequest(.blocked); return
                }
                if !self.turnPage(request.direction, origin: request.origin) { self.finishPageRequest(.end) }
            }
        }
        private func respond(to request: ReaderPageRequest, with outcome: ReaderPageRequestOutcome) {
            guard !isInvalidated else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isInvalidated else { return }
                self.parent.onPageRequestResult?(request.id, outcome)
            }
        }
        private func finishPageRequest(_ outcome: ReaderPageRequestOutcome) {
            guard let request = pendingPageRequest else { return }
            pendingPageRequest = nil; respond(to: request, with: outcome)
        }
        private func cancelPageTransition(_ outcome: ReaderPageRequestOutcome) {
            dragPageDirection = nil; pageTurn?.cancel()
            pendingPageTransition = nil; cancelQueuedUserTurns(); restorationCover = false; deferredContentUpdate = false
            finishPageRequest(outcome); pageCurl.cancel()
        }
        private var queueGeneration = 0
        private var drainingQueuedPage = false
        private var queuedPages: [(direction: ReaderPageDirection, owner: ObjectIdentifier, navigation: UUID)] = []
        var blocksEdgeTaps: Bool {
            isInvalidated || !parent.isReadingSurfaceActive || (restoring && !pendingTransitionIsCurrent)
        }
        func clearSelection() {
            edgeTap?.cancelPending(); paragraphSelection?.cancel()
            paragraphMenu?.invalidate(); paragraphMenu = nil
            view?.selectedRange = NSRange(location: 0, length: 0)
            view?.resignFirstResponder()
            parent.session.clearTransientSelection(); parent.onSelectionChange?(nil, false)
        }
        private func readerURL(_ action: String, passageID: String) -> URL? {
            var components = URLComponents(); components.scheme = "leafhour-reader"; components.host = action; components.path = "/" + passageID
            return components.url
        }
        func toggleSource(passageID: String) {
            guard !isInvalidated, parent.session.state.preferences.viewMode == .translation,
                  parent.session.chapter.passages.contains(where: { $0.id == passageID }) else { return }
            clearSelection()
            if !revealedSources.insert(passageID).inserted { revealedSources.remove(passageID) }
            if let view { updateContent(view) }
        }
        func openTranslation(for passage: Passage) {
            guard !isInvalidated, let action = parent.onTranslate else { return }
            viewedTranslations.insert(passage.id)
            let quote = SelectedQuote(anchor: ReadingAnchor(chapterID: parent.session.chapter.id, passageID: passage.id), text: passage.text)
            clearSelection(); updateTranslationMarkers(); action(quote)
        }
        func textView(_ textView: UITextView, shouldInteractWith url: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
            guard url.scheme == "leafhour-reader" else { return true }
            guard !isInvalidated, parent.isReadingSurfaceActive, characterRange.location < textView.attributedText.length,
                  (textView.attributedText.attribute(.link, at: characterRange.location, effectiveRange: nil) as? URL) == url,
                  let passage = parent.session.chapter.passages.first(where: { $0.id == String(url.path.dropFirst()) }) else { return false }
            if url.host == "source" { toggleSource(passageID: passage.id) }
            else if url.host == "translation" { openTranslation(for: passage) }
            return false
        }
        func updateTranslationMarkers() {
            guard !isInvalidated, let view else { return }
            var visible = Set<String>()
            if parent.session.state.preferences.viewMode == .source, !restoring {
                let body = (view as? ReflowTextView)?.visibleReadingRect ?? view.bounds.inset(by: parent.pageInsets)
                for span in spans where viewedTranslations.contains(span.passage.id) && !span.isTranslation && span.range.length > 0 {
                    guard parent.session.translations[span.passage.id]?.text(parent.session.state.preferences.translationVariant) != nil else { continue }
                    let glyph = view.layoutManager.glyphRange(forCharacterRange: NSRange(location: span.range.location, length: 1), actualCharacterRange: nil)
                    let line = view.layoutManager.boundingRect(forGlyphRange: glyph, in: view.textContainer).offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top)
                    guard body.intersects(line) else { continue }
                    visible.insert(span.passage.id)
                    let button = translationMarkers[span.passage.id] ?? UIButton(type: .system)
                    if button.superview == nil {
                        button.setTitle(L("译"), for: .normal); button.titleLabel?.font = .systemFont(ofSize: 11, weight: .medium)
                        button.accessibilityLabel = L("查看这段译文"); button.accessibilityIdentifier = "reader-translation-mark-" + span.passage.id
                        button.addAction(UIAction { [weak self] _ in self?.openTranslation(for: span.passage) }, for: .touchUpInside)
                        view.addSubview(button); translationMarkers[span.passage.id] = button
                    }
                    let columnRight = view.bounds.maxX - view.textContainerInset.right
                    let badgeWidth: CGFloat = min(44, max(22, view.textContainerInset.right))
                    button.frame = CGRect(x: min(columnRight, view.bounds.maxX - badgeWidth), y: max(body.minY, line.midY - 22), width: badgeWidth, height: 44)
                }
            }
            for id in Array(translationMarkers.keys) where !visible.contains(id) { translationMarkers.removeValue(forKey: id)?.removeFromSuperview() }
        }
        func updateTranslationFeedback() {
            guard !isInvalidated, let view else { return }
            let body = (view as? ReflowTextView)?.visibleReadingRect ?? view.bounds.inset(by: parent.pageInsets)
            let targets = !restoring && parent.session.state.preferences.viewMode != .source ? parent.translatingPassageIDs : []
            var shown = Set<String>()
            if !targets.isEmpty {
                for span in spans where targets.contains(span.passage.id) && !span.isTranslation && span.range.length > 0 {
                    guard let rect = feedbackRect(span, view: view, body: body) else { continue }
                    shown.insert(span.passage.id)
                    let rail = translationRails[span.passage.id] ?? makeTranslationRail(in: view)
                    rail.frame = CGRect(x: view.textContainerInset.left - 9, y: rect.minY + 2, width: 2, height: max(1, rect.height - 4))
                    translationRails[span.passage.id] = rail
                }
            }
            for id in Array(translationRails.keys) where !shown.contains(id) {
                translationRails.removeValue(forKey: id)?.removeFromSuperview()
            }
            guard !restoring else { return }
            animatedTranslations.formIntersection(parent.revealedTranslationIDs)
            let arriving = parent.revealedTranslationIDs.subtracting(animatedTranslations)
            guard !arriving.isEmpty else { return }
            animatedTranslations.formUnion(arriving)
            guard !UIAccessibility.isReduceMotionEnabled, view.selectedRange.length == 0 else { return }
            for span in spans where span.isTranslation && arriving.contains(span.passage.id) && span.range.length > 0 {
                guard let rect = feedbackRect(span, view: view, body: body) else { continue }
                let veil = UIView(frame: rect)
                veil.backgroundColor = pagePaper; veil.alpha = 0.86
                veil.isUserInteractionEnabled = false; veil.accessibilityElementsHidden = true
                view.addSubview(veil)
                UIView.animate(withDuration: 0.22, animations: { veil.alpha = 0 }) { _ in veil.removeFromSuperview() }
            }
        }
        private func feedbackRect(_ span: Span, view: UITextView, body: CGRect) -> CGRect? {
            guard NSMaxRange(span.range) <= view.attributedText.length else { return nil }
            let glyphs = view.layoutManager.glyphRange(forCharacterRange: span.range, actualCharacterRange: nil)
            let rect = view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
                .offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top).intersection(body)
            return rect.isNull || rect.isEmpty ? nil : rect
        }
        private func makeTranslationRail(in view: UITextView) -> UIView {
            let rail = UIView()
            rail.backgroundColor = UIColor(Color.leafInk); rail.alpha = 0.58; rail.layer.cornerRadius = 1
            rail.isUserInteractionEnabled = false; rail.accessibilityElementsHidden = true
            view.addSubview(rail)
            return rail
        }
        func touchActivity(_ active: Bool) {
            edgeTap?.touchActivity(active)
            if !active { DispatchQueue.main.async { [weak self] in self?.drainQueuedPage() } }
            guard !isInvalidated else { return }
            if active, pendingPageRequest?.origin == .automatic { queuedPages = []; cancelPageTransition(.blocked) }
            parent.onTouchActivity?(active)
        }
        fileprivate func wake(_ edge: ReaderChrome) {
            guard !isInvalidated else { return }
            parent.onWake(edge)
        }
        private var pagePaper: UIColor {
            return parent.session.state.preferences.paperColor
        }
        private func animatePage(from snapshot: UIView?, direction: ReaderPageDirection) {
            guard let view else { finishPageRequest(.notReady); return }
            let generation = restorationGeneration, navigation = navigationID, owner = indexedSessionID
            pageCurl.animate(from: snapshot, over: view, direction: direction, paper: pagePaper, style: parent.session.state.preferences.navigationMode == .scroll ? .none : parent.session.state.preferences.pageAnimation) { [weak self] completed in
                guard let self, !self.isInvalidated else { return }
                guard completed, self.restorationGeneration == generation, self.navigationID == navigation,
                      self.parent.session.navigationID == navigation, self.indexedSessionID == owner,
                      owner == ObjectIdentifier(self.parent.session), !self.restoring else {
                    self.finishPageRequest(.notReady); return
                }
                self.finishPageRequest(.settled(navigationID: self.parent.session.navigationID))
                self.reportVisiblePage()
                if !self.queuedPages.isEmpty { self.drainQueuedPage() }
                else { self.flushDeferredContentIfIdle() }
            }
        }
        private func flushDeferredContentIfIdle() {
            guard deferredContentUpdate, queuedPages.isEmpty, !isInvalidated, !restoring,
                  !pageCurl.isActive, let view, view.selectedRange.length == 0 else { return }
            deferredContentUpdate = false; updateContent(view)
        }
        private func drainQueuedPage() {
            guard !queuedPages.isEmpty, !drainingQueuedPage, !restoring, !pageCurl.isActive,
                  !pendingTransitionIsCurrent, paragraphSelection?.isTouchActive != true else { return }
            let queued = queuedPages.removeFirst(), generation = queueGeneration
            drainingQueuedPage = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.queueGeneration == generation else { return }
                self.drainingQueuedPage = false
                guard !self.isInvalidated, self.parent.isReadingSurfaceActive,
                      queued.owner == ObjectIdentifier(self.parent.session), queued.navigation == self.parent.session.navigationID,
                      self.view?.selectedRange.length == 0 else {
                    self.cancelQueuedUserTurns(); return
                }
                if self.paragraphSelection?.isTouchActive == true {
                    self.queuedPages.insert(queued, at: 0); return
                }
                if !self.turnPage(queued.direction, fromQueue: true) {
                    self.drainQueuedPage()
                    self.flushDeferredContentIfIdle()
                }
            }
        }
        private func rebaseQueuedNavigation(from previous: UUID) {
            let owner = ObjectIdentifier(parent.session), next = parent.session.navigationID
            for index in queuedPages.indices where queuedPages[index].owner == owner && queuedPages[index].navigation == previous {
                queuedPages[index].navigation = next
            }
            edgeTap?.rebaseNavigation(from: previous, to: next, owner: owner)
        }
        fileprivate func cancelQueuedUserTurns() { queuedPages = []; queueGeneration += 1; drainingQueuedPage = false }
        private func windowDestination(_ direction: ReaderPageDirection) -> ReadingAnchor? {
            guard let window = textWindow else { return nil }
            let proposed = direction == .next ? window.nextAnchor : window.previousAnchor
            guard let proposed, parent.session.state.preferences.viewMode != .source,
                  let edge = direction == .next ? window.slices.last : window.slices.first,
                  proposed.passageID == edge.original.id,
                  spans.contains(where: { $0.passage.id == edge.original.id && $0.isTranslation }) else { return proposed }
            // The displayed translated paragraph is already complete. Advancing a
            // source-only sub-window would repeat that same complete translation.
            let index = edge.index + (direction == .next ? 1 : -1)
            guard parent.session.chapter.passages.indices.contains(index) else { return nil }
            let passage = parent.session.chapter.passages[index]
            return ReadingAnchor(chapterID: parent.session.chapter.id, passageID: passage.id,
                characterOffset: direction == .previous ? max(0, passage.text.unicodeScalars.count - 1) : 0)
        }
        @discardableResult func turnPage(_ direction: ReaderPageDirection, origin: ReaderPageTurnOrigin = .user, fromQueue: Bool = false, fromDrag: Bool = false) -> Bool {
            guard parent.isReadingSurfaceActive else { return false }
            if origin == .user, !fromQueue, !fromDrag, !isInvalidated,
               (pageCurl.isActive || pendingTransitionIsCurrent || drainingQueuedPage || !queuedPages.isEmpty),
               let view, view.selectedRange.length == 0 {
                queuedPages.append((direction, ObjectIdentifier(parent.session), parent.session.navigationID))
                drainQueuedPage(); return true
            }
            guard !isInvalidated, let view, !restoring, (!pageCurl.isActive || (fromDrag && pageCurl.isInteractive)), view.selectedRange.length == 0 else { return false }
            if parent.session.state.preferences.navigationMode == .scroll {
                guard origin == .user else { return false }
                view.layoutManager.ensureLayout(for: view.textContainer)
                let minimum = -view.adjustedContentInset.top
                let maximum = max(minimum, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
                let line = view.font?.lineHeight ?? 24
                let height = max(line, view.bounds.height - parent.pageInsets.top - parent.pageInsets.bottom - line)
                let target = min(maximum, max(minimum, view.contentOffset.y + (direction == .next ? height : -height)))
                if abs(target - view.contentOffset.y) > 0.5 {
                    parent.onReadingScroll()
                    view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                    capture(); continueScrollingWindow(); drainQueuedPage(); return true
                }
            } else {
            refreshPagination()
            guard let pagination else { return false }
            if let offset = pagination.destination(direction, from: view.contentOffset.y) {
                guard abs(offset - view.contentOffset.y) > 0.5 else { return false }
                let before = fromDrag || parent.session.state.preferences.pageAnimation == .none || UIAccessibility.isReduceMotionEnabled ? nil : pageCurl.snapshot(from: view)
                if !fromDrag { pageCurl.protect(before, over: view, paper: pagePaper) }
                restorationGeneration += 1; cancelPendingCapture()
                if origin == .user { parent.onReadingScroll() }
                view.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                capture(); reportPagePosition()
                animatePage(from: before, direction: direction)
                return true
            }
            }
            let windowAnchor = windowDestination(direction)
            if let windowAnchor {
                if origin == .user { parent.onReadingScroll() }
                let snapshot = fromDrag ? nil : pageCurl.snapshot(from: view)
                if !fromDrag { pageCurl.protect(snapshot, over: view, paper: pagePaper) }
                nextWindowEndsAtAnchor = direction == .previous
                let previousNavigation = parent.session.navigationID
                parent.session.go(to: parent.session.chapterIndex, anchor: windowAnchor)
                rebaseQueuedNavigation(from: previousNavigation)
                pendingPageTransition = PendingPageTransition(direction: direction, snapshot: snapshot, navigation: parent.session.navigationID,
                    owner: ObjectIdentifier(parent.session), chapterID: parent.session.chapter.id, preferences: parent.session.state.preferences,
                    size: view.bounds.size, insets: parent.pageInsets)
                updateContent(view)
                return true
            }
            let session = parent.session, chapter = session.chapterIndex + (direction == .next ? 1 : -1)
            guard session.book.chapters.indices.contains(chapter) else { return false }
            if origin == .user { parent.onReadingScroll() }
            let snapshot = fromDrag ? nil : pageCurl.snapshot(from: view)
            if !fromDrag { pageCurl.protect(snapshot, over: view, paper: pagePaper) }
            var anchor: ReadingAnchor?
            if direction == .previous, let passage = session.book.chapters[chapter].passages.last {
                anchor = ReadingAnchor(chapterID: session.book.chapters[chapter].id, passageID: passage.id, characterOffset: max(0, passage.text.unicodeScalars.count - 1))
            }
            let previousNavigation = session.navigationID
            session.go(to: chapter, anchor: anchor)
            rebaseQueuedNavigation(from: previousNavigation)
            pendingPageTransition = PendingPageTransition(direction: direction, snapshot: snapshot, navigation: session.navigationID,
                owner: ObjectIdentifier(session), chapterID: session.chapter.id, preferences: session.state.preferences,
                size: view.bounds.size, insets: parent.pageInsets)
            updateContent(view)
            return true
        }
        func restore(_ anchor: ReadingAnchor?, translatedViewport: TranslatedViewport? = nil, persistCheckpoint: Bool = false, immediately: Bool = false) {
            guard !isInvalidated, let view else { return }
            restoring = true; cancelPendingCapture(); restorationGeneration += 1
            let generation = restorationGeneration, chapter = renderedChapterID, navigation = navigationID
            if pendingTransitionIsCurrent { pendingPageTransition?.restorationGeneration = generation }
            else if pendingPageTransition != nil { cancelPageTransition(.notReady) }
            let owner = indexedSessionID, chapterIndex = indexedChapterIndex
            let apply: @MainActor () -> Void = { [weak self, weak view] in
                guard let self, !self.isInvalidated, let view, self.view === view, self.restorationGeneration == generation,
                      self.indexedSessionID == owner, owner == ObjectIdentifier(self.parent.session),
                      self.indexedChapterIndex == chapterIndex, chapterIndex == self.parent.session.chapterIndex,
                      self.renderedChapterID == chapter, self.parent.session.chapter.id == chapter,
                      self.navigationID == navigation, self.parent.session.navigationID == navigation else { return }
                view.layoutManager.ensureLayout(for: view.textContainer)
                self.refreshPagination()
                let requested = self.parent.session.bookmarkNavigation
                if let requested, requested.navigationID == navigation,
                   self.parent.session.verifiedBookmarkText(anchor: requested.anchor, presentation: requested.presentation) == nil {
                    self.parent.session.rejectBookmarkNavigation(requested)
                    self.restoring = false; view.alpha = 1; return
                }
                let positionAnchor = anchor ?? translatedViewport.map { ReadingAnchor(chapterID: self.parent.session.chapter.id, passageID: $0.passageID) }
                let translatedSpan = translatedViewport.flatMap { viewport in
                    self.spans.first { span in span.isTranslation && span.passage.id == viewport.passageID
                        && NSMaxRange(span.range) <= view.attributedText.length
                        && (viewport.bookmarkPresentation.map { $0.snapshotKey == span.bookmarkPresentation?.snapshotKey } ?? ((view.attributedText.string as NSString).substring(with: span.range) == viewport.text)) }
                }
                if translatedViewport?.bookmarkPresentation != nil, translatedSpan == nil {
                    if let requested, requested.navigationID == navigation { self.parent.session.rejectBookmarkNavigation(requested) }
                    self.restoring = false; view.alpha = 1; return
                }
                if let anchor = positionAnchor, anchor.chapterID == chapter, view.attributedText.length > 0,
                   let span = translatedSpan
                    ?? (anchor.hasReadingLocator && anchor.layer != nil && anchor.layer != "original" ? self.spans.first(where: { $0.passage.id == anchor.passageID && $0.isTranslation }) : nil)
                    ?? self.spans.first(where: { $0.passage.id == anchor.passageID && !$0.isTranslation })
                    ?? self.spans.first(where: { $0.passage.id == anchor.passageID }) {
                    let offset = span.sourceOffsets.utf16Offset(forScalarOffset: anchor.characterOffset)
                    let displayedOffset: Int
                    if let source = span.sourceRange, let markdown = self.markdown { displayedOffset = self.markdownDisplayPrefix + markdown.document.displayedUTF16Offset(forSourceUTF16Offset: source.location + offset) }
                    else if span.isTranslation {
                        if let positioned = translationDisplayedOffset(for: anchor, span: span) {
                            displayedOffset = positioned
                        } else {
                            // Legacy translation anchors retain their paragraph fallback;
                            // Locator v2 validates its fingerprint/context above.
                            displayedOffset = span.range.location + (translatedSpan == nil ? 0 : min(translatedViewport?.offset ?? 0, max(0, span.range.length - 1)))
                        }
                    } else { displayedOffset = span.range.location + max(0, offset - span.sourceUTF16Start) }
                    let position = min(max(0, view.attributedText.length - 1), displayedOffset)
                    let glyph = view.layoutManager.glyphRange(forCharacterRange: NSRange(location: position, length: 1), actualCharacterRange: nil)
                    let rect = view.layoutManager.boundingRect(forGlyphRange: glyph, in: view.textContainer)
                    let readingTop = max(0, self.parent.pageInsets.top)
                    let sourceY: CGFloat
                    if let resourceY = anchor.resourceY, resourceY.isFinite, (0...1).contains(resourceY), anchor.pageY == nil,
                       let image = self.renderedImageRect(in: span, view: view) {
                        sourceY = image.minY + CGFloat(resourceY) * image.height
                    } else { sourceY = rect.minY }
                    let y = max(-view.adjustedContentInset.top, sourceY + view.textContainerInset.top - readingTop)
                    let maximum: CGFloat
                    if self.parent.session.state.preferences.navigationMode == .paged {
                        // A saved source line can lie after the last origin of a
                        // newly sized page grid. Keep that real line at the top
                        // instead of moving reading progress back to the grid.
                        maximum = max(self.pagination?.origins.last ?? -view.adjustedContentInset.top, y)
                        self.setPaginationBottomAllowance(maximum)
                    } else {
                        maximum = max(-view.adjustedContentInset.top, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
                    }
                    view.setContentOffset(CGPoint(x: 0, y: min(y, maximum)), animated: false)
                } else { view.setContentOffset(.zero, animated: false) }
                self.restoring = false; self.pendingTranslatedViewport = nil
                if requested?.navigationID == self.parent.session.navigationID { self.parent.session.completeBookmarkNavigation(navigationID: self.parent.session.navigationID) }
                view.alpha = 1
                if let pending = self.pendingPageTransition, pending.restorationGeneration == generation, self.pendingTransitionIsCurrent {
                    self.pendingPageTransition = nil
                    if pending.direction == .previous {
                        let bottom = self.parent.session.state.preferences.navigationMode == .paged
                            ? (self.pagination?.origins.last ?? -view.adjustedContentInset.top)
                            : max(-view.adjustedContentInset.top, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
                        view.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                    }
                    self.capture()
                    self.animatePage(from: pending.snapshot, direction: pending.direction)
                }
                if self.restorationCover {
                    self.restorationCover = false; self.pageCurl.cancel()
                }
                self.updateTranslationFeedback()
                self.configureNavigation(view)
                self.updateSpeech(view)
                self.reportReadingPosition(in: view)
                self.reportVisiblePage()
                self.updateTranslationMarkers()
                self.consumePageRequest()
                if persistCheckpoint { self.schedulePersistence() }
                self.flushDeferredContentIfIdle()
            }
            if immediately { apply() } else { DispatchQueue.main.async(execute: apply) }
        }
        func canAppendParagraph(at character: Int) -> Bool {
            guard parent.onToggleParagraph != nil, let view,
                  let paragraph = paragraphRange(containing: view.selectedRange),
                  paragraph == view.selectedRange else { return false }
            return !NSLocationInRange(character, paragraph)
        }

        func toggleParagraph(at point: CGPoint) -> Bool {
            guard let view, parent.isReadingSurfaceActive, let toggle = parent.onToggleParagraph,
                  navigationID == parent.session.navigationID, indexedSessionID == ObjectIdentifier(parent.session),
                  renderedChapterID == parent.session.chapter.id,
                  !((view as? ReflowTextView)?.isReaderSelectionHandle(at: point) ?? false),
                  !ReaderEdgeTapHandler.isLink(at: point, in: view),
                  let character = paragraphCharacter(at: point),
                  parent.paragraphBatch != nil || canAppendParagraph(at: character),
                  let range = paragraphRange(containing: NSRange(location: character, length: 1)),
                  let quote = selectedQuote(in: view, range: range) else { return false }
            let seed = parent.paragraphBatch == nil ? selectedQuote(in: view, range: view.selectedRange) : nil
            if view.selectedRange.length > 0 { clearSelection() }
            toggle(quote, seed)
            return true
        }

        func updateParagraphHighlights(in textView: UITextView) {
            guard let manager = textView.layoutManager as? ReaderPageLayoutManager else { return }
            let selected = parent.paragraphBatch?.quotes.filter { $0.anchor.chapterID == parent.session.chapter.id } ?? []
            let selectedIDs = Set(selected.map(\.anchor.passageID))
            manager.isFeedArrival = false
            manager.paragraphHighlightRanges = spans.compactMap { span in
                guard selectedIDs.contains(span.passage.id),
                      let range = paragraphRange(containing: NSRange(location: span.range.location, length: 1)),
                      let visible = selectedQuote(in: textView, range: range),
                      selected.contains(visible) else { return nil }
                return range
            }
            if parent.paragraphBatch == nil, textView.selectedRange.length == 0,
               let anchor = parent.feedEmphasis, anchor.chapterID == parent.session.chapter.id,
               let span = spans.first(where: { !$0.isTranslation && $0.passage.id == anchor.passageID }) {
                manager.isFeedArrival = true
                manager.paragraphHighlightRanges = [span.range]
            }
            if UIAccessibility.isVoiceOverRunning { refreshParagraphAccessibility(in: textView) }
            let selectable = parent.paragraphBatch == nil
            let needsClear = !selectable && (textView.selectedRange.length > 0 || textView.isFirstResponder)
            guard textView.isSelectable != selectable || needsClear else { return }
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, !self.isInvalidated, let textView, self.view === textView,
                      (self.parent.paragraphBatch == nil) == selectable else { return }
                if !selectable && (textView.selectedRange.length > 0 || textView.isFirstResponder) { self.clearSelection() }
                textView.isSelectable = selectable
            }
        }

        private var paragraphAccessibility: [UIAccessibilityCustomAction] = []
        private func refreshParagraphAccessibility(in textView: UITextView) {
            let existing = (textView.accessibilityCustomActions ?? []).filter { action in
                !paragraphAccessibility.contains { $0 === action }
            }
            paragraphAccessibility = []
            guard parent.isReadingSurfaceActive, let toggle = parent.onToggleParagraph,
                  !restoring, !spans.isEmpty, navigationID == parent.session.navigationID,
                  renderedChapterID == parent.session.chapter.id else {
                textView.accessibilityCustomActions = existing
                return
            }
            let body = ((textView as? ReflowTextView)?.visibleReadingRect ?? textView.bounds)
                .offsetBy(dx: -textView.textContainerInset.left, dy: -textView.textContainerInset.top)
            let manager = textView.layoutManager
            let visible = manager.characterRange(forGlyphRange: manager.glyphRange(forBoundingRect: body, in: textView.textContainer),
                                                actualGlyphRange: nil)
            let navigation = parent.session.navigationID
            paragraphAccessibility = spans.compactMap { span in
                guard NSIntersectionRange(span.range, visible).length > 0,
                      let range = paragraphRange(containing: NSRange(location: span.range.location, length: 1)),
                      let quote = selectedQuote(in: textView, range: range) else { return nil }
                let prefix = String(quote.text.prefix(70))
                let selected = parent.paragraphBatch?.quotes.contains { ReaderParagraphBatch.sameParagraph($0, quote) } == true
                let name = selected ? L("取消选择段落：\(prefix)") : L("选择段落：\(prefix)")
                return UIAccessibilityCustomAction(name: name) { [weak self] _ in
                    guard let self, self.parent.isReadingSurfaceActive,
                          self.parent.session.navigationID == navigation, !self.restoring else { return false }
                    toggle(quote, nil)
                    return true
                }
            }
            textView.accessibilityCustomActions = paragraphAccessibility + existing
        }

        func paragraphCharacter(at point: CGPoint) -> Int? {
            guard let view, !restoring, view.attributedText.length > 0,
                  ((view as? ReflowTextView)?.visibleReadingRect ?? view.bounds).contains(point) else { return nil }
            let local = CGPoint(x: point.x - view.textContainerInset.left, y: point.y - view.textContainerInset.top)
            let glyph = view.layoutManager.glyphIndex(for: local, in: view.textContainer)
            guard glyph < view.layoutManager.numberOfGlyphs,
                  view.layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: view.textContainer).insetBy(dx: -2, dy: -2).contains(local) else { return nil }
            let character = view.layoutManager.characterIndexForGlyph(at: glyph)
            return paragraphRange(containing: NSRange(location: character, length: 1)) == nil ? nil : character
        }
        private func paragraphRange(containing range: NSRange) -> NSRange? {
            guard let view, range.location >= 0, range.length > 0,
                  let span = spans.first(where: { $0.range.location <= range.location && NSMaxRange(range) <= NSMaxRange($0.range) }),
                  span.passage.resourcePath == nil else { return nil }
            var result = span.range
            let text = view.text as NSString
            guard NSMaxRange(result) <= text.length else { return nil }
            while result.length > 0 && [10, 13].contains(text.character(at: NSMaxRange(result) - 1)) { result.length -= 1 }
            return result.length > 0 ? result : nil
        }
        @discardableResult func selectParagraph(containing range: NSRange) -> Bool {
            guard !restoring, let view, navigationID == parent.session.navigationID,
                  indexedSessionID == ObjectIdentifier(parent.session), renderedChapterID == parent.session.chapter.id,
                  let paragraph = paragraphRange(containing: range) else { return false }
            let offset = view.contentOffset, wasRestoring = restoring
            cancelPendingCapture(); restoring = true
            UIView.performWithoutAnimation {
                view.becomeFirstResponder(); view.selectedRange = paragraph
                view.setContentOffset(offset, animated: false)
            }
            restoring = wasRestoring
            textViewDidChangeSelection(view)
            return true
        }
        func presentParagraphMenu() {
            guard parent.paragraphBatch == nil, let view, !restoring, navigationID == parent.session.navigationID, view.selectedRange.length > 0 else { return }
            if paragraphMenu == nil {
                paragraphMenu = ReaderParagraphEditMenu(view: view, makeMenu: { [weak self, weak view] suggested in
                    guard let self, let view else { return nil }
                    return self.textView(view, editMenuForTextIn: view.selectedRange, suggestedActions: suggested)
                }, target: { [weak view] in
                    guard let view else { return .zero }
                    let body = (view as? ReflowTextView)?.visibleReadingRect ?? view.bounds
                    let visible = view.selectedTextRange.map { view.selectionRects(for: $0).map(\.rect).map { $0.intersection(body) }.first { !$0.isNull && !$0.isEmpty } } ?? nil
                    return visible ?? CGRect(x: body.midX, y: body.minY + 1, width: 1, height: 1)
                })
            }
            paragraphMenu?.present()
        }
        func selectedQuote(in textView: UITextView, range: NSRange) -> SelectedQuote? {
            guard range.location >= 0, range.length > 0, NSMaxRange(range) <= (textView.text as NSString).length,
                  let span = spans.first(where: { $0.range.location <= range.location && NSMaxRange(range) <= NSMaxRange($0.range) }),
                  span.passage.resourcePath == nil, !span.passage.text.isEmpty else { return nil }
            if span.isTranslation {
                return SelectedQuote(anchor: ReadingAnchor(chapterID: parent.session.chapter.id, passageID: span.passage.id),
                    text: (textView.text as NSString).substring(with: range), sourceText: span.passage.text,
                    origin: "translation", variant: parent.session.state.preferences.translationVariant.rawValue, translationOffset: range.location - span.range.location)
            }
            let source = span.passage.text as NSString
            let start = sourceOffset(in: span, displayedIndex: range.location)
            let end = sourceSelectionEnd(in: span, displayedRange: range)
            guard end > start, end <= span.sourceOffsets.utf16Count else { return nil }
            let scalarOffset = span.sourceOffsets.scalarOffset(forUTF16Offset: start)
            let selected = (textView.text as NSString).substring(with: range)
            return SelectedQuote(anchor: ReadingAnchor(chapterID: parent.session.chapter.id, passageID: span.passage.id, characterOffset: scalarOffset),
                text: selected, sourceText: source.substring(with: NSRange(location: start, length: end - start)))
        }
        private func sourceSelectionEnd(in span: Span, displayedRange: NSRange) -> Int {
            let boundary = sourceOffset(in: span, displayedIndex: NSMaxRange(displayedRange))
            guard markdown != nil else { return boundary }
            let source = span.passage.text as NSString
            let last = sourceOffset(in: span, displayedIndex: NSMaxRange(displayedRange) - 1)
            guard last < source.length else { return boundary }
            // Point mappings belong to visible character starts. The next
            // visible character can be after closing **, ` or a link URL.
            var end = min(boundary, NSMaxRange(source.rangeOfComposedCharacterSequence(at: last)))
            if source.character(at: last) == 38 {
                let semicolon = source.range(of: ";", options: [], range: NSRange(location: last, length: min(32, source.length - last)))
                // A decoded entity maps its whole visible scalar/grapheme to
                // the raw '&'. Keep all encoded source bytes, but only when
                // the next visible mapping has passed that complete entity.
                if semicolon.location != NSNotFound, NSMaxRange(semicolon) <= boundary { end = NSMaxRange(semicolon) }
            }
            return end
        }
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard !isInvalidated else { return nil }
            let selectionGuidance = L("请在同一段内选择文字，以保留准确引用。")
            func quote() -> SelectedQuote? {
                guard !isInvalidated else { return nil }
                let value = selectedQuote(in: textView, range: textView.selectedRange)
                if value == nil { parent.session.message = selectionGuidance }
                return value
            }
            let note = UIAction(title: L("记笔记"), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
                guard let self else { return }
                guard let value = quote() else { return }
                self.parent.onNote(value)
            }
            let source = UIAction(title: L("核对原文"), image: UIImage(systemName: "text.quote")) { [weak self] _ in if let value = quote() { self?.parent.onSource(value) } }
            let selected = selectedQuote(in: textView, range: range)
            var actions: [UIMenuElement] = [note]
            if parent.session.state.preferences.viewMode == .translation, let selected, selected.origin == "translation" || spans.contains(where: { $0.passage.id == selected.anchor.passageID && $0.isTranslation }) {
                let id = selected.anchor.passageID
                actions.append(UIAction(title: revealedSources.contains(id) ? L("收起原文") : L("显示原文"), image: UIImage(systemName: "text.quote")) { [weak self] _ in self?.toggleSource(passageID: id) })
            } else if parent.session.state.preferences.viewMode == .parallel { actions.append(source) }
            if let paragraph = paragraphRange(containing: range), paragraph != range {
                actions.insert(UIAction(title: L("选择整段"), image: UIImage(systemName: "text.alignleft")) { [weak self, weak textView] _ in
                    guard let self, let textView else { return }; _ = self.selectParagraph(containing: textView.selectedRange)
                    self.presentParagraphMenu()
                }, at: 0)
            }
            if parent.onExplain != nil {
                actions.insert(UIAction(title: L("AI 引用"), image: UIImage(systemName: "text.bubble")) { [weak self] _ in
                    guard let self else { return }
                    guard let value = quote() else { return }
                    self.parent.onExplain?(value)
                }, at: 0)
            }
            if parent.onTranslate != nil, selected?.origin == nil || parent.session.state.preferences.viewMode != .translation {
                actions.append(UIAction(title: L("翻译此段"), image: UIImage(systemName: "character.bubble")) { [weak self] _ in
                    guard let self, let value = quote(), let passage = self.parent.session.chapter.passages.first(where: { $0.id == value.anchor.passageID }) else { return }
                    self.openTranslation(for: passage)
                })
            }
            if parent.onDiscuss != nil {
                actions.append(UIAction(title: L("问陪读"), image: UIImage(systemName: "bubble.left.and.bubble.right")) { [weak self] _ in if let value = quote() { self?.parent.onDiscuss?(value) } })
            }
            if parent.onShare != nil {
                actions.append(UIAction(title: L("分享摘录…"), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                    guard let value = quote() else { return }; self?.parent.onShare?(value)
                })
            }
            // Keep UIKit's Copy/Select editing group ahead of optional reading
            // actions. Preserve every system element and its original behavior.
            let editing = suggestedActions.filter { ($0 as? UIMenu)?.identifier == .standardEdit }
            let other = suggestedActions.filter { ($0 as? UIMenu)?.identifier != .standardEdit }
            let leading = editing.isEmpty ? suggestedActions : editing
            let trailing = editing.isEmpty ? [] : other
            if selectedQuote(in: textView, range: range) == nil {
                for case let action as UIAction in actions { action.attributes = action.attributes.union(.disabled) }
                return UIMenu(children: leading + [UIMenu(title: selectionGuidance, options: .displayInline, children: actions)] + trailing)
            }
            return UIMenu(children: leading + actions + trailing)
        }
    }
}

/// Clip only TextKit's ink, leaving UIKit's selection handles outside the paper
/// body intact. The text container, page origins and source geometry never move.
private final class ReaderPageLayoutManager: NSLayoutManager, ReaderSpeechPaintingLayout {
    var speechHighlightRange: NSRange? {
        didSet {
            guard oldValue != speechHighlightRange else { return }
            let count = textStorage?.length ?? 0
            for range in [oldValue, speechHighlightRange].compactMap({ $0 }) where range.location >= 0 && range.location < count {
                invalidateDisplay(forCharacterRange: NSRange(location: range.location, length: min(range.length, count - range.location)))
            }
        }
    }
    var isFeedArrival = false
    var paragraphHighlightRanges: [NSRange] = [] {
        didSet {
            guard oldValue != paragraphHighlightRanges else { return }
            let count = textStorage?.length ?? 0
            for range in oldValue + paragraphHighlightRanges where range.location < count {
                invalidateDisplay(forCharacterRange: NSIntersectionRange(range, NSRange(location: 0, length: count)))
            }
        }
    }
    var readingClip: CGRect?
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        guard let readingClip, let context = UIGraphicsGetCurrentContext() else {
            super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin); return
        }
        context.saveGState(); context.clip(to: readingClip.offsetBy(dx: origin.x, dy: origin.y))
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        context.restoreGState()
    }
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        guard let context = UIGraphicsGetCurrentContext() else { super.drawBackground(forGlyphRange: glyphsToShow, at: origin); return }
        context.saveGState()
        if let readingClip { context.clip(to: readingClip.offsetBy(dx: origin.x, dy: origin.y)) }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        if let container = textContainers.first, !paragraphHighlightRanges.isEmpty {
            let arrival = isFeedArrival
            UIColor { traits in
                let dark = traits.userInterfaceStyle == .dark
                let alpha: CGFloat = arrival ? (dark ? 0.14 : 0.08) : (dark ? 0.43 : 0.25)
                return UIColor(red: 0.33, green: 0.59, blue: 0.48, alpha: alpha)
            }.setFill()
            for range in paragraphHighlightRanges where NSMaxRange(range) <= (textStorage?.length ?? 0) {
                let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: range, actualCharacterRange: nil), glyphsToShow)
                guard glyphs.length > 0 else { continue }
                enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                    UIBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y), cornerRadius: 3).fill()
                }
            }
        }
        if let range = speechHighlightRange, range.length > 0, range.location >= 0, NSMaxRange(range) <= (textStorage?.length ?? 0), let container = textContainers.first {
            let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: range, actualCharacterRange: nil), glyphsToShow)
            if glyphs.length > 0 {
                UIColor { traits in UIColor(red: 0.38, green: 0.66, blue: 0.43, alpha: traits.userInterfaceStyle == .dark ? 0.35 : 0.20) }.setFill()
                enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                    UIBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y), cornerRadius: 3).fill()
                }
            }
        }
        context.restoreGState()
    }
}

/// UIKit can resize the text container without a new SwiftUI state update.
final class ReflowTextView: UITextView {
    var paragraphSelection: ReaderParagraphSelectionObserver?
    var onSizeChange: (() -> Void)?
    var onPageScroll: ((ReaderPageDirection) -> Bool)?
    weak var readerEdgeTapHandler: ReaderEdgeTapHandler?
    weak var readerTapRecognizer: UIGestureRecognizer?
    weak var readerPageRecognizer: UIGestureRecognizer?
    weak var readerBookmarkRecognizer: UIGestureRecognizer?
    weak var readerAIPullRecognizer: UIGestureRecognizer?
    var pagedReadingInsets: UIEdgeInsets? { didSet { updateReadingClip() } }
    private(set) var visibleReadingRect: CGRect?
    private var laidOutSize = CGSize.zero
    private var updatingClip = false
    private var selectionTouchBeganInBody: Bool?
    init() {
        let storage = NSTextStorage(), manager = ReaderPageLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true; container.heightTracksTextView = false
        storage.addLayoutManager(manager); manager.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var contentOffset: CGPoint { didSet { updateReadingClip() } }

    private func updateReadingClip() {
        guard !updatingClip, let manager = layoutManager as? ReaderPageLayoutManager else { return }
        updatingClip = true; defer { updatingClip = false }
        var body = pagedReadingInsets.map { insets in
            CGRect(x: bounds.minX, y: bounds.minY + insets.top, width: bounds.width,
                   height: max(0, bounds.height - insets.top - insets.bottom))
        }
        if var rect = body, rect.height > 0 {
            let containerRect = rect.offsetBy(dx: -textContainerInset.left, dy: -textContainerInset.top)
            let range = manager.glyphRange(forBoundingRect: containerRect, in: textContainer)
            // A normal next-page line must not leave half its glyphs at the foot
            // of this page. Oversized illustrations still render in page slices.
            manager.enumerateLineFragments(forGlyphRange: range) { _, used, _, _, _ in
                let bottom = used.maxY + self.textContainerInset.top
                let top = used.minY + self.textContainerInset.top
                if top < rect.maxY, bottom > rect.maxY + 0.5, used.height <= rect.height {
                    rect.size.height = max(0, top - rect.minY)
                }
            }
            body = rect
        }
        let clip = body?.offsetBy(dx: -textContainerInset.left, dy: -textContainerInset.top)
        guard clip != manager.readingClip else { visibleReadingRect = body; return }
        // TextKit can cache glyph tiles between page turns. Invalidate both the
        // old and new viewport so clipped ink is redrawn when it becomes visible.
        let dirty = bounds.union(visibleReadingRect ?? bounds).union(body ?? bounds)
        visibleReadingRect = body; manager.readingClip = clip
        let containerDirty = dirty.offsetBy(dx: -textContainerInset.left, dy: -textContainerInset.top)
        let glyphs = manager.glyphRange(forBoundingRect: containerDirty, in: textContainer)
        manager.invalidateDisplay(forGlyphRange: glyphs)
        textInputView.setNeedsDisplay(convert(dirty, to: textInputView))
    }

    func isReaderSelectionHandle(at point: CGPoint) -> Bool {
        isSelectionHandle(super.hitTest(point, with: nil))
    }

    private func isSelectionHandle(_ view: UIView?) -> Bool {
        var candidate = view
        while let current = candidate, current !== self {
            if #available(iOS 17.0, *), current is any UITextSelectionHandleView { return true }
            candidate = current.superview
        }
        return false
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        guard let body = visibleReadingRect, bounds.contains(point), hit != nil else { return hit }
        let selectable = body.contains(point) || isSelectionHandle(hit)
        // Record the touch origin, not its later pan position: a native handle
        // or selection drag begun in the body may continue across the margin.
        if event?.allTouches?.contains(where: { $0.phase == .began }) == true {
            selectionTouchBeganInBody = selectable
        }
        return selectable ? hit : self
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === readerTapRecognizer || gestureRecognizer === readerPageRecognizer || gestureRecognizer === readerBookmarkRecognizer || gestureRecognizer === readerAIPullRecognizer { return true }
        let point = gestureRecognizer.location(in: self)
        let handle = isSelectionHandle(super.hitTest(point, with: nil))
        // Native single taps can still move the caret/scroll after our page turn,
        // even with editing off and multi-tap selection disabled. Keep ordinary
        // body contacts in one reader path; long presses, handles and links stay native.
        if !UIAccessibility.isVoiceOverRunning, gestureRecognizer is UITapGestureRecognizer,
           !handle, !ReaderEdgeTapHandler.isLink(at: point, in: self) { return false }
        guard let body = visibleReadingRect else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        guard selectionTouchBeganInBody ?? (body.contains(point) || handle) else { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        if let onPageScroll {
            switch direction {
            case .left, .next: return onPageScroll(.next)
            case .right, .previous: return onPageScroll(.previous)
            default: return false
            }
        }
        return super.accessibilityScroll(direction)
    }
    override func layoutSubviews() {
        let size = CGSize(width: CGFloat(Int(bounds.width)), height: CGFloat(Int(bounds.height)))
        let changed = size.width > 0 && size != laidOutSize
        if changed { laidOutSize = size }
        super.layoutSubviews()
        paragraphSelection?.install()
        readerEdgeTapHandler?.refreshSelectionGestures()
        updateReadingClip()
        if changed { onSizeChange?() }
    }
}
