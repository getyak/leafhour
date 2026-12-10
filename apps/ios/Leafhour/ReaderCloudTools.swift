import Foundation
import Observation
import LeafhourCore

struct ReaderTranslation {
    var original: String
    var literal: String?
    var interpretive: String?
    var literalStatus: String?
    var interpretiveStatus: String?
    var hasBoth: Bool { literal != nil && interpretive != nil }
    func readingCopy(targetLanguage: ReadingLanguage) -> ReadingTranslation {
        ReadingTranslation(original: original, literal: literal, interpretive: interpretive,
            literalStatus: literalStatus, interpretiveStatus: interpretiveStatus, targetLanguage: targetLanguage)
    }
}
struct ReaderConversationTurn: Identifiable, Codable {
    let id: String
    let question: String
    let answer: String?
    var status: String
    var voice: ChatVoiceReceipt? = nil
    var quote: ReaderTurnQuote? = nil
    var replyTo: ReaderMessageReference? = nil
    var contentVersion: String? = nil
    var sourceRefs: [CloudJSON]? = nil
    var readingSources: [AccountReadingSource]? = nil
    var generatedImages: [ChatGeneratedImage]? = nil
    var followUps: [ChatFollowUp]? = nil
    var guideContext: ChatGuideContext? = nil
    var partialReply: String? = nil
    var isUnsent: Bool { status == "unsent" }
    var followUpSuggestions: [ChatFollowUp] {
        guard status == "completed", let answer, !answer.isEmpty else { return [] }
        return ChatFollowUps.make(parentID: id, answer: answer, question: question, supplied: followUps ?? [])
    }
}
struct ReaderTurnQuote: Codable, Equatable {
    struct Part: Codable, Equatable {
        let passageId: String
        let layer: String
        let text: String
        var label: String { layer == "literal" ? L("直译") : layer == "interpretive" ? L("意译") : L("原文") }
    }
    let kind: String
    let schemaVersion: Int
    let bookId: String
    let chapterId: String
    let parts: [Part]
}
struct ReaderChatQuotePart: Codable, Equatable {
    let passageId: String
    let layer: String
    let start: Int
    let end: Int
    let text: String
    let translationStatus: String?

    init?(passageID: String, variant: ReaderTranslationVariant, range: NSRange, text: String, status: String?) {
        guard let status, ["draft", "reviewed"].contains(status), !text.isEmpty, range.length == text.utf16.count else { return nil }
        passageId = passageID
        layer = variant.rawValue
        start = range.location
        end = NSMaxRange(range)
        self.text = text
        translationStatus = status
    }

    init?(_ quote: SelectedQuote, in original: String) {
        let quotedSource = quote.sourceText ?? quote.text
        let offsets = SourceTextOffsets(original)
        guard quote.anchor.characterOffset >= 0, quote.anchor.characterOffset <= offsets.scalarCount,
              !quotedSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let start = offsets.utf16Offset(forScalarOffset: quote.anchor.characterOffset)
        let length = quotedSource.utf16.count
        guard length <= offsets.utf16Count - start,
              (original as NSString).substring(with: NSRange(location: start, length: length)) == quotedSource else { return nil }
        self.passageId = quote.anchor.passageID
        self.layer = "original"
        self.start = start
        self.end = start + length
        self.text = quotedSource
        self.translationStatus = nil
    }
}
struct ReaderGenerationConsent: Identifiable, Codable {
    let id: String
    let title: String
    let explanation: String
    let path: String
    let ownerID: String
    let body: Data
    let action: String
    let passageID: String
    var preparing: Bool? = nil
    var preserveComposer: Bool? = nil
}

struct ReaderChatContext: Codable, Equatable {
    let identity: CloudBookIdentity
    let passageID: String
    let chapterTitle: String
    let original: String
    var selection: SelectedQuote? = nil
    var quoteParts: [ReaderChatQuotePart]? = nil
    var sourceLabel: String {
        if let quoteParts, quoteParts.first?.layer == "original" { return L("引用的原文 · \(quoteParts.count) 段") }
        if let selection, selection.origin == "translation" {
            let variant = selection.variant == "literal" ? L("直译") : selection.variant == "interpretive" ? L("意译") : L("译文")
            if let part = quoteParts?.first, part.layer == selection.variant { return L("选中的译文（\(variant)）") }
            return L("选中的译文（\(variant)） · 提问时引用对应原文")
        }
        return selection == nil ? L("引用的原文") : L("选中的原文")
    }
}
private struct ReaderConversationDraft: Codable {
    let question: String
    let retry: ReaderGenerationConsent?
    var context: ReaderChatContext? = nil
    var voice: ChatVoiceReceipt? = nil
    var contextPinned: Bool? = nil
    var quoteRemoved: Bool? = nil
    var pendingContext: ReaderChatContext? = nil
    var turns: [ReaderConversationTurn]? = nil
    var messageReference: ReaderMessageReference? = nil
    var likedMessages: Set<String>? = nil
    var messageReactions: [String: String]? = nil
    var quickTargetID: String? = nil
    var quickReadID: String? = nil
    var quickVoice: ReaderQuickVoiceDraft? = nil
    var quickVoiceOutbox: [ReaderQuickVoiceDraft]? = nil
    var voiceTranscription: ChatVoiceTranscription? = nil
}

/// Read-only loading is separate from the explicitly confirmed generation path.
@MainActor @Observable
final class ReaderCloudTools {
    static let libraryChatID = "leafhour-library-chat"
    static let libraryChatVersion = "library-chat-v1"
    static let libraryChatPassage = "conversation"
    static func libraryChatIdentity(ownerID: String) -> CloudBookIdentity {
        CloudBookIdentity(ownerID: ownerID, bookID: libraryChatID, contentVersion: libraryChatVersion, sourceFormat: "")
    }
    private func conversationPath(_ bookID: String) -> String {
        if localConversationBook?.id == bookID { return "/api/library/local-chat" }
        return bookID == Self.libraryChatID ? "/api/library/chat" : bookPath(bookID) + "/chat"
    }
    var quickTargetID: String? { didSet { queueDraftSave() } }
    private var quickReadID: String?
    private(set) var quickVoiceDraft: ReaderQuickVoiceDraft?
    private(set) var quickVoiceOutbox: [ReaderQuickVoiceDraft] = []
    var queuedVoiceMessages: [ReaderQuickVoiceDraft] {
        quickVoiceOutbox.filter { draft in !turns.contains { Self.matchesQuickVoice($0, draft: draft) } }
    }
    private(set) var pendingQuickRecording: ReaderPendingQuickRecording?
    var captureOwnerID: String? { draftBook?.ownerID }
    private(set) var quickSubmitting = false
    private var quickRetaining = false
    @ObservationIgnored private var quickVoiceCloud: CloudLibraryClient?
    @ObservationIgnored private var quickVoiceSourceIsValid: (() -> Bool)?
    @ObservationIgnored private var voiceTranscriptionsInFlight = Set<String>()
    func configureQuickVoiceSource(_ session: ReaderSession) {
        let bookID = session.book.id, version = session.book.sourceVersion
        let verified = !session.packageVerificationPending && session.packageVerificationError == nil
        quickVoiceSourceIsValid = { [weak session] in
            // A verified, frozen message outlives its screen. Server/local
            // request checks still bind it to this exact source version.
            guard let session else { return verified }
            return session.book.id == bookID && session.book.sourceVersion == version && !session.packageVerificationPending && session.packageVerificationError == nil
        }
    }
    func invalidateQuickVoiceSource() { quickVoiceSourceIsValid = { false } }
    var quickQuestionStatus: ReaderQuickQuestionStatus {
        if quickSubmitting || quickRetaining { return .pending }
        if pendingQuickRecording != nil { return .attention }
        guard let id = quickTargetID else { return .idle }
        if let queued = quickVoiceOutbox.first(where: { $0.id == id }) { return queued.sendAfterRetention == true && (retry == nil || generating) ? .pending : .attention }
        if quickVoiceDraft?.id == id { return .attention }
        guard let turn = turns.first(where: { $0.id == id }) else { return retry?.id == id ? .pending : .attention }
        if turn.status == "completed", let answer = turn.answer, !answer.isEmpty { return quickReadID == id ? .idle : .ready }
        return turn.status == "running" && generating && error == nil ? .pending : .attention
    }
    var canStartQuickQuestion: Bool { !quickRetaining && pendingQuickRecording == nil && draftError == nil }
    func markQuickAnswerRead(_ id: String) {
        guard quickTargetID == id, quickReadID != id, let turn = turns.first(where: { $0.id == id }),
              turn.status == "completed", turn.answer?.isEmpty == false else { return }
        quickReadID = id; queueDraftSave()
    }
    func editQuickTranscript(_ text: String) { quickVoiceDraft?.text = text; queueDraftSave() }
    func discardQuickVoice() { quickVoiceDraft = nil; if retry == nil { quickTargetID = nil }; queueDraftSave() }

    private(set) var generationTerminalStatus: String?
    var completedTranslation: CloudJSON?
    var translation: ReaderTranslation?
    var introduction = ""
    var introductionOrigin = ""
    var turns: [ReaderConversationTurn] = []
    var pendingMessageReference: ReaderMessageReference? { didSet { queueDraftSave() } }
    static let reactionChoices = ["❤️", "👍", "💡", "🤔", "🌱", "🎉"]
    private var likedMessages: Set<String> = []
    private var messageReactions: [String: String] = [:]
    var reactionRevision = 0
    func messageReaction(turnID: String, role: String) -> String? { messageReactions[turnID + ":" + role] ?? (likedMessages.contains(turnID + ":" + role) ? "👍" : nil) }
    func setMessageReaction(turnID: String, role: String, emoji: String?) {
        guard let turn = turns.first(where: { $0.id == turnID }), !turn.isUnsent, role == "user" || (role == "assistant" && turn.status == "completed"),
              emoji == nil || Self.reactionChoices.contains(emoji!) else { return }
        let key = turnID + ":" + role
        let previous = messageReaction(turnID: turnID, role: role)
        likedMessages.remove(key)
        if previous == emoji { messageReactions.removeValue(forKey: key) } else { messageReactions[key] = emoji }
        reactionRevision += 1; queueDraftSave()
    }
    func messageReactionTargets(contentVersion: String) -> [[String: String]] {
        turns.flatMap { turn in ["user", "assistant"].compactMap { role -> [String: String]? in
            guard !turn.isUnsent, turn.contentVersion == contentVersion, (role == "user" || turn.status == "completed"), let emoji = messageReaction(turnID: turn.id, role: role) else { return nil }
            return ["turnId": turn.id, "role": role, "emoji": emoji]
        } }
    }
    func referenceMessage(_ turn: ReaderConversationTurn, role: String) {
        guard !turn.isUnsent, role == "user" || (role == "assistant" && turn.status == "completed") else { return }
        let text = role == "user" ? turn.question : (turn.answer ?? "")
        guard !text.isEmpty else { return }
        pendingMessageReference = ReaderMessageReference(turnId: turn.id, role: role, text: text)
    }
    func isMessageLiked(turnID: String, role: String) -> Bool { messageReaction(turnID: turnID, role: role) == "👍" }
    func toggleMessageLike(turnID: String, role: String) {
        setMessageReaction(turnID: turnID, role: role, emoji: "👍")
    }
    var question = "" { didSet { queueDraftSave() } }
    var pendingVoice: ChatVoiceReceipt? { didSet { if pendingVoice == nil { pendingVoiceTranscription = nil }; queueDraftSave() } }
    private(set) var pendingVoiceTranscription: ChatVoiceTranscription? { didSet { queueDraftSave() } }
    private var composerHasDraft: Bool { !question.isEmpty || pendingVoice != nil || pendingMessageReference != nil }
    var canSubmitVoice: Bool { pendingVoice == nil || pendingVoiceTranscription?.canSend != false }
    var canRetryVoiceTranscription: Bool { pendingVoiceTranscription?.permitsTranscriptionRetry != false }
    var scope = "book"
    var scopeRevision = 0
    var conversationAvailable = false
    var loading = false {
        didSet {
            if oldValue && !loading, quickVoiceOutbox.contains(where: { $0.sendAfterRetention == true }) {
                Task { await self.sendQuickVoiceDraft(cloud: self.quickVoiceCloud, includeRetainedDraft: false) }
            }
        }
    }
    var generating = false
    var responseText = ""
    var responseStatus: String?
    private(set) var answerAudioStopRevision = 0
    var error: String?
    var consent: ReaderGenerationConsent?
    private(set) var retry: ReaderGenerationConsent? { didSet { queueDraftSave() } }
    var chatContext: ReaderChatContext?
    var latestChatContext: ReaderChatContext?
    private var pendingChatContext: ReaderChatContext?
    private var preparingConversation = false
    private(set) var sendingFollowUp = false
    var canRefreshConversationReceipt: Bool {
        guard !loading, !generating, !preparingConversation, let retry else { return false }
        return retry.action == "conversation" && retry.preparing != true && retry.path != "/api/library/local-chat"
    }
    var canSendFollowUps: Bool { !loading && !generating && !preparingConversation && !sendingFollowUp && retry == nil && conversationAvailable }
    private var contextPinned = false
    private(set) var chatQuoteRemoved = false
    var canUpdateChatContext: Bool {
        guard let latest = pendingChatContext ?? latestChatContext, retry == nil, !generating, !preparingConversation else { return false }
        return chatContext != latest
    }
    func updateChatContext() {
        guard canUpdateChatContext else { return }
        chatContext = pendingChatContext ?? latestChatContext; latestChatContext = chatContext; pendingChatContext = nil
        contextPinned = true; chatQuoteRemoved = false; queueDraftSave()
    }
    func removeChatSelection() {
        guard retry == nil, !generating, !loading else { return }
        chatContext?.selection = nil; chatContext?.quoteParts = nil; contextPinned = true; chatQuoteRemoved = true; queueDraftSave()
    }
    private func proposeChatContext(_ context: ReaderChatContext, attachSelection: Bool = false) {
        latestChatContext = context
        let busy = retry != nil || generating || preparingConversation
        if attachSelection {
            if busy { pendingChatContext = context; queueDraftSave(); return }
            pendingChatContext = nil; chatContext = context; contextPinned = true; chatQuoteRemoved = false
        } else if !busy && pendingChatContext == nil && (chatContext == nil || (!contextPinned && question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) {
            chatContext = context
        }
        queueDraftSave()
    }
    private var draftBook: CloudBookIdentity?
    private var draftReady = false
    var draftError: String?
    @ObservationIgnored private var draftWriting: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var translationContext: (identity: CloudBookIdentity, passageID: String, language: ReadingLanguage)?
    @ObservationIgnored private var library: OfflineLibrary?
    @ObservationIgnored private var draftNamespace: String?
    @ObservationIgnored private var localBookID: String?
    @ObservationIgnored private var localConversationBook: LocalBook?
    @ObservationIgnored private var localExecutor: LocalReadingTools?
    @ObservationIgnored private var progressSequence = 0

    func configure(library: OfflineLibrary?, localBookID: String, draftNamespace: String? = nil) { self.library = library; self.localBookID = localBookID; self.draftNamespace = draftNamespace }

    /// Guide sends use the same cold-draft restoration as an ordinary Chat opening,
    /// then load exactly once before its preloaded conversation is presented.
    func prepareGuideConversation(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?) async {
        configure(library: library, localBookID: session.book.id)
        if let identity = session.book.cloud { await restoreConversationDraft(identity: identity, library: library) }
        if let draftError { error = draftError; return }
        if retry != nil { error = L("上次消息的结果还待核对，请先恢复该请求。"); return }
        await loadConversation(session, cloud: cloud)
    }

    /// Only the isolated contents controller may retire its confirmed cancellation.
    func clearSnapshotSearchRequest(id: String) async -> Bool {
        guard draftNamespace?.hasPrefix("contents-search:") == true,
              retry?.id == id, retry?.path == "/api/library/local-chat" else { return false }
        retry = nil
        return await flushConversationDraft()
    }

    func restoreConversationDraft(identity: CloudBookIdentity, library: OfflineLibrary?) async {
        guard !draftReady, let library else { return }
        draftBook = identity; self.library = library
        do {
            if let data = try await library.conversationDraft(bookID: draftNamespace ?? identity.bookID, ownerID: identity.ownerID) {
                let draft = try JSONDecoder().decode(ReaderConversationDraft.self, from: data)
                if let pending = draft.retry {
                    guard pending.ownerID == identity.ownerID, pending.path == conversationPath(identity.bookID), pending.action == "conversation" else {
                        throw LibraryError.invalid(L("已有对话草稿的归属无法核对，原文件已保留。"))
                    }
                }
                if let context = draft.context {
                    guard context.identity.ownerID == identity.ownerID, context.identity.bookID == identity.bookID else {
                        throw LibraryError.invalid(L("已有草稿的原文归属无法核对。"))
                    }
                    chatContext = context
                    contextPinned = draft.contextPinned ?? false
                    chatQuoteRemoved = draft.quoteRemoved ?? false
                }
                if let pending = draft.pendingContext {
                    guard pending.identity.ownerID == identity.ownerID, pending.identity.bookID == identity.bookID else {
                        throw LibraryError.invalid(L("待引用选文的归属无法核对。"))
                    }
                    pendingChatContext = pending
                }
                if turns.isEmpty { turns = draft.turns ?? [] }
                if pendingMessageReference == nil { pendingMessageReference = draft.messageReference }
                likedMessages.formUnion(draft.likedMessages ?? [])
                messageReactions.merge((draft.messageReactions ?? [:]).filter { Self.reactionChoices.contains($0.value) }) { current, _ in current }
                if question.isEmpty { question = draft.question }
                if quickTargetID == nil { quickTargetID = draft.quickTargetID; quickReadID = draft.quickReadID }
                if let voice = draft.quickVoice {
                    guard voice.context.identity.ownerID == identity.ownerID, voice.context.identity.bookID == identity.bookID,
                          voice.voice.isValid else { throw LibraryError.invalid(L("已有录音的账号或书籍归属无法核对，原文件已保留。")) }
                    if quickVoiceDraft == nil { quickVoiceDraft = voice }
                }
                for voice in draft.quickVoiceOutbox ?? [] {
                    guard voice.context.identity.ownerID == identity.ownerID, voice.context.identity.bookID == identity.bookID,
                          voice.voice.isValid else { throw LibraryError.invalid(L("待发送语音的账号或书籍归属无法核对，原文件已保留。")) }
                    if !quickVoiceOutbox.contains(where: { $0.id == voice.id }) { quickVoiceOutbox.append(voice) }
                }
                if retry == nil { retry = draft.retry }
                if pendingVoice == nil { pendingVoice = draft.voice; pendingVoiceTranscription = draft.voiceTranscription }
            }
            draftReady = true; draftError = nil; queueDraftSave()
        } catch { draftError = L("草稿暂时无法读取，原文件已保留。") }
    }
    func retryConversationDraftSave() async {
        queueDraftSave()
        await draftWriting?.value
    }
    func flushConversationDraft() async -> Bool {
        await draftWriting?.value
        return draftError == nil
    }
    private func queueDraftSave() {
        guard draftReady, let identity = draftBook, let library else { return }
        let snapshot = ReaderConversationDraft(question: question, retry: retry?.action == "conversation" ? retry : nil, context: chatContext, voice: pendingVoice, contextPinned: contextPinned, quoteRemoved: chatQuoteRemoved, pendingContext: pendingChatContext, turns: turns, messageReference: pendingMessageReference, likedMessages: likedMessages, messageReactions: messageReactions, quickTargetID: quickTargetID, quickReadID: quickReadID, quickVoice: quickVoiceDraft, quickVoiceOutbox: quickVoiceOutbox, voiceTranscription: pendingVoiceTranscription), previous = draftWriting
        let storageBookID = draftNamespace ?? identity.bookID
        draftWriting = Task {
            await previous?.value
            do {
                let encoded = try await Task.detached(priority: .utility) { try JSONEncoder().encode(snapshot) }.value
                try await library.saveConversationDraft(encoded, bookID: storageBookID, ownerID: identity.ownerID)
                draftError = nil
            } catch { draftError = L("对话草稿尚未保存，请保留此页并重试。") }
        }
    }
    func loadConversation(book: CloudShelfBook, ownerID: String, cloud: CloudLibraryClient) async {
        guard !generating, !preparingConversation else { return }
        let stamp = UUID(); generation = stamp; error = nil; loading = true
        defer { if generation == stamp { loading = false } }
        do {
            let value = try object(await cloud.data(path: bookPath(book.id) + "/chat", ownerID: ownerID))
            try Task.checkCancellation(); guard generation == stamp else { return }
            guard value["bookId"] as? String == book.id, let version = value["contentVersion"] as? String,
                  let context = value["context"] as? [String: Any], let passage = context["passageId"] as? String,
                  let original = context["original"] as? String else { throw LibraryError.invalid(L("对话引用的原文暂时无法核对，请重试。")) }
            proposeChatContext(ReaderChatContext(identity: CloudBookIdentity(ownerID: ownerID, bookID: book.id, contentVersion: version, sourceFormat: ""),
                passageID: passage, chapterTitle: context["chapterTitle"] as? String ?? "", original: original))
            try readConversation(value, ownerID: ownerID, bookID: book.id)
        } catch is CancellationError { }
        catch { if generation == stamp { self.error = error.localizedDescription } }
    }
    func loadLibraryConversation(ownerID: String, cloud: CloudLibraryClient) async {
        guard !generating, !preparingConversation else { return }
        let stamp = UUID(); generation = stamp; error = nil; loading = true
        defer { if generation == stamp { loading = false } }
        do {
            let value = try object(await cloud.data(path: "/api/library/chat", ownerID: ownerID))
            try Task.checkCancellation(); guard generation == stamp else { return }
            guard value["bookId"] as? String == Self.libraryChatID,
                  value["contentVersion"] as? String == Self.libraryChatVersion,
                  (value["scope"] as? [String: Any])?["mode"] as? String == "library" else {
                throw LibraryError.invalid(L("对话暂时无法核对，请重新读取。"))
            }
            try readConversation(value, ownerID: ownerID, bookID: Self.libraryChatID)
        } catch is CancellationError { }
        catch { if generation == stamp { self.error = error.localizedDescription } }
    }
    func prepareLibraryConversation(ownerID: String, cloud: CloudLibraryClient, resuming: ReaderGenerationConsent? = nil) async {
        await prepareRequest("conversation", identity: Self.libraryChatIdentity(ownerID: ownerID),
                             passageID: Self.libraryChatPassage, original: "", cloud: cloud, resuming: resuming)
    }
    func prepareConversation(cloud: CloudLibraryClient) async {
        guard let context = chatContext else { error = L("请先重新读取本次引用的原文。"); return }
        await prepareRequest("conversation", identity: context.identity, passageID: context.passageID, original: context.original, selection: context.selection, quoteParts: context.quoteParts, cloud: cloud)
    }

    /// Freeze the selected question at entry. Composer text, voice, quote and reference
    /// remain owned by the user even while the network or pricing check is suspended.
    func sendFollowUp(_ item: ChatFollowUp, parent: ReaderConversationTurn, cloud: CloudLibraryClient?) async {
        guard canSendFollowUps else { return }
        guard let cloud else { error = L("请先登录并重新打开这次对话，已有草稿仍保留。"); return }
        let target: (identity: CloudBookIdentity, passageID: String, original: String)
        if let draftBook, draftBook.bookID == Self.libraryChatID {
            guard draftBook.contentVersion == Self.libraryChatVersion else {
                error = L("书房对话的版本暂时无法核对，请重新打开对话后再发送。")
                return
            }
            target = (Self.libraryChatIdentity(ownerID: draftBook.ownerID), Self.libraryChatPassage, "")
        } else if let context = chatContext {
            target = (context.identity, context.passageID, context.original)
        } else {
            error = L("这次对话的归属暂时无法核对，请重新打开对话后再发送。已有草稿仍保留。")
            return
        }
        guard parent.status == "completed",
              let actual = turns.first(where: { $0.id == parent.id && $0.status == "completed" }),
              actual.contentVersion == nil || actual.contentVersion == target.identity.contentVersion,
              actual.followUpSuggestions.contains(item), let answer = actual.answer else {
            error = L("所选追问的回复或版本已变化，请重新读取对话后再发送。")
            return
        }
        sendingFollowUp = true; defer { sendingFollowUp = false }
        await prepareRequest("conversation", identity: target.identity, passageID: target.passageID, original: target.original,
                             cloud: cloud, frozenText: item.text,
                             frozenReference: ReaderMessageReference(turnId: actual.id, role: "assistant", text: answer), preserveComposer: true)
    }
    func sendGuideFollowUp(_ item: ChatFollowUp, guide: ReadingGuide, cloud: CloudLibraryClient?) async {
        guard !loading, !generating, !preparingConversation, !sendingFollowUp, retry == nil else { return }
        guard let cloud, let context = chatContext else { error = L("本次导览问题尚未发送，请登录并重新连接这本书后重试。已有草稿仍保留。"); return }
        guard guide.isValid, guide.bookId == context.identity.bookID, guide.contentVersion == context.identity.contentVersion,
              guide.followUps.contains(item) else { error = L("导览的书籍或版本已变化，本次问题尚未发送，请重新打开导览。"); return }
        sendingFollowUp = true; defer { sendingFollowUp = false }
        // Only the question is user speech. The server resolves the separate AI
        // reference; neither client prose nor a fabricated replyTo supplies it.
        await prepareRequest("conversation", identity: context.identity, passageID: context.passageID, original: context.original,
                             cloud: cloud, frozenText: item.text, frozenGuide: ChatGuideContext(reference: guide), preserveComposer: true)
    }

    static func currentPassage(_ session: ReaderSession, selection: SelectedQuote? = nil) -> Passage? {
        if let selection {
            return session.book.chapters.first { $0.id == selection.anchor.chapterID }?.passages.first { $0.id == selection.anchor.passageID && $0.resourcePath == nil && !$0.text.isEmpty }
        }
        let selection = session.selection?.anchor.chapterID == session.chapter.id ? session.selection?.anchor.passageID : nil
        return session.chapter.passages.first { $0.id == (selection ?? session.currentAnchor?.passageID) && $0.resourcePath == nil && !$0.text.isEmpty }
            ?? session.chapter.passages.first { !$0.heading && $0.resourcePath == nil && !$0.text.isEmpty }
    }
    private func object(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LibraryError.invalid(L("返回的内容暂时无法读取，请稍后重试。")) }
        return value
    }
    private func cached(_ session: ReaderSession) -> [String: Any]? {
        guard !session.packageVerificationPending, session.packageVerificationError == nil, let data = try? Data(contentsOf: session.directory.appendingPathComponent("cloud-content.json")),
              let value = try? object(data), value["contentVersion"] as? String == session.book.cloud?.contentVersion else { return nil }
        return value
    }
    private func paragraph(_ value: [String: Any], id: String) -> [String: Any]? {
        (value["sections"] as? [[String: Any]] ?? []).flatMap { $0["paragraphs"] as? [[String: Any]] ?? [] }.first { $0["id"] as? String == id }
    }
    private func readTranslation(_ value: [String: Any], fallback: String, targetLanguage: ReadingLanguage = .zh) -> ReaderTranslation {
        let translations = value["translations"] as? [String: [String: Any]] ?? [:]
        let literal = translations["literal"].flatMap { ($0["targetLanguage"] as? String ?? "zh") == targetLanguage.rawValue ? $0 : nil }
        let interpretive = translations["interpretive"].flatMap { ($0["targetLanguage"] as? String ?? "zh") == targetLanguage.rawValue ? $0 : nil }
        return ReaderTranslation(original: value["original"] as? String ?? fallback,
            literal: literal?["text"] as? String, interpretive: interpretive?["text"] as? String,
            literalStatus: literal?["status"] as? String, interpretiveStatus: interpretive?["status"] as? String)
    }
    private func component(_ value: String) -> String { CloudJSON.component(value) }
    private func bookPath(_ id: String) -> String { "/api/library/books/" + component(id) }
    func loadTranslation(_ session: ReaderSession, cloud: CloudLibraryClient?, selection: SelectedQuote? = nil) async {
        let stamp = UUID(); generation = stamp; error = nil; loading = false
        translationContext = nil
        guard let passage = Self.currentPassage(session, selection: selection) else { translation = nil; error = L("这一页还没有可供翻译的文字。"); return }
        let language = session.translationSettings.targetLanguage
        if let identity = session.book.cloud { translationContext = (identity, passage.id, language) }
        translation = cached(session).flatMap { paragraph($0, id: passage.id) }.map { readTranslation($0, fallback: passage.text, targetLanguage: language) } ?? ReaderTranslation(original: passage.text)
        if let saved = session.translations[passage.id], saved.original == passage.text {
            translation = ReaderTranslation(original: saved.original, literal: saved.literal, interpretive: saved.interpretive, literalStatus: saved.literalStatus, interpretiveStatus: saved.interpretiveStatus)
        }
        if let library, let rows = try? await library.readingTranslations(bookID: session.book.id, targetLanguage: language), let saved = rows[passage.id] {
            guard generation == stamp, language == session.translationSettings.targetLanguage else { return }
            translation = ReaderTranslation(original: saved.original, literal: saved.literal, interpretive: saved.interpretive, literalStatus: saved.literalStatus, interpretiveStatus: saved.interpretiveStatus)
        }
        guard let identity = session.book.cloud, let cloud else { return }
        loading = true
        defer { if generation == stamp { loading = false } }
        do {
            let value = try object(try JSONEncoder().encode(await cloud.readingChapter(bookID: identity.bookID, chapterID: selection?.anchor.chapterID ?? session.chapter.id, contentVersion: identity.contentVersion, ownerID: identity.ownerID, targetLanguage: language)))
            try Task.checkCancellation(); guard generation == stamp, language == session.translationSettings.targetLanguage else { return }
            guard let p = paragraph(value, id: passage.id) else { throw LibraryError.invalid(L("这一段暂时无法核对，请重新打开这本书。")) }
            translation = readTranslation(p, fallback: passage.text, targetLanguage: language)
        } catch is CancellationError { }
        catch { if generation == stamp { self.error = L("暂时无法更新译文，已保留此设备上的内容。\n") + error.localizedDescription } }
    }
    func loadIntroduction(_ session: ReaderSession, cloud: CloudLibraryClient?) async {
        let stamp = UUID(); generation = stamp; error = nil; loading = false
        let cache = cached(session)
        let stored = cache?["introduction"] as? [String: Any]
        introduction = cache?["description"] as? String ?? stored?["text"] as? String ?? ""
        introductionOrigin = stored == nil ? L("书籍简介") : L("AI 导读 · 基于开篇的草稿")
        guard let identity = session.book.cloud, let cloud else { return }
        loading = true; defer { if generation == stamp { loading = false } }
        do {
            let value = try object(await cloud.data(path: bookPath(identity.bookID) + "/introduction", ownerID: identity.ownerID))
            try Task.checkCancellation(); guard generation == stamp else { return }
            introduction = value["text"] as? String ?? ""
            introductionOrigin = value["source"] as? String == "ai" ? L("AI 导读 · 基于开篇的草稿") : L("书籍简介")
        } catch is CancellationError { }
        catch { if generation == stamp { self.error = error.localizedDescription } }
    }
    private func loadLocalConversation(_ session: ReaderSession, cloud: CloudLibraryClient, selection: SelectedQuote?, attachSelection: Bool, quoteParts: [ReaderChatQuotePart]? = nil) async {
        guard !generating, !preparingConversation else { return }
        guard let owner = await cloud.activeAccount()?.id else { error = L("请先登录以连接模型服务，书籍可以保留在本机。"); return }
        guard let passage = Self.currentPassage(session, selection: selection) else { error = L("此页暂无可读取的文字。扫描页需要先识别文字。"); return }
        let chapter = session.book.chapters.first { $0.id == (selection?.anchor.chapterID ?? session.chapter.id) } ?? session.chapter
        localConversationBook = session.book
        localExecutor = LocalReadingTools(book: session.book, chapterID: chapter.id, passageID: passage.id)
        let identity = CloudBookIdentity(ownerID: owner, bookID: session.book.id, contentVersion: session.book.sourceVersion, sourceFormat: "local")
        await restoreConversationDraft(identity: identity, library: library)
        proposeChatContext(ReaderChatContext(identity: identity, passageID: passage.id, chapterTitle: chapter.title, original: passage.text, selection: selection, quoteParts: quoteParts), attachSelection: attachSelection)
        loading = true; defer { loading = false }
        do {
            let value = try object(await cloud.data(path: "/api/library/local-chat", ownerID: owner))
            conversationAvailable = value["available"] as? Bool ?? false
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    func loadSnapshotConversation(_ session: ReaderSession, cloud: CloudLibraryClient) async {
        await loadLocalConversation(session, cloud: cloud, selection: nil, attachSelection: false)
    }

    func loadConversation(_ session: ReaderSession, cloud: CloudLibraryClient?, selection: SelectedQuote? = nil, attachSelection: Bool = false,
                          paragraphBatch: ReaderParagraphBatch? = nil, spokenTranslationPart: ReaderChatQuotePart? = nil) async {
        let quoteParts = paragraphBatch?.chatParts(in: session.book) ?? spokenTranslationPart.map { [$0] }
        if paragraphBatch != nil && quoteParts == nil { error = L("所选文字已变化，请重新选择后再提问。"); return }
        if session.book.cloud == nil, let cloud {
            await loadLocalConversation(session, cloud: cloud, selection: selection, attachSelection: attachSelection, quoteParts: quoteParts)
            return
        }
        guard let identity = session.book.cloud, let cloud, let passage = Self.currentPassage(session, selection: selection) else {
            if attachSelection && !generating && !preparingConversation && retry == nil { chatQuoteRemoved = false }
            return
        }
        let chapter = session.book.chapters.first { $0.passages.contains { $0.id == passage.id } }
        proposeChatContext(ReaderChatContext(identity: identity, passageID: passage.id, chapterTitle: chapter?.title ?? "", original: passage.text, selection: selection, quoteParts: quoteParts), attachSelection: attachSelection)
        // Capture an explicitly attached quote even while another immutable send
        // is preparing or running. A read must not reset that send's loading flag.
        guard !generating, !preparingConversation else { return }
        let stamp = UUID(); generation = stamp; error = nil; loading = true
        defer { if generation == stamp { loading = false } }
        do {
            let value = try object(await cloud.data(path: bookPath(identity.bookID) + "/chat?passageId=" + component(passage.id), ownerID: identity.ownerID))
            try Task.checkCancellation(); guard generation == stamp else { return }
            try readConversation(value, ownerID: identity.ownerID, bookID: identity.bookID)
        } catch is CancellationError { }
        catch { if generation == stamp { self.error = error.localizedDescription } }
    }
    private static func readMessageReference(_ value: Any?) -> ReaderMessageReference? {
        guard let value = value as? [String: Any], let turnID = value["turnId"] as? String,
              let role = value["role"] as? String, ["user", "assistant"].contains(role), let text = value["text"] as? String, !text.isEmpty else { return nil }
        return ReaderMessageReference(turnId: turnID, role: role, text: text)
    }
    private static func readTurnQuote(_ value: Any?) -> ReaderTurnQuote? {
        guard let object = value as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: object),
              let quote = try? JSONDecoder().decode(ReaderTurnQuote.self, from: data),
              quote.kind == "leafhour-reading-quote", quote.schemaVersion == 1, !quote.parts.isEmpty,
              quote.parts.allSatisfy({ !$0.text.isEmpty && ["original", "literal", "interpretive"].contains($0.layer) }) else { return nil }
        return quote
    }
    private static func accountReadingSources(_ value: Any?) -> [AccountReadingSource]? {
        guard let array = value as? [Any], let data = try? JSONSerialization.data(withJSONObject: array),
              let rows = try? JSONDecoder().decode([CloudJSON].self, from: data) else { return nil }
        let sources = AccountReadingSource.receipts(rows)
        return sources.isEmpty ? nil : sources
    }
    private static func sourceReferences(_ value: Any?) -> [CloudJSON]? {
        guard let value = value as? [[String: Any]], let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode([CloudJSON].self, from: data)
    }
    private static func suppliedFollowUps(_ value: Any?) -> [ChatFollowUp]? {
        let list = (value as? [String: Any])?["items"] as? [Any] ?? value as? [Any]
        return list?.enumerated().compactMap { index, item in
            let text = (item as? [String: Any])?["text"] as? String ?? item as? String
            guard let text else { return nil }
            return ChatFollowUp(id: String(index), text: text)
        }
    }
    private static func readGuideContext(_ value: Any?) -> ChatGuideContext? {
        guard let object = value as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: object),
              let context = try? JSONDecoder().decode(ChatGuideContext.self, from: data), context.isResolved else { return nil }
        return context
    }
    private func readConversation(_ value: [String: Any], ownerID: String, bookID: String) throws {
        guard value["bookId"] as? String == bookID, let rows = value["turns"] as? [[String: Any]] else {
            throw LibraryError.invalid(L("对话暂时无法核对，请重新读取。"))
        }
        let currentScope = value["scope"] as? [String: Any] ?? [:]
        scope = currentScope["mode"] as? String ?? "book"
        scopeRevision = currentScope["revision"] as? Int ?? 0
        conversationAvailable = value["available"] as? Bool ?? false
        let pending = retry.flatMap { intent in
            intent.action == "conversation" && intent.ownerID == ownerID && intent.path == conversationPath(bookID) ? intent : nil
        }
        let local = turns.filter { $0.isUnsent || $0.id == pending?.id }
        let previews = Dictionary(turns.compactMap { turn in
            turn.partialReply.map { _ in (turn.id, turn) }
        }, uniquingKeysWith: { previous, _ in previous })
        var terminal: [String: Any]?
        let remote: [ReaderConversationTurn] = rows.compactMap { turn in
            guard let id = turn["id"] as? String else { return nil }
            let answer = turn["answer"] as? [String: Any]
            let status = turn["status"] as? String ?? "failed"
            if let pending, id == pending.id {
                guard pending.preparing != true, Self.matchesConversationReceipt(turn, intent: pending) else {
                    error = L("回答暂时无法核对，请重试查看本次结果。")
                    return nil
                }
                if ["completed", "failed", "cancelled"].contains(status) { terminal = turn }
            }
            let question = turn["text"] as? String ?? ""
            let version = turn["contentVersion"] as? String
            let previous = previews[id]
            let partialReply = status != "completed" && previous?.question == question && previous?.contentVersion == version
                ? previous?.partialReply : nil
            return ReaderConversationTurn(id: id, question: question, answer: answer?["summary"] as? String,
                status: status, voice: Self.voiceReceipt(turn["voice"]), quote: Self.readTurnQuote(turn["quote"]),
                replyTo: Self.readMessageReference(turn["replyTo"]), contentVersion: version,
                sourceRefs: Self.sourceReferences(answer?["sourceRefs"]), readingSources: Self.accountReadingSources(turn["activity"]), generatedImages: Self.generatedImages(turn["images"] ?? answer?["images"]),
                followUps: Self.suppliedFollowUps(answer?["followUps"]), guideContext: Self.readGuideContext(turn["guideContext"]),
                partialReply: partialReply)
        }
        let received = Set(remote.map(\.id))
        turns = remote + local.filter { !received.contains($0.id) }
        if let pending, let terminal, let status = terminal["status"] as? String {
            finishConversationReceipt(pending, status: status, serverError: terminal["error"] as? String)
        }
        if draftBook?.ownerID == ownerID, draftBook?.bookID == bookID {
            queueDraftSave()
        }
    }

    private static func matchesConversationReceipt(_ row: [String: Any], intent: ReaderGenerationConsent) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: row), let receipt = try? CloudJSON.decode(data),
              let request = try? CloudJSON.decode(intent.body),
              receipt["origin"].string == "user", request["id"].string == intent.id,
              request["passageId"].string == intent.passageID, request["contentVersion"].string != nil,
              request["text"].string?.isEmpty == false else { return false }
        let exactFields = ["id", "text", "passageId", "contentVersion", "quote", "voice"]
        let flags = ["selectionOnly", "peopleWrites", "preferenceWrites"]
        return exactFields.allSatisfy { receipt[$0] == request[$0] }
            && flags.allSatisfy { (receipt[$0] == .bool(true)) == (request[$0] == .bool(true)) }
            && (receipt["scopeRevision"].number ?? 0) == (request["scopeRevision"].number ?? 0)
            && receipt["reactionTargets"].array == request["reactions"].array
            && matchesTarget(receipt["replyTo"], request["replyTo"], keys: ["turnId", "role"])
            && matchesTarget(receipt["guideContext"], request["guideContext"], keys: [
                "kind", "schemaVersion", "origin", "guideId", "bookId", "contentVersion", "sourceKind", "locale"
            ])
    }

    private static func matchesTarget(_ receipt: CloudJSON, _ submitted: CloudJSON, keys: [String]) -> Bool {
        if submitted == .null { return receipt == .null }
        return keys.allSatisfy { submitted[$0] != .null && receipt[$0] == submitted[$0] }
    }

    private func finishConversationReceipt(_ intent: ReaderGenerationConsent, status: String, serverError: String?) {
        responseText = ""
        if status == "completed" {
            if intent.preserveComposer != true,
               let submitted = try? CloudJSON.decode(intent.body), submitted["quote"] != .null {
                chatContext?.selection = nil
                chatContext?.quoteParts = nil
                contextPinned = true
                chatQuoteRemoved = true
            }
        } else {
            error = status == "cancelled" ? L("已停止回答，消息仍保留。")
                : serverError ?? L("本次回答未完成，你的问题已经保留。")
        }
        if status == "completed" || status == "cancelled" {
            quickVoiceOutbox.removeAll { $0.id == intent.id }
            if quickVoiceDraft?.id == intent.id { quickVoiceDraft = nil }
        }
        retry = nil
    }
    private static func generatedImages(_ value: Any?) -> [ChatGeneratedImage]? {
        guard let value, JSONSerialization.isValidJSONObject(value), let bytes = try? JSONSerialization.data(withJSONObject: value),
              let images = try? JSONDecoder().decode([ChatGeneratedImage].self, from: bytes), images.count <= 1,
              images.allSatisfy(\.isValid) else { return nil }
        return images
    }
    func generatedImageData(_ image: ChatGeneratedImage, cloud: CloudLibraryClient?) async throws -> Data {
        guard image.isValid, let owner = captureOwnerID, let cloud else { throw CancellationError() }
        let bytes = try await cloud.data(path: image.url, ownerID: owner)
        guard captureOwnerID == owner else { throw CancellationError() }
        return try image.verified(bytes)
    }
    private static func voiceReceipt(_ value: Any?) -> ChatVoiceReceipt? {
        guard let value, JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value),
              let receipt = try? JSONDecoder().decode(ChatVoiceReceipt.self, from: data), receipt.isValid else { return nil }
        return receipt
    }
    func restoreQuickQuestion(_ session: ReaderSession, cloud: CloudLibraryClient?, library: OfflineLibrary?) async {
        configureQuickVoiceSource(session); quickVoiceCloud = cloud
        guard let cloud, let owner = await cloud.activeAccount()?.id else { return }
        let identity = session.book.cloud ?? CloudBookIdentity(ownerID: owner, bookID: session.book.id, contentVersion: session.book.sourceVersion, sourceFormat: "local")
        guard identity.ownerID == owner else { return }
        configure(library: library, localBookID: session.book.id)
        if session.book.cloud == nil { localConversationBook = session.book }
        await restoreConversationDraft(identity: identity, library: library)
        if draftBook?.ownerID == identity.ownerID, draftBook?.bookID == identity.bookID, !generating, retry == nil { draftBook = identity }
        guard pendingQuickRecording == nil, let library else { return }
        do {
            for row in try await library.pendingChatVoiceCaptures(ownerID: owner) {
                var pending = try JSONDecoder().decode(ReaderPendingQuickRecording.self, from: row.metadata)
                guard pending.context.ownerID == owner, pending.context.book.id == session.book.id,
                      pending.recording.id == row.id else { continue }
                let captureID = row.id.uuidString.lowercased()
                let retainedVoice = quickVoiceDraft?.id == captureID ? quickVoiceDraft?.voice : quickVoiceOutbox.first(where: { $0.id == captureID })?.voice ?? turns.first(where: { $0.id == captureID })?.voice
                if let retainedVoice, (try? await library.chatVoiceURL(retainedVoice, ownerID: owner)) != nil {
                    try await library.removeStagedChatVoiceCapture(id: row.id, ownerID: owner); continue
                }
                if pending.context.book.sourceVersion == session.book.sourceVersion,
                   pending.context.book.cloud?.contentVersion == session.book.cloud?.contentVersion { pending.context.book = session.book }
                pending.recording = ChatRecordedVoice(id: row.id, url: row.source, durationMs: pending.recording.durationMs, transcript: pending.recording.transcript, transcription: pending.recording.transcription, ownerID: pending.recording.ownerID)
                pendingQuickRecording = pending; break
            }
        } catch { self.error = L("待归档的原录音尚未读取，请保留数据后重试。") }
    }

    func retryQuickRecording(cloud: CloudLibraryClient?) async {
        guard let pending = pendingQuickRecording else { return }
        await submitQuickVoice(pending.recording, context: pending.context, cloud: cloud, library: library, send: pending.sendAfterRetention == true)
    }
    func discardQuickRecording() async {
        guard !quickRetaining, let pending = pendingQuickRecording, let library else { return }
        do {
            try await library.removeStagedChatVoiceCapture(id: pending.recording.id, ownerID: pending.context.ownerID)
            pendingQuickRecording = nil
        } catch { self.error = L("原录音尚未移除，可以稍后重试。") }
    }

    func reconcileQuickQuestion(cloud: CloudLibraryClient?) async {
        guard !generating, !quickSubmitting, let id = quickTargetID, let intent = retry, intent.id == id,
              let cloud, await cloud.activeAccount()?.id == intent.ownerID else { return }
        do {
            let path = intent.path == "/api/library/local-chat" ? intent.path + "/" + component(id) : intent.path
            let value = try object(await cloud.data(path: path, ownerID: intent.ownerID))
            let row = intent.path == "/api/library/local-chat" ? value["turn"] as? [String: Any] : (value["turns"] as? [[String: Any]])?.first { $0["id"] as? String == id }
            guard let row, row["id"] as? String == id, let status = row["status"] as? String, status != "running" else { return }
            if let index = turns.firstIndex(where: { $0.id == id }) {
                let answer = row["answer"] as? [String: Any]
                turns[index] = ReaderConversationTurn(id: id, question: turns[index].question, answer: answer?["summary"] as? String,
                    status: status, voice: turns[index].voice, quote: turns[index].quote, replyTo: turns[index].replyTo, contentVersion: turns[index].contentVersion,
                    sourceRefs: Self.sourceReferences(answer?["sourceRefs"]), readingSources: Self.accountReadingSources(row["activity"]), generatedImages: Self.generatedImages(row["images"] ?? answer?["images"]), followUps: Self.suppliedFollowUps(answer?["followUps"]))
            }
            if status == "completed" {
                retry = nil; error = nil
                if quickVoiceDraft?.id == id { quickVoiceDraft = nil }
                quickVoiceOutbox.removeAll { $0.id == id }
            }
            queueDraftSave()
        } catch { /* Preserve the original request. The marker offers explicit recovery. */ }
    }

    func submitQuickVoice(_ recording: ChatRecordedVoice, context: ReaderQuickQuestionContext, cloud: CloudLibraryClient?, library: OfflineLibrary?, send: Bool = true) async {
        quickVoiceCloud = cloud
        guard recording.ownerID == nil || recording.ownerID == context.ownerID else {
            error = L("账号已变化，原录音已保留，尚未提交。"); return
        }
        guard !quickRetaining else { error = L("上一条语音仍在保存，请稍后重试。"); return }
        guard pendingQuickRecording == nil || pendingQuickRecording?.recording.id == recording.id else { error = L("请先恢复已有录音。"); return }
        // Own the value before ANY await/auth/draft operation. Even disk failure
        // leaves an explicit export/retry action backed by this original URL.
        pendingQuickRecording = ReaderPendingQuickRecording(recording: recording, context: context, sendAfterRetention: send)
        quickRetaining = true
        let retentionLease = ReaderQuickBackgroundLease(); retentionLease.begin()
        defer { quickRetaining = false; retentionLease.end() }
        self.library = library
        guard let library else { error = L("原录音尚未归档，可点开 AI 导出后重试。"); return }
        do {
            let pending = try JSONEncoder().encode(ReaderPendingQuickRecording(recording: recording, context: context, sendAfterRetention: send))
            let staged = try await library.stageChatVoiceCapture(recording.url, id: recording.id, ownerID: context.ownerID, metadata: pending)
            pendingQuickRecording?.recording = ChatRecordedVoice(id: recording.id, url: staged, durationMs: recording.durationMs, transcript: recording.transcript, transcription: recording.transcription, ownerID: recording.ownerID)
            if staged.standardizedFileURL != recording.url.standardizedFileURL { try? FileManager.default.removeItem(at: recording.url) }
        } catch { self.error = L("原录音尚未归档，可点开 AI 导出后重试。"); return }
        guard let cloud, let owner = await cloud.activeAccount()?.id, owner == context.ownerID else { error = L("账号已变化，原录音已保留，尚未提交。"); return }
        let identity = context.book.cloud ?? CloudBookIdentity(ownerID: owner, bookID: context.book.id, contentVersion: context.book.sourceVersion, sourceFormat: "local")
        guard identity.ownerID == owner else { error = L("账号已变化，录音尚未提交。"); return }
        configure(library: library, localBookID: context.book.id)
        if context.book.cloud == nil { localConversationBook = context.book }
        await restoreConversationDraft(identity: identity, library: library)
        let captureID = recording.id.uuidString.lowercased()
        let target = ReaderChatContext(identity: identity, passageID: context.passageID, chapterTitle: context.chapterTitle, original: context.original, selection: context.quote)
        guard draftBook?.ownerID == owner, draftBook?.bookID == identity.bookID else {
            error = L("已有语音或草稿需要先恢复，本次原录音已单独保留。"); return
        }
        // A previous write may have retained the voice before its draft save
        // failed. Retrying that same capture must repair persistence rather
        // than treating its own in-memory draft/error as a foreign conflict.
        if draftError != nil {
            await retryConversationDraftSave()
            guard draftError == nil else { error = draftError; return }
        }
        do {
            guard let pending = pendingQuickRecording else { return }
            let voice = try await library.retainChatVoice(pending.recording.url, id: recording.id, ownerID: owner, durationMs: recording.durationMs)
            let automatic = send && recording.transcription?.startsTranscriptionAutomatically != false &&
                (recording.transcription != nil || !recording.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            var transcription = recording.transcription
            transcription?.fallbackText = recording.transcript
            let text = transcription?.canSend == false ? (transcription?.originalDraft ?? "") : recording.transcript
            let newDraft = ReaderQuickVoiceDraft(id: captureID, context: target, voice: voice, text: text, sendAfterRetention: automatic, transcription: transcription)
            if let saved = quickVoiceOutbox.first(where: { $0.id == captureID }) ?? (quickVoiceDraft?.id == captureID ? quickVoiceDraft : nil) {
                guard saved.voice == voice, saved.context == target else { throw LibraryError.invalid(L("已有录音回执不一致，原件仍保留。")) }
                if automatic, !quickVoiceOutbox.contains(where: { $0.id == captureID }) {
                    quickVoiceOutbox.append(newDraft); quickVoiceDraft = nil
                }
            } else if automatic {
                quickVoiceOutbox.append(newDraft)
            } else if quickVoiceDraft != nil {
                quickVoiceOutbox.append(newDraft)
            } else {
                quickVoiceDraft = newDraft
            }
            quickTargetID = captureID; queueDraftSave()
            guard await flushConversationDraft() else { error = draftError; return }
            try await library.removeStagedChatVoiceCapture(id: recording.id, ownerID: owner)
            pendingQuickRecording = nil; quickRetaining = false
            if retry == nil { error = nil }
            if recording.transcription?.startsTranscriptionAutomatically == true {
                guard await resolveQuickVoiceTranscription(captureID, cloud: cloud) else { return }
            } else if recording.transcription?.permitsTranscriptionRetry == false {
                error = L("实时转写未完成，原录音已保留。")
            }
            if automatic { await sendQuickVoiceDraft(cloud: cloud, includeRetainedDraft: false) }
        } catch { self.error = error.localizedDescription }
    }

    func sendQueuedVoice(_ id: String, cloud: CloudLibraryClient?) async {
        let transcription = quickVoiceOutbox.first(where: { $0.id == id })?.transcription ?? (quickVoiceDraft?.id == id ? quickVoiceDraft?.transcription : nil)
        if transcription?.canSend == false {
            guard await resolveQuickVoiceTranscription(id, cloud: cloud) else { return }
        }
        if let index = quickVoiceOutbox.firstIndex(where: { $0.id == id }), !quickVoiceOutbox[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            quickVoiceOutbox[index].sendAfterRetention = true; queueDraftSave()
            guard await flushConversationDraft() else { return }
        }
        await sendQuickVoiceDraft(cloud: cloud, includeRetainedDraft: quickVoiceDraft?.id == id)
    }

    func sendQuickVoiceDraft(cloud: CloudLibraryClient?, includeRetainedDraft: Bool = true) async {
        guard let cloud, !quickSubmitting, !generating, !loading, retry == nil else { return }
        guard quickVoiceSourceIsValid?() != false else { return }
        guard quickVoiceOutbox.contains(where: { $0.sendAfterRetention == true && $0.transcription?.canSend != false }) ||
                (includeRetainedDraft && quickVoiceDraft?.transcription?.canSend != false && quickVoiceDraft?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) else { return }
        quickSubmitting = true
        let lease = ReaderQuickBackgroundLease(); lease.begin()
        defer { quickSubmitting = false; lease.end(); queueDraftSave() }
        while !Task.isCancelled, !generating, !loading, retry == nil,
              let draft = quickVoiceOutbox.first(where: { $0.sendAfterRetention == true && $0.transcription?.canSend != false }) ?? (includeRetainedDraft ? quickVoiceDraft : nil),
              draft.transcription?.canSend != false,
              !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard draftBook?.ownerID == draft.context.identity.ownerID, draftBook?.bookID == draft.context.identity.bookID,
                  draftBook?.contentVersion == draft.context.identity.contentVersion else {
                error = L("原文版本已变化，语音尚未发送。"); pauseQueuedVoice(draft.id); return
            }
            guard await cloud.activeAccount()?.id == draft.context.identity.ownerID else { error = L("账号已变化，语音尚未提交。"); return }
            let knownTurn: ReaderConversationTurn?
            if localConversationBook == nil {
                do { knownTurn = try await loadQuickVoiceHistory(draft, cloud: cloud) }
                catch { self.error = error.localizedDescription; pauseQueuedVoice(draft.id); return }
            } else {
                knownTurn = turns.first { $0.status == "completed" && Self.matchesQuickVoice($0, draft: draft) }
            }
            if let knownTurn, !["completed", "failed", "cancelled"].contains(knownTurn.status) {
                error = L("回答仍在处理中，可稍后查看。"); pauseQueuedVoice(draft.id); return
            }
            if knownTurn == nil {
                guard quickVoiceSourceIsValid?() != false, !generating, !loading, retry == nil else { return }
                await prepareRequest("conversation", identity: draft.context.identity, passageID: draft.context.passageID, original: draft.context.original,
                                     selection: draft.context.selection, cloud: cloud, frozenText: draft.text, frozenVoice: draft.voice, quickRequestID: draft.id, preserveComposer: true)
                guard let completed = turns.first(where: { $0.id == draft.id }), completed.status == "completed" || completed.status == "cancelled" else {
                    pauseQueuedVoice(draft.id); return
                }
            }
            quickVoiceOutbox.removeAll { $0.id == draft.id }
            if quickVoiceDraft?.id == draft.id { quickVoiceDraft = nil }
            queueDraftSave()
            guard await flushConversationDraft() else { return }
        }
    }
    private func pauseQueuedVoice(_ id: String) {
        if let index = quickVoiceOutbox.firstIndex(where: { $0.id == id }) { quickVoiceOutbox[index].sendAfterRetention = false }
        queueDraftSave()
    }
    private func loadQuickVoiceHistory(_ draft: ReaderQuickVoiceDraft, cloud: CloudLibraryClient) async throws -> ReaderConversationTurn? {
        // Share the existing preparation lock with ordinary typed Chat sends.
        loading = true; preparingConversation = true
        defer { preparingConversation = false; loading = false }
        let value = try object(await cloud.data(path: bookPath(draft.context.identity.bookID) + "/chat?passageId=" + component(draft.context.passageID), ownerID: draft.context.identity.ownerID))
        let matchingIDs = (value["turns"] as? [[String: Any]])?.filter { $0["id"] as? String == draft.id } ?? []
        if let row = matchingIDs.first {
            let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard matchingIDs.count == 1, row["origin"] as? String == "user",
                  row["passageId"] as? String == draft.context.passageID,
                  row["contentVersion"] as? String == draft.context.identity.contentVersion,
                  (row["text"] as? String)?.utf8.elementsEqual(text.utf8) == true,
                  Self.voiceReceipt(row["voice"]) == draft.voice else {
                throw LibraryError.invalid(L("回答暂时无法核对，请重试查看本次结果。"))
            }
        }
        try readConversation(value, ownerID: draft.context.identity.ownerID, bookID: draft.context.identity.bookID)
        return turns.first { Self.matchesQuickVoice($0, draft: draft) }
    }

    private static func matchesQuickVoice(_ turn: ReaderConversationTurn, draft: ReaderQuickVoiceDraft) -> Bool {
        turn.id == draft.id && turn.voice == draft.voice && turn.contentVersion == draft.context.identity.contentVersion
            && turn.question.utf8.elementsEqual(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
    }

    func attachVoice(_ recording: ChatRecordedVoice, cloud: CloudLibraryClient? = nil) async throws {
        guard let identity = draftBook, let library else { throw LibraryError.invalid(L("请先进入自己的书房，录音仍保留在此设备。")) }
        guard recording.ownerID == nil || recording.ownerID == identity.ownerID else { throw LibraryError.invalid(L("账号已变化，原录音已保留，尚未提交。")) }
        let receipt = try await library.retainChatVoice(recording.url, id: recording.id, ownerID: identity.ownerID, durationMs: recording.durationMs)
        guard draftBook == identity else { throw LibraryError.invalid(L("账号或书籍已变化，原录音已保留，尚未发送。")) }
        pendingVoice = receipt
        pendingVoiceTranscription = recording.transcription
        pendingVoiceTranscription?.fallbackText = recording.transcript
        question = recording.transcription?.canSend == false ? (recording.transcription?.originalDraft ?? "") : recording.transcript
        guard await flushConversationDraft() else { throw LibraryError.invalid(L("录音已保留，文字草稿尚未保存，请重试。")) }
        try? FileManager.default.removeItem(at: recording.url)
        if recording.transcription?.startsTranscriptionAutomatically == true {
            try await retryPendingVoiceTranscription(cloud: cloud)
        } else if recording.transcription?.permitsTranscriptionRetry == false {
            throw LibraryError.invalid(L("实时转写未完成，原录音已保留。"))
        }
    }

    func retryPendingVoiceTranscription(cloud: CloudLibraryClient?) async throws {
        guard let identity = draftBook, let voice = pendingVoice, var state = pendingVoiceTranscription,
              !state.canSend, let library else { return }
        guard state.permitsTranscriptionRetry else { throw LibraryError.invalid(L("实时转写未完成，原录音已保留。")) }
        guard !voiceTranscriptionsInFlight.contains(voice.id) else { throw LibraryError.invalid(L("正在识别这段录音，请稍候。")) }
        voiceTranscriptionsInFlight.insert(voice.id); defer { voiceTranscriptionsInFlight.remove(voice.id) }
        state.retry(); pendingVoiceTranscription = state
        guard await flushConversationDraft() else { throw LibraryError.invalid(L("录音已保留，识别状态尚未保存。")) }
        do {
            let original = try await library.chatVoiceURL(voice, ownerID: identity.ownerID)
            let (text, resolved) = try await transcribeRetainedVoice(voice, original: original, state: state, cloud: cloud, ownerID: identity.ownerID) { required in
                guard self.draftBook == identity, self.pendingVoice == voice else { return false }
                self.pendingVoiceTranscription = required
                return await self.flushConversationDraft()
            }
            guard draftBook == identity, pendingVoice == voice else { throw CancellationError() }
            question = text; pendingVoiceTranscription = resolved
            guard await flushConversationDraft() else { throw LibraryError.invalid(L("识别文字尚未保存，原录音已保留。")) }
        } catch {
            if draftBook == identity, pendingVoice == voice {
                state = pendingVoiceTranscription ?? state; state.markFailed(); pendingVoiceTranscription = state; question = state.originalDraft
                _ = await flushConversationDraft()
            }
            throw error
        }
    }

    private func transcribeRetainedVoice(_ voice: ChatVoiceReceipt, original: URL, state: ChatVoiceTranscription, cloud: CloudLibraryClient?, ownerID: String, checkpoint: (ChatVoiceTranscription) async -> Bool) async throws -> (String, ChatVoiceTranscription) {
        guard let cloud, await cloud.activeAccount()?.id == ownerID else { throw LibraryError.invalid(L("请连接原账号后重试识别，原录音已保留。")) }
        var resolved = state
        let available = try await cloud.chatVoiceTranscriptionAvailable(ownerID: ownerID)
        let result: CloudChatVoiceTranscription
        var fallback = state.fallbackText ?? state.originalDraft
        if available {
            resolved.requireCloud()
            guard await checkpoint(resolved) else { throw LibraryError.invalid(L("识别状态尚未保存，原录音已保留。")) }
            _ = try await cloud.uploadChatVoice(voice, source: original, ownerID: ownerID)
            let wav = try await Task.detached(priority: .userInitiated) { try ChatVoiceWAV.convert(original) }.value
            try Task.checkCancellation()
            result = try await cloud.transcribeChatVoice(voice, wav: wav, ownerID: ownerID)
        } else {
            try resolved.selectLocalFallback()
            guard await checkpoint(resolved) else { throw LibraryError.invalid(L("识别状态尚未保存，原录音已保留。")) }
            if resolved.localFinalizationRequired == true {
                let text = try await ChatSpeechRecorder.transcribeRetainedOriginal(original)
                fallback = [resolved.originalDraft, text].filter { !$0.isEmpty }.joined(separator: "\n")
            }
            result = CloudChatVoiceTranscription(available: false)
        }
        try Task.checkCancellation()
        guard await cloud.activeAccount()?.id == ownerID else { throw LibraryError.invalid(L("账号已变化，原录音已保留，尚未发送。")) }
        let text = try resolved.resolve(result, fallback: fallback)
        return (text, resolved)
    }

    private func resolveQuickVoiceTranscription(_ id: String, cloud: CloudLibraryClient?) async -> Bool {
        guard !voiceTranscriptionsInFlight.contains(id), let library,
              let draft = quickVoiceOutbox.first(where: { $0.id == id }) ?? (quickVoiceDraft?.id == id ? quickVoiceDraft : nil),
              var state = draft.transcription else { return false }
        guard !state.canSend else { return true }
        guard state.permitsTranscriptionRetry else {
            error = L("实时转写未完成，原录音已保留。"); return false
        }
        if !state.startsTranscriptionAutomatically { state.retry() }
        voiceTranscriptionsInFlight.insert(id); defer { voiceTranscriptionsInFlight.remove(id) }
        do {
            let original = try await library.chatVoiceURL(draft.voice, ownerID: draft.context.identity.ownerID)
            let (text, resolved) = try await transcribeRetainedVoice(draft.voice, original: original, state: state, cloud: cloud, ownerID: draft.context.identity.ownerID) { required in
                guard self.draftBook == draft.context.identity else { return false }
                if let index = self.quickVoiceOutbox.firstIndex(where: { $0.id == id }) { self.quickVoiceOutbox[index].transcription = required }
                else if self.quickVoiceDraft?.id == id { self.quickVoiceDraft?.transcription = required }
                else { return false }
                self.queueDraftSave(); return await self.flushConversationDraft()
            }
            guard draftBook == draft.context.identity else { return false }
            if let index = quickVoiceOutbox.firstIndex(where: { $0.id == id && $0.voice == draft.voice }) {
                quickVoiceOutbox[index].text = text; quickVoiceOutbox[index].transcription = resolved
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { quickVoiceOutbox[index].sendAfterRetention = false }
            } else if quickVoiceDraft?.id == id { quickVoiceDraft?.text = text; quickVoiceDraft?.transcription = resolved }
            else { return false }
            queueDraftSave(); return await flushConversationDraft()
        } catch {
            if draftBook == draft.context.identity {
                state = quickVoiceOutbox.first(where: { $0.id == id })?.transcription ?? (quickVoiceDraft?.id == id ? quickVoiceDraft?.transcription : nil) ?? state
                state.markFailed()
                if let index = quickVoiceOutbox.firstIndex(where: { $0.id == id }) {
                    quickVoiceOutbox[index].transcription = state; quickVoiceOutbox[index].sendAfterRetention = false
                } else if quickVoiceDraft?.id == id { quickVoiceDraft?.transcription = state; quickVoiceDraft?.sendAfterRetention = false }
                self.error = L("语音识别未完成，原录音已保留，尚未发送。"); queueDraftSave(); _ = await flushConversationDraft()
            }
            return false
        }
    }
    func retainUnrecognizedVoice() async {
        guard let voice = pendingVoice, let identity = draftBook else { return }
        guard let context = chatContext ?? (identity.bookID == Self.libraryChatID ? ReaderChatContext(identity: identity, passageID: Self.libraryChatPassage, chapterTitle: "", original: "") : nil) else { return }
        let draft = ReaderQuickVoiceDraft(id: voice.id, context: context, voice: voice, text: "", sendAfterRetention: false)
        if quickVoiceDraft == nil { quickVoiceDraft = draft }
        else if !quickVoiceOutbox.contains(where: { $0.id == draft.id }) { quickVoiceOutbox.append(draft) }
        pendingVoice = nil; queueDraftSave(); _ = await flushConversationDraft()
    }
    func voiceURL(_ receipt: ChatVoiceReceipt, cloud: CloudLibraryClient?) async throws -> URL {
        guard let identity = draftBook, let library else { throw LibraryError.invalid(L("请先进入自己的书房。")) }
        if let cached = try? await library.chatVoiceURL(receipt, ownerID: identity.ownerID) { return cached }
        guard let cloud else { throw LibraryError.invalid(L("语音原件尚未下载，请联网后重试。")) }
        let data = try await cloud.downloadChatVoice(receipt, ownerID: identity.ownerID)
        return try await library.cacheChatVoice(data, receipt: receipt, ownerID: identity.ownerID)
    }
    func prepare(_ action: String, session: ReaderSession, cloud: CloudLibraryClient?, selection: SelectedQuote? = nil, paragraphBatch: ReaderParagraphBatch? = nil) async {
        guard !session.packageVerificationPending, session.packageVerificationError == nil else { error = L("书籍文件正在校验，请稍后重试。"); return }
        guard let cloud else { error = L("请先登录以连接模型服务，书籍可以保留在本机。"); return }
        if action == "conversation", let paragraphBatch, !chatQuoteRemoved {
            guard let parts = paragraphBatch.chatParts(in: session.book) else {
                error = L("所选文字已变化，请重新选择后再提问。"); return
            }
            if chatContext?.quoteParts != parts {
                await loadConversation(session, cloud: cloud, selection: paragraphBatch.primary,
                                       attachSelection: true, paragraphBatch: paragraphBatch)
                guard chatContext?.quoteParts == parts else { return }
            }
        }
        if action == "conversation", session.book.cloud == nil {
            if chatContext == nil {
                await loadConversation(session, cloud: cloud, selection: selection, attachSelection: selection != nil, paragraphBatch: paragraphBatch)
            }
            guard let context = chatContext else { return }
            await prepareRequest(action, identity: context.identity, passageID: context.passageID, original: context.original, selection: context.selection, quoteParts: context.quoteParts, cloud: cloud)
            return
        }
        guard let identity = session.book.cloud, let passage = Self.currentPassage(session, selection: selection) else { error = L("此操作需要已连接账号书房的正文。"); return }
        if action == "conversation", let context = chatContext {
            await prepareRequest(action, identity: context.identity, passageID: context.passageID, original: context.original, selection: context.selection, quoteParts: context.quoteParts, cloud: cloud)
        } else {
            let languages = session.translationSettings
            if action == "translation", !languages.isValid(detected: session.detectedSourceLanguage) { error = L("请先设置不同的原文语言与译入语言。"); return }
            await prepareRequest(action, identity: identity, passageID: passage.id, original: passage.text, selection: selection ?? session.selection, cloud: cloud,
                languages: action == "translation" ? languages : nil, detectedSource: session.detectedSourceLanguage)
            if action == "translation", languages != session.translationSettings { consent = nil }
        }
    }
    private func prepareRequest(_ action: String, identity: CloudBookIdentity, passageID: String, original: String, selection: SelectedQuote? = nil, quoteParts: [ReaderChatQuotePart]? = nil, cloud: CloudLibraryClient, languages: BookTranslationSettings? = nil, detectedSource: ReadingLanguage? = nil, resuming: ReaderGenerationConsent? = nil, frozenText: String? = nil, frozenVoice: ChatVoiceReceipt? = nil, quickRequestID: String? = nil, frozenReference: ReaderMessageReference? = nil, frozenGuide: ChatGuideContext? = nil, preserveComposer: Bool = false) async {
        guard !generating, !loading else { return }
        guard action != "conversation" || preserveComposer || resuming != nil || canSubmitVoice else { error = L("语音识别尚未完成，原录音已保留。"); return }
        guard retry == nil || retry?.id == resuming?.id else { error = L("上一次请求的结果尚待确认，请先重试查看本次结果。"); return }
        error = nil; loading = true
        if action == "conversation" { preparingConversation = true }
        defer { loading = false; if action == "conversation" { preparingConversation = false } }
        let requestID = resuming?.id ?? quickRequestID ?? UUID().uuidString.lowercased()
        let keepsComposer = preserveComposer || resuming?.preserveComposer == true
        var body: [String: Any] = ["id": requestID, "passageId": passageID, "contentVersion": identity.contentVersion]
        if let languages {
            body["sourceLanguage"] = languages.resolvedSource(detected: detectedSource)?.rawValue
            body["targetLanguage"] = languages.targetLanguage.rawValue
        }
        if action == "conversation" {
            let restored = resuming.flatMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any] }
            let text = (restored?["text"] as? String ?? frozenText ?? question).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { error = L("写点什么，或说一句话。"); return }
            body["text"] = text; body["scopeRevision"] = scopeRevision
            if resuming == nil, let reference = keepsComposer ? frozenReference : pendingMessageReference {
                body["replyTo"] = ["turnId": reference.turnId, "role": reference.role]
            }
            if resuming == nil, let frozenGuide { body["guideContext"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(frozenGuide)) }
            if resuming == nil {
                let reactions = messageReactionTargets(contentVersion: identity.contentVersion)
                if !reactions.isEmpty { body["reactions"] = reactions }
            }
            if let restored { body = restored }
            if resuming == nil, let quote = selection, quote.anchor.passageID == passageID {
                guard let parts = quoteParts ?? ReaderChatQuotePart(quote, in: original).map({ [$0] }),
                      parts.first?.passageId == passageID,
                      let payload = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(parts)) else {
                    error = L("所选文字已变化，请重新选择后再提问。"); return
                }
                body["quote"] = ["kind": "leafhour-reading-quote", "schemaVersion": 1, "bookId": identity.bookID,
                    "contentVersion": identity.contentVersion, "chapterId": quote.anchor.chapterID, "parts": payload]
            }
        }
        let submittedReference: ReaderMessageReference?
        let submittedVoice: ChatVoiceReceipt?
        if action != "conversation" {
            submittedReference = nil
            submittedVoice = nil
        } else if resuming != nil {
            submittedReference = turns.first(where: { $0.id == requestID })?.replyTo ?? Self.readMessageReference(body["replyTo"])
            submittedVoice = Self.voiceReceipt(body["voice"])
        } else {
            submittedReference = keepsComposer ? frozenReference : pendingMessageReference
            submittedVoice = frozenVoice ?? (keepsComposer ? nil : pendingVoice)
        }
        if action == "conversation" {
            if let book = localConversationBook, identity.bookID == book.id {
                body.removeValue(forKey: "scopeRevision")
                let chapter = book.chapters.first { $0.passages.contains { $0.id == passageID } }
                if resuming == nil {
                    body["localBook"] = ["bookId": book.id, "title": book.title, "author": book.author, "contentVersion": book.sourceVersion,
                        "chapterId": chapter?.id ?? "", "chapterTitle": chapter?.title ?? "", "passageId": passageID, "original": String(original.prefix(6000))]
                    body["history"] = turns.flatMap { turn -> [[String: Any]] in
                        var user: [String: Any] = ["role": "user", "content": turn.question]
                        if let guide = turn.guideContext, guide.isResolved { user["guideContext"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(guide)) }
                        var messages = [user]
                        if let answer = turn.answer, turn.status == "completed" { messages.append(["role": "assistant", "content": answer]) }
                        return messages
                    }
                }
            }
            if let submittedVoice, body["voice"] == nil { body["voice"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(submittedVoice)) }
            do {
                let frozen = try JSONSerialization.data(withJSONObject: body)
                retry = ReaderGenerationConsent(id: requestID, title: L("发送消息"), explanation: "", path: conversationPath(identity.bookID), ownerID: identity.ownerID,
                    body: frozen, action: action, passageID: passageID, preparing: true, preserveComposer: keepsComposer)
                if !turns.contains(where: { $0.id == requestID }) {
                    let savedQuote = Self.readTurnQuote(body["quote"])
                    turns.append(ReaderConversationTurn(id: requestID, question: body["text"] as? String ?? "", answer: nil, status: "running", voice: submittedVoice, quote: savedQuote, replyTo: submittedReference, contentVersion: identity.contentVersion))
                } else if let index = turns.firstIndex(where: { $0.id == requestID }) { turns[index].status = "running" }
                if resuming == nil && !keepsComposer { question = ""; pendingVoice = nil; pendingMessageReference = nil }
                if !keepsComposer { chatQuoteRemoved = true; contextPinned = true }
                responseText = ""; responseStatus = L("正在连接…"); queueDraftSave()
                guard await flushConversationDraft() else { error = draftError; responseStatus = nil; return }
            } catch { self.error = error.localizedDescription; return }
        }
        do {
            let voice = submittedVoice ?? Self.voiceReceipt(body["voice"])
            if action == "conversation", let voice {
                guard let library else { throw LibraryError.invalid(L("录音尚未保存，请保留此页后重试。")) }
                let url = try await library.chatVoiceURL(voice, ownerID: identity.ownerID)
                let receipt = try await cloud.uploadChatVoice(voice, source: url, ownerID: identity.ownerID)
                body["voice"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt))
            }
            let sessionValue = try object(await cloud.data(path: "/api/auth/session", ownerID: identity.ownerID))
            guard (sessionValue["user"] as? [String: Any])?["id"] as? String == identity.ownerID else { throw LibraryError.invalid(L("账号已变化，请重新打开自己的书房。")) }
            let billing = sessionValue["billing"] as? [String: Any] ?? [:]
            let accountConversation = identity.bookID == Self.libraryChatID && action == "conversation"
            var explanation = accountConversation ? L("发送当前问题与对话，可按需查阅自己的书房和公开网络。") : action == "translation" ? L("只处理当前段落及必要的相邻上下文。直译和意译独立保存为 AI 草稿。") : L("发送当前问题与书内位置，沿用本书的对话。")
            if let languages {
                let locale = InterfaceLanguage.current().locale
                let source = languages.resolvedSource(detected: detectedSource)?.displayName(in: locale) ?? L("待选择")
                explanation += "\n" + source + " → " + languages.targetLanguage.displayName(in: locale)
            }
            if !accountConversation { explanation += L("\n\n原文：") + String(original.prefix(120)) }
            if billing["usagePolicy"] as? String == "beta" {
                explanation += L("\n\n内测期间不限制使用额度，不扣阅读点；仅统计实际用量。")
            }
            if billing["enabled"] as? Bool == true && billing["usagePolicy"] as? String != "beta" {
                let units = action == "translation" ? 1_000_000 : 4_000_000
                let prices = billing["prices"] as? [String: Int] ?? [:]
                guard billing["unitsPerPoint"] as? Int == 1_000_000, prices[action] == units else { throw LibraryError.invalid(L("阅读点价格已变化，请重新打开书房后再试。")) }
                let mode = billing["mode"] as? String ?? ""
                guard ["live", "test"].contains(mode) else { throw LibraryError.invalid(L("阅读点服务暂时无法核对。")) }
                let billingBookID = localConversationBook?.id == identity.bookID && action == "conversation" ? "__leafhour_local_chat__" : identity.bookID
                let quoteBody: [String: Any] = ["action": action, "bookId": billingBookID, "input": body]
                let quote = try object(await cloud.data(path: "/api/billing/quotes", method: "POST", body: JSONSerialization.data(withJSONObject: quoteBody), ownerID: identity.ownerID))
                let quotedScope = quote["scope"] as? [String: Any] ?? [:]
                guard let quoteID = quote["id"] as? String, !quoteID.isEmpty,
                      quote["ownerId"] as? String == identity.ownerID, quote["action"] as? String == action,
                      quote["units"] as? Int == units, quotedScope["bookId"] as? String == billingBookID,
                      quotedScope["requestId"] as? String == requestID, quotedScope["passageId"] as? String == passageID,
                      quotedScope["contentVersion"] as? String == identity.contentVersion,
                      languages == nil || (quotedScope["sourceLanguage"] as? String == body["sourceLanguage"] as? String && quotedScope["targetLanguage"] as? String == body["targetLanguage"] as? String) else { throw LibraryError.invalid(L("本次点数报价无法核对，尚未提交。")) }
                if let quotedMode = quote["mode"] as? String, quotedMode != mode { throw LibraryError.invalid(L("本次点数报价的模式已变化，尚未提交。")) }
                if let expiry = quote["expiresAt"] as? String {
                    let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                    var date = formatter.date(from: expiry)
                    if date == nil { formatter.formatOptions = [.withInternetDateTime]; date = formatter.date(from: expiry) }
                    guard let date, date > Date() else { throw LibraryError.invalid(L("本次点数报价已过期，尚未提交。")) }
                }
                body["billing"] = ["quoteId": quoteID, "idempotencyKey": UUID().uuidString.lowercased()]
                explanation += L("\n\n本次使用 \(units / 1_000_000) 阅读点，结果校验并保存后才消费；未完成的请求会停止，已保存结果按原请求核对，不会重复消费。")
                if mode == "test" { explanation += L("\n当前为沙盒点数，不涉及真实付款。") }
            }
            if action == "conversation" { explanation += scope == "library" ? L("\n当前查阅范围：自己的书房与网络。") : L("\n当前查阅范围：这本书。") }
            try Task.checkCancellation()
            let intent = ReaderGenerationConsent(id: requestID, title: action == "translation" ? L("翻译这一段") : L("向陪读提问"), explanation: explanation,
                path: action == "translation" ? bookPath(identity.bookID) + "/translate" : conversationPath(identity.bookID), ownerID: identity.ownerID,
                body: try JSONSerialization.data(withJSONObject: body), action: action, passageID: passageID, preserveComposer: keepsComposer)
            if action == "conversation" { loading = false; await perform(intent, cloud: cloud) }
            else { consent = intent }
        } catch is CancellationError { responseStatus = nil }
        catch {
            self.error = error.localizedDescription; responseStatus = nil
            if error is LibraryError || (error as? CloudRequestError).map(Self.definitivelyRejected) == true {
                // No generation was submitted; restore the draft without losing a newer edit.
                if keepsComposer {
                    // An explicit suggestion click owns its own immutable intent;
                    // an offline/auth rejection must not erase it or the composer.
                    if let index = turns.firstIndex(where: { $0.id == requestID }) { turns[index].status = "failed" }
                } else if identity.bookID == Self.libraryChatID, resuming != nil, composerHasDraft {
                    // Both messages must remain available when preflight rejects the older one.
                    if let index = turns.firstIndex(where: { $0.id == requestID }) { turns[index].status = "unsent" }
                    retry = nil
                } else {
                    if question.isEmpty { question = body["text"] as? String ?? "" }
                    if pendingVoice == nil { pendingVoice = submittedVoice ?? Self.voiceReceipt(body["voice"]) }
                    if pendingMessageReference == nil { pendingMessageReference = submittedReference }
                    chatQuoteRemoved = false
                    turns.removeAll { $0.id == requestID }; retry = nil
                }
            } else if let index = turns.firstIndex(where: { $0.id == requestID }) { turns[index].status = "failed" }
            queueDraftSave()
        }
    }
    private func streamEvent(_ event: CloudJSON, intent: ReaderGenerationConsent, cloud: CloudLibraryClient) async throws {
        guard event["id"].string == nil || event["id"].string == intent.id else { throw LibraryError.invalid(L("回答的消息归属不一致。")) }
        if event["type"].string == "progress", let sequence = event["sequence"].number, Int(sequence) > progressSequence {
            progressSequence = Int(sequence); responseText = event["text"].string ?? ""
            responseStatus = responseText.isEmpty ? L("正在查阅…") : L("正在回答…")
        }
        if event["type"].string == "tool_request" {
            guard intent.path == "/api/library/local-chat", let executor = localExecutor, let book = localConversationBook,
                  let callID = event["callId"].string, event["bookId"].string == book.id,
                  event["contentVersion"].string == book.sourceVersion, let name = event["name"].string,
                  await cloud.activeAccount()?.id == intent.ownerID else { throw LibraryError.invalid(L("本机工具请求的书籍或账号已变化。")) }
            responseStatus = L("正在查阅本机书籍…")
            let result = await executor.execute(name: name, args: event["args"])
            try Task.checkCancellation()
            _ = try await cloud.data(path: intent.path + "/" + component(intent.id) + "/tools/" + component(callID), method: "POST",
                body: CloudJSON.encode(["bookId": .string(book.id), "contentVersion": .string(book.sourceVersion), "result": result]), ownerID: intent.ownerID)
        }
    }
    private func recoverLocal(_ intent: ReaderGenerationConsent, cloud: CloudLibraryClient) async throws -> CloudJSON? {
        for _ in 0..<600 {
            let status: CloudJSON
            do { status = try CloudJSON.decode(await cloud.data(path: intent.path + "/" + component(intent.id), ownerID: intent.ownerID)) }
            catch let error as CloudRequestError where error.status == 404 { return nil }
            if status["turn"]["status"].string != "running" { return status["turn"] }
            for event in status["pendingTools"].array { try await streamEvent(event, intent: intent, cloud: cloud) }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw LibraryError.invalid(L("回答仍在处理中，可稍后重试查看。"))
    }
    func perform(_ intent: ReaderGenerationConsent, cloud: CloudLibraryClient?) async {
        guard !generating, let cloud else { return }
        if intent.preparing == true {
            if intent.path == conversationPath(Self.libraryChatID), intent.action == "conversation",
               intent.passageID == Self.libraryChatPassage {
                guard retry?.id == intent.id, retry?.preparing == true else { return }
                await prepareLibraryConversation(ownerID: intent.ownerID, cloud: cloud, resuming: intent)
                return
            }
            guard let context = chatContext else { error = L("请重新打开本次引用的书籍。"); return }
            await prepareRequest("conversation", identity: context.identity, passageID: intent.passageID, original: context.original, cloud: cloud, resuming: intent)
            return
        }
        if intent.action == "translation", let library, let localBookID {
            // The paragraph panel shares the same book as the automatic window.
            // Keep its confirmation from bypassing an unresolved durable intent.
            do {
                let input = try CloudJSON.decode(intent.body)
                let language = input["targetLanguage"].string.flatMap(ReadingLanguage.init(rawValue:)) ?? .zh
                let journals = try await library.readingTranslationJournals(bookID: localBookID, targetLanguage: language)
                let decoder = JSONDecoder()
                var runs = try journals.interrupted.map { try decoder.decode([ReaderTranslationRun].self, from: $0) } ?? []
                if let active = journals.active { runs.append(try decoder.decode(ReaderTranslationRun.self, from: active)) }
                guard !runs.contains(where: { run in
                    guard let pending = run.pending else { return false }
                    return pending.id != intent.id && pending.ownerID == intent.ownerID && pending.path == intent.path
                        && pending.passageID == intent.passageID && run.plan.contentVersion == input["contentVersion"].string
                        && (run.plan.sourceLanguage == nil || run.plan.sourceLanguage?.rawValue == input["sourceLanguage"].string)
                }) else {
                    consent = nil
                    error = L("这段已有翻译待核对，请在阅读翻译中重试。")
                    return
                }
                try Task.checkCancellation()
                guard !generating else { return }
            } catch is CancellationError { return }
            catch { consent = nil; self.error = error.localizedDescription; return }
        }
        let recovering = retry?.id == intent.id && retry?.preparing != true
        consent = nil; retry = intent; error = nil; generating = true; completedTranslation = nil; generationTerminalStatus = nil
        defer {
            if intent.action == "conversation", !responseText.isEmpty,
               let index = turns.firstIndex(where: { $0.id == intent.id && $0.status != "completed" }) {
                turns[index].partialReply = responseText
                responseText = ""
            }
            generating = false; responseStatus = nil; queueDraftSave()
            Task { await self.sendQuickVoiceDraft(cloud: cloud, includeRetainedDraft: false) }
        }
        progressSequence = 0; responseText = ""; responseStatus = L("正在回答…")
        if intent.action == "conversation", !(await flushConversationDraft()) { error = draftError; return }
        do {
            if intent.path == "/api/library/local-chat" {
                let request = try CloudJSON.decode(intent.body), context = request["localBook"]
                guard let book = localConversationBook, context["bookId"].string == book.id,
                      context["contentVersion"].string == book.sourceVersion,
                      let chapterID = context["chapterId"].string, let passageID = context["passageId"].string else {
                    throw LibraryError.invalid(L("本机原文版本已变化，请重新核对本次引用。"))
                }
                localExecutor = LocalReadingTools(book: book, chapterID: chapterID, passageID: passageID)
            }
            let data: Data
            if intent.action == "conversation" {
                let recovered = recovering && intent.path == "/api/library/local-chat" ? try await recoverLocal(intent, cloud: cloud) : nil
                let result: CloudJSON
                if let recovered { result = recovered }
                else { result = try await cloud.streamChat(path: intent.path, body: intent.body, ownerID: intent.ownerID) { [weak self] event in
                    try await self?.streamEvent(event, intent: intent, cloud: cloud)
                } }
                data = try JSONEncoder().encode(result)
            } else { data = try await cloud.data(path: intent.path, method: "POST", body: intent.body, ownerID: intent.ownerID) }
            let value = try object(data)
            try Task.checkCancellation()
            if intent.action == "translation" {
                guard value["id"] as? String == intent.passageID else { throw LibraryError.invalid(L("译文的来源暂时无法核对，尚未显示。")) }
                let request = try CloudJSON.decode(intent.body)
                let language = request["targetLanguage"].string.flatMap(ReadingLanguage.init(rawValue:)) ?? .zh
                if let context = translationContext,
                   context.identity.ownerID == intent.ownerID,
                   intent.path == bookPath(context.identity.bookID) + "/translate",
                   context.identity.contentVersion == request["contentVersion"].string,
                   context.passageID == intent.passageID, context.language == language {
                    translation = readTranslation(value, fallback: translation?.original ?? "", targetLanguage: language)
                }
                completedTranslation = try CloudJSON.decode(JSONSerialization.data(withJSONObject: value))
                if let library, let localBookID {
                    do { try await library.cacheCloudPassage(CloudJSON.decode(JSONSerialization.data(withJSONObject: value)), bookID: localBookID, targetLanguage: language) }
                    catch { self.error = L("译文已保存到云端，此设备的离线副本暂未更新。可以回书房重新同步。") }
                }
                retry = nil
            } else {
                guard value["id"] as? String == intent.id else { throw LibraryError.invalid(L("回答暂时无法核对，请重试查看本次结果。")) }
                let answer = value["answer"] as? [String: Any]
                let status = value["status"] as? String ?? "failed"
                let index = turns.firstIndex { $0.id == intent.id }
                let submitted = (try? JSONSerialization.jsonObject(with: intent.body)) as? [String: Any] ?? [:]
                let preview = responseText.isEmpty ? index.flatMap { turns[$0].partialReply } : responseText
                let partialReply = status == "completed" ? nil : preview
                let turn = ReaderConversationTurn(id: intent.id, question: value["text"] as? String ?? submitted["text"] as? String ?? "", answer: answer?["summary"] as? String, status: status,
                    voice: Self.voiceReceipt(value["voice"]) ?? index.flatMap { turns[$0].voice }, quote: Self.readTurnQuote(value["quote"]) ?? index.flatMap { turns[$0].quote },
                    replyTo: Self.readMessageReference(value["replyTo"]) ?? index.flatMap { turns[$0].replyTo },
                    contentVersion: value["contentVersion"] as? String ?? submitted["contentVersion"] as? String ?? index.flatMap { turns[$0].contentVersion },
                    sourceRefs: Self.sourceReferences(answer?["sourceRefs"]), readingSources: Self.accountReadingSources(value["activity"]), generatedImages: Self.generatedImages(value["images"] ?? answer?["images"]), followUps: Self.suppliedFollowUps(answer?["followUps"]), guideContext: Self.readGuideContext(value["guideContext"]),
                    partialReply: partialReply)
                if let index { turns[index] = turn } else { turns.append(turn) }
                responseText = ""
                if status == "running" { error = L("回答仍在处理中，可稍后重试查看本次结果。"); return }
                finishConversationReceipt(intent, status: status, serverError: value["error"] as? String)
            }
        } catch is CancellationError { }
        catch {
            if let index = turns.firstIndex(where: { $0.id == intent.id }) { turns[index].status = "failed" }
            if let rejection = error as? CloudRequestError,
               let status = rejection.billingOperationStatus, ["not_started", "released", "cancelled", "reversed"].contains(status) {
                generationTerminalStatus = status
            }
            if let rejection = error as? CloudRequestError, Self.definitivelyRejected(rejection) {
                retry = nil
                if intent.action == "conversation", intent.preserveComposer != true {
                    if intent.path == conversationPath(Self.libraryChatID), composerHasDraft {
                        if let index = turns.firstIndex(where: { $0.id == intent.id }) { turns[index].status = "unsent" }
                    } else {
                        if question.isEmpty, let submitted = (try? JSONSerialization.jsonObject(with: intent.body)) as? [String: Any] {
                            question = submitted["text"] as? String ?? ""
                        }
                        if pendingMessageReference == nil { pendingMessageReference = turns.first { $0.id == intent.id }?.replyTo }
                    }
                }
                self.error = error.localizedDescription + L("\n请更新当前段落或查阅范围后重新准备，你的问题仍保留。")
            } else { self.error = error.localizedDescription + L("\n可重试查看本次结果，不会另建同一请求。") }
        }
    }
    func cancelConversation(cloud: CloudLibraryClient?) async {
        guard generating, let intent = retry, intent.action == "conversation", let cloud else { return }
        answerAudioStopRevision &+= 1
        do {
            _ = try await cloud.data(path: intent.path + "/" + component(intent.id) + "/cancel", method: "POST", body: Data("{}".utf8), ownerID: intent.ownerID)
        } catch { self.error = L("暂时无法确认是否已停止，消息仍保留。") }
    }
    private static func definitivelyRejected(_ error: CloudRequestError) -> Bool {
        if ["not_started", "released", "cancelled", "reversed"].contains(error.billingOperationStatus ?? "") { return true }
        return [400, 401, 403, 404, 405, 410, 412, 413, 415, 422, 429].contains(error.status)
    }
}
