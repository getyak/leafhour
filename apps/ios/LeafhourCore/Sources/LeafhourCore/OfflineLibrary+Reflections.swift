import Foundation

/// One atomic journal outside book packages. Removing a download or a source
/// cannot remove a reflection, strand its draft or turn a local item into an upload.
public struct ReflectionSnapshot: Codable, Sendable, Equatable {
    public fileprivate(set) var items: [ReadingReflection] = []
    public fileprivate(set) var pending: [ReflectionMutation] = []
    public fileprivate(set) var drafts: [ReflectionMutation] = []
    fileprivate var localIDs = Set<String>()

    public init() {}
    public func isLocal(_ id: String) -> Bool { localIDs.contains(id) }

    fileprivate mutating func removeDraft(_ id: String) {
        drafts.removeAll { $0.id == id }
        if !items.contains(where: { $0.id == id }) { localIDs.remove(id) }
    }
    fileprivate mutating func apply(_ change: ReflectionMutation, localOnly: Bool) throws {
        let now = Date().ISO8601Format(.init(includingFractionalSeconds: true))
        let error = LibraryError.invalid("无法核对这条思考记录，原有内容仍保留。")
        guard UUID(uuidString: change.id) != nil, change.text.utf16.count <= 12_000,
              (change.excerpt?.utf16.count ?? 0) <= 12_000, (change.question?.utf16.count ?? 0) <= 12_000,
              (change.quote?.utf16.count ?? 0) <= 12_000 else { throw error }
        if let existing = items.first(where: { $0.id == change.target }), isLocal(change.target) == localOnly,
           change.action != "revisit", change.confirms(existing) { return }
        if change.action == "create" {
            guard let book = change.bookId, !book.isEmpty, let version = change.contentVersion, !version.isEmpty,
                  let source = change.sourceKind, !source.isEmpty, !change.text.isEmpty || change.excerpt?.isEmpty == false,
                  !items.contains(where: { $0.id == change.id }) else { throw error }
            items.insert(ReadingReflection(id: change.id, bookId: book, contentVersion: version,
                passageId: change.passageId, sourceKind: source, sourceId: change.sourceId,
                excerpt: change.excerpt, question: change.question, sourceLayer: change.sourceLayer,
                quote: change.quote, text: change.text, origin: "user",
                createdAt: now, updatedAt: now, revisit: change.revisit ?? true, entries: []), at: 0)
            if localOnly { localIDs.insert(change.id) }
        } else {
            guard let index = items.firstIndex(where: { $0.id == change.target }), isLocal(change.target) == localOnly,
                  change.bookId == nil || change.bookId == items[index].bookId else { throw error }
            var item = items[index]
            if change.action == "append", !change.text.isEmpty, !item.history.contains(where: { $0.id == change.id }) {
                item.entries.append(.init(id: change.id, text: change.text, origin: "user", createdAt: now))
            } else if change.action == "revisit", let flag = change.revisit {
                item.revisit = flag
            } else { throw error }
            item.updatedAt = now
            items.remove(at: index)
            items.insert(item, at: 0)
        }
        if !localOnly { pending.append(change) }
    }

    /// A response received after a later edit must not hide the pending edit.
    fileprivate mutating func merge(_ incoming: [ReadingReflection]) {
        let outstanding = Set(pending.map(\.target))
        var positions = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.element.id, $0.offset) })
        for item in incoming where !isLocal(item.id) && !outstanding.contains(item.id) {
            if let index = positions[item.id] {
                let cached = items[index]
                guard item.bookId == cached.bookId, item.contentVersion == cached.contentVersion,
                      Set(cached.entries.map(\.id)).isSubset(of: Set(item.entries.map(\.id))) else { continue }
                items[index] = item
            } else {
                positions[item.id] = items.count
                items.append(item)
            }
        }
        items.sort { $0.updatedAt > $1.updatedAt }
    }
}

public extension OfflineLibrary {
    private func reflectionFile(ownerID: String?) throws -> URL {
        let expected: LibraryScope
        if let ownerID {
            guard let id = UUID(uuidString: ownerID) else { throw LibraryError.invalid("账号标识无效。") }
            expected = .account(id)
        } else { expected = .device }
        guard root.lastPathComponent == expected.folder else { throw LibraryError.invalid("思考记录不属于这间书房。") }
        return root.appendingPathComponent("reflections-v1.json")
    }

    func reflectionSnapshot(ownerID: String?) throws -> ReflectionSnapshot {
        let file = try reflectionFile(ownerID: ownerID)
        guard Disk.fm.fileExists(atPath: file.path) else { return ReflectionSnapshot() }
        let snapshot = try Disk.read(ReflectionSnapshot.self, from: file)
        guard Set(snapshot.items.map(\.id)).count == snapshot.items.count else { throw LibraryError.invalid("思考记录重复。") }
        return snapshot
    }

    func saveReflectionDraft(_ draft: ReflectionMutation, ownerID: String?, localOnly: Bool) throws {
        var state = try reflectionSnapshot(ownerID: ownerID)
        guard ownerID != nil || localOnly else { throw LibraryError.invalid("本机草稿不能同步。") }
        // A delayed final keystroke must not resurrect an already committed draft.
        if state.items.contains(where: { $0.id == draft.id || $0.entries.contains(where: { $0.id == draft.id }) }) { return }
        state.removeDraft(draft.id)
        if !draft.text.isEmpty {
            state.drafts.insert(draft, at: 0)
            if localOnly { state.localIDs.insert(draft.id) }
        }
        try Disk.write(state, to: reflectionFile(ownerID: ownerID))
    }

    func discardReflectionDraft(_ id: String, ownerID: String?) throws {
        var state = try reflectionSnapshot(ownerID: ownerID)
        state.removeDraft(id)
        try Disk.write(state, to: reflectionFile(ownerID: ownerID))
    }

    @discardableResult
    func recordReflection(_ mutation: ReflectionMutation, ownerID: String?, localOnly: Bool) throws -> ReflectionSnapshot {
        var state = try reflectionSnapshot(ownerID: ownerID)
        guard ownerID != nil || localOnly,
              !state.drafts.contains(where: { $0.id == mutation.id }) || state.isLocal(mutation.id) == localOnly else {
            throw LibraryError.invalid("这条思考记录不属于当前书房。")
        }
        var change = mutation
        change.text = change.text.trimmingCharacters(in: .whitespacesAndNewlines)
        state.removeDraft(change.id)
        try state.apply(change, localOnly: localOnly)
        try Disk.write(state, to: reflectionFile(ownerID: ownerID))
        return state
    }

    /// Preserve independent books if one source is no longer available. The
    /// same UUID remains queued on timeout, invalid receipt or interrupted write.
    @discardableResult
    func syncReflections(ownerID: String, client: CloudLibraryClient) async throws -> ReflectionSnapshot {
        let file = try reflectionFile(ownerID: ownerID)
        guard !syncingReflections else { return try reflectionSnapshot(ownerID: ownerID) }
        syncingReflections = true
        defer { syncingReflections = false }
        var blocked = Set<String>()
        var failure: Error?
        while true {
            while let change = try reflectionSnapshot(ownerID: ownerID).pending.first(where: { !blocked.contains($0.target) }) {
                try Task.checkCancellation()
                do {
                    let receipt = try await client.saveReflection(change, ownerID: ownerID)
                    var latest = try reflectionSnapshot(ownerID: ownerID)
                    latest.pending.removeAll { $0 == change }
                    latest.merge([receipt])
                    try Disk.write(latest, to: file)
                } catch let error as CloudRequestError where [400, 403, 404, 409, 422].contains(error.status) {
                    failure = error
                    blocked.insert(change.target)
                }
            }
            let fresh = try await client.reflections(ownerID: ownerID)
            var latest = try reflectionSnapshot(ownerID: ownerID)
            latest.merge(fresh)
            try Disk.write(latest, to: file)
            if latest.pending.contains(where: { !blocked.contains($0.target) }) { continue }
            if let failure { throw failure }
            return latest
        }
    }
}
