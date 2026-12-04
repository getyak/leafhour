import Foundation

public struct AccountPrivacy: Codable, Equatable, Sendable {
    public static let currentRevision = "2026-11-10"
    public static let volcengineSpeechDisclosure = "2026-12-03-volcengine-speech"
    public struct Grants: Codable, Equatable, Sendable {
        public var readingAI: Bool = false
        public var speech: Bool = false
        public var transcription: Bool = false
        public init(readingAI: Bool = false, speech: Bool = false, transcription: Bool = false) {
            self.readingAI = readingAI; self.speech = speech; self.transcription = transcription
        }
    }
    public let revision: String
    public let stateVersion: Int
    public let speechDisclosure: String?
    public let readingRecords: Bool?
    private enum CodingKeys: String, CodingKey { case revision, grants, deletion, stateVersion, speechDisclosure, readingRecords }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        revision = try values.decode(String.self, forKey: .revision)
        grants = try values.decode(Grants.self, forKey: .grants)
        deletion = try values.decodeIfPresent(AccountDeletionReceipt.self, forKey: .deletion)
        stateVersion = try values.decodeIfPresent(Int.self, forKey: .stateVersion) ?? 0
        speechDisclosure = try values.decodeIfPresent(String.self, forKey: .speechDisclosure)
        readingRecords = try values.decodeIfPresent(Bool.self, forKey: .readingRecords)
    }
    public var grants: Grants
    public let deletion: AccountDeletionReceipt?
    public var permitsReadingAI: Bool { revision == Self.currentRevision && grants.readingAI && deletion == nil }
    public var grantsForEnablingSpeech: Grants? {
        guard revision == Self.currentRevision, deletion == nil,
              speechDisclosure == nil || speechDisclosure == Self.volcengineSpeechDisclosure else { return nil }
        var choice = grants
        choice.speech = true
        return choice
    }
}
public struct AccountDeletionReceipt: Codable, Equatable, Sendable {
    public let requestId: String
    public let status: String
    public let requestedAt: String
    public let completeBy: String
}

public struct LiveVoicePrivacy: Codable, Equatable, Sendable {
    public static let currentRevision = "2026-11-25-live-voice-v1"
    public let revision: String
    public let allowed: Bool
    public let stateVersion: Int
}

extension CloudLibraryClient {
    public func accountPrivacy(ownerID: String) async throws -> AccountPrivacy {
        try JSONDecoder().decode(AccountPrivacy.self, from: await data(path: "/api/account/privacy", ownerID: ownerID))
    }
    public func saveAccountPrivacy(_ grants: AccountPrivacy.Grants, stateVersion: Int, ownerID: String,
                                   speechDisclosure: String? = nil, readingRecords: Bool? = nil) async throws -> AccountPrivacy {
        struct Choice: Encodable {
            let revision: String
            let grants: AccountPrivacy.Grants
            let stateVersion: Int
            let speechDisclosure: String?
            let readingRecords: Bool?
        }
        let choice = Choice(revision: AccountPrivacy.currentRevision, grants: grants, stateVersion: stateVersion,
                            speechDisclosure: speechDisclosure, readingRecords: readingRecords)
        let value = try JSONDecoder().decode(AccountPrivacy.self, from: await data(path: "/api/account/privacy", method: "POST",
            body: JSONEncoder().encode(choice), ownerID: ownerID))
        if let readingRecords, value.readingRecords != readingRecords {
            throw LibraryError.invalid(InterfaceCopy.text("本次更改尚未全部保存，请保留此页并重试。"))
        }
        return value
    }
    public func liveVoicePrivacy(ownerID: String) async throws -> LiveVoicePrivacy? {
        do {
            let value = try JSONDecoder().decode(LiveVoicePrivacy.self, from: await data(path: "/api/account/live-voice-privacy", ownerID: ownerID, timeout: 15))
            // Only offer a grant for the disclosure supported by this client.
            return value.revision == LiveVoicePrivacy.currentRevision && value.stateVersion >= 0 ? value : nil
        } catch let error as CloudRequestError where [404, 405].contains(error.status) {
            return nil
        }
    }

    public func saveLiveVoicePrivacy(_ allowed: Bool, stateVersion: Int, ownerID: String) async throws -> LiveVoicePrivacy {
        let selection = LiveVoicePrivacy(revision: LiveVoicePrivacy.currentRevision, allowed: allowed, stateVersion: stateVersion)
        let value = try JSONDecoder().decode(LiveVoicePrivacy.self, from: await data(path: "/api/account/live-voice-privacy", method: "POST",
            body: JSONEncoder().encode(selection), ownerID: ownerID, timeout: 15))
        guard value.revision == selection.revision, value.allowed == selection.allowed, value.stateVersion > stateVersion else {
            throw LibraryError.invalid(InterfaceCopy.text("本次更改尚未全部保存，请保留此页并重试。"))
        }
        return value
    }
    public func requestAccountDeletion(ownerID: String) async throws -> AccountDeletionReceipt {
        try JSONDecoder().decode(AccountDeletionReceipt.self, from: await data(path: "/api/account/deletion", method: "POST", body: CloudJSON.encode(["confirm": .bool(true)]), ownerID: ownerID))
    }
}

public struct AccountReadingSource: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case history = "reading_history"
        case stats = "reading_stats"
        case progress = "book_progress"
    }

    public let kind: Kind
    private let path: String
    public let dateRange: String
    public var id: String { kind.rawValue + path + dateRange }

    public func url(relativeTo baseURL: URL) -> URL? {
        guard let expected = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              path.utf8.count <= 500, let relative = URLComponents(string: path),
              relative.host == nil, relative.scheme == nil,
              relative.path == "/read" || relative.path == "/library",
              let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
              let actual = URLComponents(url: url, resolvingAgainstBaseURL: false),
              actual.host == expected.host, actual.scheme == expected.scheme, actual.port == expected.port else { return nil }
        return url
    }

    public static func receipts(_ activity: [CloudJSON]) -> [Self] {
        var seen = Set<String>()
        return activity.compactMap { result in
            guard result["status"].string == "completed", let tag = result["recordSource"].string,
                  let kind = Kind(rawValue: tag), let path = result["recordSourceUrl"].string else { return nil }
            let range = [result["recordFrom"].string, result["recordTo"].string]
                .compactMap { $0 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                .joined(separator: " – ")
            let dateRange = [range, result["recordTimeZone"].string ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            let receipt = Self(kind: kind, path: path, dateRange: dateRange)
            return seen.insert(receipt.id).inserted ? receipt : nil
        }
    }
}
