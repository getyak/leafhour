import Foundation

extension CloudLibraryClient {
  /// A requested offset may land inside a stable block. Delivered ranges are
  /// the actual canonical block ranges in expectedText, including that snap.
  func streamBookAudioEdition(
    _ selection: NaturalNarrationSelection, requestID: UUID, layer: String,
    onClip: @escaping @Sendable (NaturalNarrationClip) async throws -> Void
  ) async throws {
    let owner = selection.identity.ownerID
    let marker = try readingDownloadGeneration(ownerID: selection.identity.ownerID)
    guard selection.editionSourceText != nil,
      ["original", "literal", "interpretive"].contains(layer),
      !selection.expectedText.isEmpty, selection.sourceRange.location >= 0,
      selection.sourceRange.length > 0,
      NSMaxRange(selection.sourceRange) == selection.expectedText.utf16.count
    else { throw Self.bookAudioMismatch() }
    let gate = try NaturalNarrationPendingRequest(
      ownerID: owner, bookID: selection.identity.bookID, requestID: requestID, bookEdition: true)
    guard naturalNarrationOwnersInFlight[gate.ownerID] == nil else {
      throw NaturalNarrationRequestJournal.unavailable()
    }
    naturalNarrationOwnersInFlight[gate.ownerID] = requestID
    defer {
      naturalNarrationOwnersInFlight.removeValue(forKey: gate.ownerID)
      naturalNarrationRetiredRequests.remove(requestID)
    }
    let saved = bookAudioDownloads.saved(selection, layer: layer)
    let start = selection.sourceRange.location
    // Play a bounded saved chain without a network dependency. Its actual
    // end becomes the next request anchor; missing future audio stays missing.
    if let chain = try? Self.bookAudioChain(saved, selection: selection, from: start),
      chain.prefix(4).allSatisfy({ bookAudioDownloads.bytes($0, ownerID: owner) != nil })
    {
      for row in chain.prefix(4) {
        try validateReadingDownload(ownerID: owner, generation: marker)
        try Self.validateBookAudioAsset(row)
        guard let bytes = bookAudioDownloads.bytes(row, ownerID: owner) else {
          throw Self.bookAudioMismatch()
        }
        try await onClip(Self.bookAudioClip(row, bytes: bytes))
        try validateReadingDownload(ownerID: owner, generation: marker)
      }
      return
    }
    if let pending = try naturalNarrationJournal.pending(ownerID: owner) {
      guard await cancelNaturalNarrationRequest(pending, authenticatedOwnerID: owner) == .confirmed
      else { throw NaturalNarrationRequestJournal.unavailable() }
      try validateReadingDownload(ownerID: owner, generation: marker)
    }
    let path = selection.path + "editions/"
    let key = requestID
    let request = gate
    let from = start
    try naturalNarrationJournal.record(request)
    do {
      _ = try await withTaskCancellationHandler {
        var input: [String: CloudJSON] = [
          "contentVersion": .string(selection.identity.contentVersion),
          "chapterId": .string(selection.chapterID),
          "variant": .string(layer), "scope": .string("window"),
          "throughPassageId": .string(selection.passageID),
          "from": .object([
            "passageId": .string(selection.passageID), "start": .number(Double(from)),
          ]),
          "idempotencyKey": .string(key.uuidString.lowercased()),
        ]
        if layer != "original", let language = selection.targetLanguage {
          input["targetLanguage"] = .string(language)
        }
        var value = try CloudJSON.decode(
          await data(
            path: path + "prepare", method: "POST", body: CloudJSON.encode(input), ownerID: owner))
        try validateReadingDownload(ownerID: owner, generation: marker)
        if value["status"].string == "cancelled",
          value["idempotencyKey"].string == key.uuidString.lowercased()
        {
          try naturalNarrationJournal.remove(request)
          throw CancellationError()
        }
        guard let job = value["id"].string, Self.bookAudioComponent(job),
          let edition = value["editionId"].string,
          Self.bookAudioComponent(edition)
        else { throw Self.bookAudioMismatch() }
        let expected = value["clips"].array
        guard !expected.isEmpty, expected.count <= 12 else { throw Self.bookAudioMismatch() }
        // Validate the selected passage before downloading any bytes.
        let relevant = try Self.bookAudioChain(expected, selection: selection, from: from)
        guard relevant.count == expected.count else { throw Self.bookAudioMismatch() }
        guard let last = relevant.last, let end = last["end"].number, end > Double(from) else {
          throw Self.bookAudioMismatch()
        }
        var delivered = Set<String>()
        var lastProgress = Date()
        while true {
          try validateReadingDownload(ownerID: owner, generation: marker)
          guard !naturalNarrationRetiredRequests.contains(requestID),
            value["bookId"].string == selection.identity.bookID,
            value["contentVersion"].string == selection.identity.contentVersion,
            value["id"].string == job,
            value["editionId"].string == edition,
            value["idempotencyKey"].string == key.uuidString.lowercased(),
            value["variant"].string == layer,
            selection.editionModel == nil || value["model"].string == selection.editionModel,
            selection.editionVoiceID == nil || value["voice"].string == selection.editionVoiceID,
            layer == "original" || value["targetLanguage"].string == selection.targetLanguage
          else { throw Self.bookAudioMismatch() }
          let rows = value["clips"].array
          guard rows.count == expected.count else { throw Self.bookAudioMismatch() }
          for (actual, original) in zip(rows, expected) {
            guard
              [
                "id", "chapterId", "passageId", "start", "end", "text", "sourceHash",
                "textRepresentation",
              ].allSatisfy({ actual[$0] == original[$0] })
            else { throw Self.bookAudioMismatch() }
          }
          for original in relevant {
            guard let row = rows.first(where: { $0["id"] == original["id"] }),
              let id = row["id"].string, !delivered.contains(id)
            else { continue }
            guard row["status"].string == "ready" else { break }
            var stored = row.object
            stored["editionId"] = .string(edition)
            stored["provider"] = value["provider"]
            stored["model"] = value["model"]
            let clip = CloudJSON.object(stored)
            try Self.validateBookAudioAsset(clip)
            let bytes: Data
            if let saved = bookAudioDownloads.bytes(clip, ownerID: owner) {
              bytes = saved
            } else {
              bytes = try await data(path: path + edition + "/clips/" + id, ownerID: owner)
            }
            try validateReadingDownload(ownerID: owner, generation: marker)
            guard clip["bytes"].number == Double(bytes.count),
              BookAudioDownloadStore.hash(bytes) == clip["sha256"].string
            else { throw Self.bookAudioMismatch() }
            try bookAudioDownloads.save(bytes, clip: clip, selection: selection, layer: layer)
            try await onClip(Self.bookAudioClip(clip, bytes: bytes))
            try validateReadingDownload(ownerID: owner, generation: marker)
            delivered.insert(id)
            lastProgress = Date()
          }
          if value["status"].string == "ready", delivered.count == relevant.count {
            try naturalNarrationJournal.remove(request)
            return Int(end)
          }
          guard ["pending", "queued", "generating"].contains(value["status"].string ?? ""),
            Date().timeIntervalSince(lastProgress) < 120
          else {
            let blocked = rows.first { $0["status"].string != "ready" }
            if blocked?["error"]["code"].string == "insufficient_credits" {
              throw CloudRequestError(status: 402, message: "朗读制作额度不足。")
            }
            let fallback = delivered.isEmpty
              ? InterfaceCopy.text("这次声音制作未能确认，请稍后核对。")
              : InterfaceCopy.text("已听到当前准备的位置。声音仍保留，可稍后重试或继续阅读。")
            throw CloudRequestError(status: 503, message: value["error"]["message"].string ?? fallback)
          }
          try await Task.sleep(for: .milliseconds(350))
          value = try CloudJSON.decode(await data(path: path + "jobs/" + job, ownerID: owner))
        }
      } onCancel: {
        Task { await self.cancelNaturalNarrationRequest(request, authenticatedOwnerID: owner) }
      }
    } catch {
      if (try? naturalNarrationJournal.pending(ownerID: owner)) == request {
        let cancellation = Task {
          await self.cancelNaturalNarrationRequest(request, authenticatedOwnerID: owner)
        }
        _ = await cancellation.value
      }
      throw error
    }
  }
  private static func bookAudioChain(
    _ clips: [CloudJSON], selection: NaturalNarrationSelection, from start: Int
  ) throws -> [CloudJSON] {
    let sourceHash = BookAudioDownloadStore.hash(Data((selection.editionSourceText ?? "").utf8))
    let text = selection.expectedText as NSString
    let rows = clips.filter {
      $0["chapterId"].string == selection.chapterID && $0["passageId"].string == selection.passageID
    }
    var result: [CloudJSON] = []
    var cursor = start
    for row in rows {
      guard let id = row["id"].string, bookAudioComponent(id), let begin = row["start"].number,
        let end = row["end"].number,
        begin.isFinite, end.isFinite, begin.rounded() == begin, end.rounded() == end,
        begin >= 0, end > begin, end <= Double(text.length), row["sourceHash"].string == sourceHash,
        row["textRepresentation"].string == "native-plain-v1",
        text.substring(with: NSRange(location: Int(begin), length: Int(end - begin)))
          == row["text"].string
      else { throw bookAudioMismatch() }
      if end <= Double(start) { continue }
      guard result.isEmpty ? begin <= Double(cursor) : begin == Double(cursor) else {
        throw bookAudioMismatch()
      }
      result.append(row)
      cursor = Int(end)
    }
    guard !result.isEmpty else { throw bookAudioMismatch() }
    return result
  }
  private static func validateBookAudioAsset(_ row: CloudJSON) throws {
    guard let count = row["bytes"].number, count >= 1, count <= 16_000_000,
      count.rounded() == count,
      let checksum = row["sha256"].string, checksum.count == 64,
      checksum.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
      let mime = row["mimeType"].string, ["audio/wav", "audio/mpeg"].contains(mime)
    else { throw bookAudioMismatch() }
  }
  private static func bookAudioClip(_ row: CloudJSON, bytes: Data) -> NaturalNarrationClip {
    NaturalNarrationClip(
      bytes: bytes, mimeType: row["mimeType"].string ?? "audio/mpeg",
      range: NSRange(
        location: Int(row["start"].number ?? 0),
        length: Int((row["end"].number ?? 0) - (row["start"].number ?? 0))),
      text: row["text"].string ?? "", provider: row["provider"].string, model: row["model"].string)
  }
  private static func bookAudioComponent(_ value: String) -> Bool {
    !value.isEmpty && value.count <= 128
      && value.unicodeScalars.allSatisfy {
        CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_")).contains($0)
      }
  }
  private static func bookAudioMismatch() -> LibraryError {
    .invalid("书的声音与当前文字尚未对齐，请重新同步；系统声音可继续使用。")
  }
}
