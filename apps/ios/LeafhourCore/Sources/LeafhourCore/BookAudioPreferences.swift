import Foundation

extension CloudLibraryClient {
    public func bookAudioPreferences(ownerID: String) async throws -> Bool {
        try await bookAudioPreferenceRequest(ownerID: ownerID)
    }
    @discardableResult public func setBookAudioPreferences(autoPrepareFirstChapter: Bool, ownerID: String) async throws -> Bool {
        try await bookAudioPreferenceRequest(ownerID: ownerID, enabled: autoPrepareFirstChapter)
    }
    private func bookAudioPreferenceRequest(ownerID: String, enabled: Bool? = nil) async throws -> Bool {
        let marker = try readingDownloadGeneration(ownerID: ownerID)
        let body = try enabled.map { try CloudJSON.encode(["autoPrepareFirstChapter": .bool($0)]) }
        let value = try CloudJSON.decode(await data(path: "/api/account/book-audio-preferences", method: enabled == nil ? "GET" : "POST", body: body, ownerID: ownerID))
        try validateReadingDownload(ownerID: ownerID, generation: marker)
        guard case .bool(let saved) = value["autoPrepareFirstChapter"], enabled == nil || saved == enabled else {
            throw CloudRequestError(status: 502, message: "首章声音的准备设置尚未确认，请稍后重试。")
        }
        return saved
    }
}
