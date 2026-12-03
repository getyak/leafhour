import CryptoKit
import Foundation

/// Saved edition assets outlive a playback session. This store is accessed only
/// by CloudLibraryClient's actor; every path includes the server origin and owner.
struct BookAudioDownloadStore {
  private let directory: URL?
  private let origin: String
  private var memory: [String: [CloudJSON]] = [:]
  private var audio: [String: Data] = [:]
  init(directory: URL?, origin: URL) {
    self.directory = directory
    var parts = URLComponents()
    parts.scheme = origin.scheme?.lowercased()
    parts.host = origin.host?.lowercased()
    parts.port = origin.port
    self.origin = Self.hash(Data((parts.string ?? "invalid-origin").utf8))
  }
  private func ownerFolder(_ owner: String) -> URL? {
    directory?.appendingPathComponent(origin, isDirectory: true).appendingPathComponent(
      Self.hash(Data(owner.lowercased().utf8)), isDirectory: true)
  }
  private func key(_ selection: NaturalNarrationSelection, layer: String) -> String {
    // Source text is hashed, never used as a pathname. Both translation
    // variants and their target languages have separate offline manifests.
    Self.hash(
      Data(
        [
          selection.identity.bookID, selection.identity.contentVersion, selection.chapterID,
          selection.passageID,
          layer, selection.targetLanguage ?? "", selection.editionModel ?? "", selection.editionVoiceID ?? "",
          Self.hash(Data((selection.editionSourceText ?? "").utf8)),
          Self.hash(Data(selection.expectedText.utf8)),
        ].joined(separator: "\u{0}").utf8))
  }
  private func assetKey(_ clip: CloudJSON) -> String {
    Self.hash(
      Data(
        [clip["editionId"].string ?? "", clip["id"].string ?? "", clip["sha256"].string ?? ""]
          .joined(separator: "\u{0}").utf8))
  }
  func saved(_ selection: NaturalNarrationSelection, layer: String) -> [CloudJSON] {
    let key = key(selection, layer: layer)
    let owner = selection.identity.ownerID
    if let folder = ownerFolder(owner),
      let bytes = try? Data(contentsOf: folder.appendingPathComponent(key + ".json")),
      let value = try? CloudJSON.decode(bytes)
    {
      return value["clips"].array
    }
    return memory[owner + "/" + key] ?? []
  }
  func bytes(_ clip: CloudJSON, ownerID: String) -> Data? {
    let key = assetKey(clip)
    let bytes =
      ownerFolder(ownerID).flatMap {
        try? Data(contentsOf: $0.appendingPathComponent(key + ".audio"))
      } ?? audio[ownerID + "/" + key]
    guard let bytes, clip["bytes"].number == Double(bytes.count),
      Self.hash(bytes) == clip["sha256"].string
    else { return nil }
    return bytes
  }
  mutating func save(
    _ bytes: Data, clip: CloudJSON, selection: NaturalNarrationSelection, layer: String
  ) throws {
    let key = key(selection, layer: layer)
    let owner = selection.identity.ownerID
    var rows = saved(selection, layer: layer).filter {
      $0["editionId"] == clip["editionId"] && $0["id"] != clip["id"] && $0["start"] != clip["start"]
    }
    rows.append(clip)
    rows.sort { ($0["start"].number ?? 0) < ($1["start"].number ?? 0) }
    if let folder = ownerFolder(owner) {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try bytes.write(
        to: folder.appendingPathComponent(assetKey(clip) + ".audio"), options: .atomic)
      try CloudJSON.encode(["clips": .array(rows)]).write(
        to: folder.appendingPathComponent(key + ".json"), options: .atomic)
    } else {
      memory[owner + "/" + key] = rows
      audio[owner + "/" + assetKey(clip)] = bytes
    }
  }
  private func capabilityKey(_ identity: CloudBookIdentity) -> String {
    "capability-" + Self.hash(Data((identity.bookID + "\u{0}" + identity.contentVersion).utf8))
  }
  func capabilities(identity: CloudBookIdentity) -> [CloudJSON] {
    let key = capabilityKey(identity)
    if let folder = ownerFolder(identity.ownerID), let bytes = try? Data(contentsOf: folder.appendingPathComponent(key + ".json")),
       let value = try? CloudJSON.decode(bytes) {
      let history = value["editions"].array
      return history.isEmpty ? [value] : Array(history.prefix(3))
    }
    return memory[identity.ownerID + "/" + key] ?? []
  }
  mutating func saveCapability(_ value: CloudJSON, identity: CloudBookIdentity) throws {
    guard value["available"] == .bool(true), value["model"].string?.isEmpty == false else { return }
    let key = capabilityKey(identity)
    let previous = capabilities(identity: identity).filter { saved in
      saved["available"] == .bool(true)
        && (Self.provider(saved) != Self.provider(value) || saved["model"] != value["model"] || saved["voice"] != value["voice"])
    }
    let history = [value] + Array(previous.prefix(2))
    if let folder = ownerFolder(identity.ownerID) {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var stored = value.object
      if history.count > 1 { stored["editions"] = .array(history) }
      try CloudJSON.encode(stored).write(to: folder.appendingPathComponent(key + ".json"), options: .atomic)
    } else { memory[identity.ownerID + "/" + key] = history }
  }
  static func provider(_ capability: CloudJSON) -> String {
    capability["provider"].string ?? "elevenlabs"
  }
  mutating func clear(ownerID: String) {
    if let folder = ownerFolder(ownerID) { try? FileManager.default.removeItem(at: folder) }
    memory = memory.filter { !$0.key.hasPrefix(ownerID + "/") }
    audio = audio.filter { !$0.key.hasPrefix(ownerID + "/") }
  }
  static func hash(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }
}
