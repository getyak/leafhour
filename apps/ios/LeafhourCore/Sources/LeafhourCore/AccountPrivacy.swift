import Foundation

public struct AccountPrivacy: Codable, Equatable, Sendable {
    public static let currentRevision = "2026-11-10"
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
    private enum CodingKeys: String, CodingKey { case revision, grants, deletion, stateVersion }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        revision = try values.decode(String.self, forKey: .revision)
        grants = try values.decode(Grants.self, forKey: .grants)
        deletion = try values.decodeIfPresent(AccountDeletionReceipt.self, forKey: .deletion)
        stateVersion = try values.decodeIfPresent(Int.self, forKey: .stateVersion) ?? 0
    }
    public var grants: Grants
    public let deletion: AccountDeletionReceipt?
    public var permitsReadingAI: Bool { revision == Self.currentRevision && grants.readingAI && deletion == nil }
}
public struct AccountDeletionReceipt: Codable, Equatable, Sendable {
    public let requestId: String
    public let status: String
    public let requestedAt: String
    public let completeBy: String
}
extension CloudLibraryClient {
    public func accountPrivacy(ownerID: String) async throws -> AccountPrivacy {
        try JSONDecoder().decode(AccountPrivacy.self, from: await data(path: "/api/account/privacy", ownerID: ownerID))
    }
    public func saveAccountPrivacy(_ grants: AccountPrivacy.Grants, stateVersion: Int, ownerID: String) async throws -> AccountPrivacy {
        struct Choice: Encodable { let revision: String; let grants: AccountPrivacy.Grants; let stateVersion: Int }
        return try JSONDecoder().decode(AccountPrivacy.self, from: await data(path: "/api/account/privacy", method: "POST", body: JSONEncoder().encode(Choice(revision: AccountPrivacy.currentRevision, grants: grants, stateVersion: stateVersion)), ownerID: ownerID))
    }
    public func requestAccountDeletion(ownerID: String) async throws -> AccountDeletionReceipt {
        try JSONDecoder().decode(AccountDeletionReceipt.self, from: await data(path: "/api/account/deletion", method: "POST", body: CloudJSON.encode(["confirm": .bool(true)]), ownerID: ownerID))
    }
}
