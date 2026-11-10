import Foundation
import CryptoKit
import Darwin

public enum NaturalNarrationCancellation: Sendable, Equatable {
    case confirmed
    case unknown
}

/// No source text, audio, credentials or inferred completion time belongs here.
struct NaturalNarrationPendingRequest: Codable, Equatable, Sendable {
    let ownerID: String
    let bookID: String
    let requestID: UUID
    let bookEdition: Bool?
    init(ownerID: String, bookID: String, requestID: UUID, bookEdition: Bool? = nil) throws {
        guard let owner = UUID(uuidString: ownerID), !bookID.isEmpty, bookID.count <= 128,
              bookID.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_")).contains($0) }) else {
            throw NaturalNarrationRequestJournal.unavailable()
        }
        self.ownerID = owner.uuidString.lowercased(); self.bookID = bookID; self.requestID = requestID; self.bookEdition = bookEdition
    }
    var cancellationPath: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return "/api/library/books/" + (bookID.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
            + (bookEdition == true ? "/audio/editions/requests/" : "/audio/requests/") + requestID.uuidString.lowercased() + "/cancel"
    }
}

/// Owned exclusively by CloudLibraryClient's actor. A client without a directory
/// is deliberately memory-only for isolated fixtures; the application passes one.
struct NaturalNarrationRequestJournal {
    private struct Envelope: Codable {
        let version: Int
        let request: NaturalNarrationPendingRequest?
        private enum CodingKeys: String, CodingKey { case version, request }
        init(request: NaturalNarrationPendingRequest?) { version = 1; self.request = request }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard values.contains(.request) else { throw NaturalNarrationRequestJournal.unavailable() }
            version = try values.decode(Int.self, forKey: .version)
            request = try values.decodeIfPresent(NaturalNarrationPendingRequest.self, forKey: .request)
        }
        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(version, forKey: .version)
            if let request { try values.encode(request, forKey: .request) }
            else { try values.encodeNil(forKey: .request) }
        }
    }
    private let directory: URL?
    private let originNamespace: String
    private var memory: [String: NaturalNarrationPendingRequest] = [:]

    init(directory: URL?, origin: URL) {
        self.directory = directory
        var parts = URLComponents()
        parts.scheme = origin.scheme?.lowercased(); parts.host = origin.host?.lowercased()
        if let port = origin.port, !(parts.scheme == "https" && port == 443), !(parts.scheme == "http" && port == 80) { parts.port = port }
        originNamespace = SHA256.hash(data: Data((parts.string ?? "invalid-origin").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func pending(ownerID: String) throws -> NaturalNarrationPendingRequest? {
        guard let owner = UUID(uuidString: ownerID)?.uuidString.lowercased() else { throw Self.unavailable() }
        guard let file = file(ownerID: owner) else { return memory[owner] }
        do {
            let bytes: Data
            do { bytes = try Data(contentsOf: file) }
            catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                if let known = memory[owner] { return known }
                // Successful clearing always leaves an explicit null envelope.
                // An existing owner directory without that file is lost state,
                // not proof that no paid request was submitted before restart.
                guard !FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else { throw Self.unavailable() }
                return nil
            }
            let envelope = try JSONDecoder().decode(Envelope.self, from: bytes)
            guard envelope.version == 1 else { throw Self.unavailable() }
            if let request = envelope.request {
                guard request.ownerID == owner,
                      try NaturalNarrationPendingRequest(ownerID: request.ownerID, bookID: request.bookID, requestID: request.requestID, bookEdition: request.bookEdition) == request else { throw Self.unavailable() }
            }
            // A failed clearing write or an externally missing file cannot
            // erase the original key that this live client already knows.
            return envelope.request ?? memory[owner]
        } catch { throw Self.unavailable() }
    }

    mutating func record(_ request: NaturalNarrationPendingRequest) throws {
        if let old = try pending(ownerID: request.ownerID) {
            guard old == request else { throw Self.unavailable() }
            return
        }
        try persist(request, ownerID: request.ownerID)
        memory[request.ownerID] = request
    }

    mutating func remove(_ request: NaturalNarrationPendingRequest) throws {
        guard try pending(ownerID: request.ownerID) == request else { throw Self.unavailable() }
        // Write an explicit empty envelope rather than treating a missing or
        // damaged file as a successful cancellation. Update memory last.
        try persist(nil, ownerID: request.ownerID)
        memory.removeValue(forKey: request.ownerID)
    }

    private func file(ownerID: String) -> URL? {
        directory?.appendingPathComponent(originNamespace, isDirectory: true)
            .appendingPathComponent(ownerID, isDirectory: true).appendingPathComponent("pending.json")
    }
    private func persist(_ request: NaturalNarrationPendingRequest?, ownerID: String) throws {
        guard let directory, let file = file(ownerID: ownerID) else { return }
        do {
            let folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(Envelope(request: request)).write(to: file, options: .atomic)
            let handle = try FileHandle(forWritingTo: file)
            do { try handle.synchronize(); try handle.close() }
            catch { try? handle.close(); throw error }
            // Also persist newly created owner/origin directory entries.
            for parent in [folder, folder.deletingLastPathComponent(), directory, directory.deletingLastPathComponent()] {
                let descriptor = open(parent.path, O_RDONLY)
                guard descriptor >= 0 else { throw Self.unavailable() }
                let result = fsync(descriptor); close(descriptor)
                guard result == 0 else { throw Self.unavailable() }
            }
        } catch { throw Self.unavailable() }
    }
    static func unavailable() -> CloudRequestError {
        CloudRequestError(status: 409, message: "上一段自然朗读的请求尚未核对，已暂停新的云端生成。可重试核对，或切换系统声音。")
    }
}
