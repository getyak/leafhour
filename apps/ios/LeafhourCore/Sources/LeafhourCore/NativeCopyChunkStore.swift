import Foundation

/// Durable, account-scoped storage for verified native-copy parts.
///
/// A cache entry is identified by owner, book, content version, snapshot and
/// archive digest. A part is published only after its declared length and
/// SHA-256 match the server plan, and is verified again before reuse. Partial
/// or corrupt entries can never become a reading copy on their own.
public actor NativeCopyChunkStore {
    private struct Manifest: Codable, Equatable {
        var version: Int = 1
        let ownerID: String
        let bookID: String
        let contentVersion: String
        let snapshotID: String
        let archiveSHA256: String
        let compressedBytes: Int
        let uncompressedBytes: Int
        let partBytes: Int
        let partHashes: [String]

        init(ownerID: String, plan: NativeReadingCopyPlan, partHashes: [String]) {
            self.ownerID = ownerID.lowercased()
            self.bookID = plan.bookID
            self.contentVersion = plan.contentVersion
            self.snapshotID = plan.snapshotID
            self.archiveSHA256 = plan.sha256
            self.compressedBytes = plan.compressedBytes
            self.uncompressedBytes = plan.uncompressedBytes
            self.partBytes = NativeReadingCopyPlan.partBytes
            self.partHashes = partHashes
        }

        func matches(ownerID: String, plan: NativeReadingCopyPlan, partHashes: [String]) -> Bool {
            self.ownerID == ownerID.lowercased() && bookID == plan.bookID
                && contentVersion == plan.contentVersion && snapshotID == plan.snapshotID
                && archiveSHA256 == plan.sha256 && compressedBytes == plan.compressedBytes
                && uncompressedBytes == plan.uncompressedBytes && partBytes == NativeReadingCopyPlan.partBytes
                && self.partHashes == partHashes
        }
    }

    private let root: URL

    init(root: URL) throws {
        self.root = root
        try Disk.directory(root)
    }

    private func directory(plan: NativeReadingCopyPlan, ownerID: String) -> URL {
        // Length-prefix every field so distinct tuples can never serialize to
        // the same byte string. The resulting name is a fixed 64-hex digest.
        var key = Data()
        let fields = ["leafhour-native-copy-chunks-v1", ownerID.lowercased(), plan.bookID,
                      plan.contentVersion, plan.snapshotID, plan.sha256,
                      String(plan.compressedBytes), String(plan.uncompressedBytes), String(NativeReadingCopyPlan.partBytes)]
        for field in fields {
            let bytes = Data(field.utf8)
            key.append(Data(String(bytes.count).utf8))
            key.append(0)
            key.append(bytes)
        }
        return root.appendingPathComponent(Disk.hash(key), isDirectory: true)
    }

    private func expectedPartHashes(plan: NativeReadingCopyPlan) throws -> [String] {
        guard let hashes = plan.partHashes, hashes.count == plan.partCount else {
            throw NativeReadingCopyPlan.invalid()
        }
        return hashes
    }

    private func partURL(_ directory: URL, offset: Int) -> URL {
        directory.appendingPathComponent(String(format: "%08d.part", offset))
    }

    private func cleanTemporaryFiles(in directory: URL) {
        guard let files = try? Disk.fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files {
            let name = file.lastPathComponent
            if name == "manifest.json" { continue }
            let isPart = name.count == 13 && name.hasSuffix(".part") && name.dropLast(5).allSatisfy { $0.isNumber }
            if !isPart { try? Disk.fm.removeItem(at: file) }
        }
    }

    /// Validate or create the manifest for one archive key. A corrupt or foreign
    /// manifest is removed inside this key's directory only; other keys and
    /// other accounts/versions remain untouched.
    func prepare(plan: NativeReadingCopyPlan, ownerID: String) throws {
        let hashes = try expectedPartHashes(plan: plan)
        let dir = directory(plan: plan, ownerID: ownerID)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        let expected = Manifest(ownerID: ownerID, plan: plan, partHashes: hashes)
        if Disk.fm.fileExists(atPath: dir.path) {
            if let existing = try? Disk.read(Manifest.self, from: manifestURL),
               existing.matches(ownerID: ownerID, plan: plan, partHashes: hashes) {
                cleanTemporaryFiles(in: dir)
                return
            }
            try? Disk.fm.removeItem(at: dir)
        }
        try Disk.directory(dir)
        try Disk.write(expected, to: manifestURL)
    }

    /// Return a verified cached part, or nil when it is missing or failed its
    /// digest check. A corrupt part is removed so only that part is fetched
    /// again; it is never assembled into a copy.
    func part(offset: Int, plan: NativeReadingCopyPlan, ownerID: String) throws -> Data? {
        let hashes = try expectedPartHashes(plan: plan)
        guard offset >= 0, offset % NativeReadingCopyPlan.partBytes == 0, offset < plan.compressedBytes,
              offset / NativeReadingCopyPlan.partBytes < hashes.count else { throw NativeReadingCopyPlan.invalid() }
        let dir = directory(plan: plan, ownerID: ownerID)
        guard let manifest = try? Disk.read(Manifest.self, from: dir.appendingPathComponent("manifest.json")),
              manifest.matches(ownerID: ownerID, plan: plan, partHashes: hashes) else { return nil }
        let url = partURL(dir, offset: offset)
        guard Disk.fm.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              data.count == min(NativeReadingCopyPlan.partBytes, plan.compressedBytes - offset),
              Disk.hash(data) == hashes[offset / NativeReadingCopyPlan.partBytes] else {
            try? Disk.fm.removeItem(at: url)
            return nil
        }
        return data
    }

    /// Verify and durably publish one received part. Both the manifest and the
    /// part bytes must match the plan before the part file is replaced.
    func store(_ data: Data, offset: Int, plan: NativeReadingCopyPlan, ownerID: String) throws {
        let hashes = try expectedPartHashes(plan: plan)
        guard offset >= 0, offset % NativeReadingCopyPlan.partBytes == 0, offset < plan.compressedBytes,
              offset / NativeReadingCopyPlan.partBytes < hashes.count,
              data.count == min(NativeReadingCopyPlan.partBytes, plan.compressedBytes - offset),
              Disk.hash(data) == hashes[offset / NativeReadingCopyPlan.partBytes] else {
            throw NativeReadingCopyPlan.invalid()
        }
        let dir = directory(plan: plan, ownerID: ownerID)
        guard let manifest = try? Disk.read(Manifest.self, from: dir.appendingPathComponent("manifest.json")),
              manifest.matches(ownerID: ownerID, plan: plan, partHashes: hashes) else {
            throw NativeReadingCopyPlan.invalid()
        }
        try data.write(to: partURL(dir, offset: offset), options: .atomic)
    }

    /// Remove cached parts for a book edition after its verified package has
    /// been published. Other owners, editions or archives are not touched.
    public func clear(ownerID: String, bookID: String, contentVersion: String) {
        guard let entries = try? Disk.fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for entry in entries {
            let manifestURL = entry.appendingPathComponent("manifest.json")
            guard let manifest = try? Disk.read(Manifest.self, from: manifestURL) else { continue }
            if manifest.ownerID == ownerID.lowercased() && manifest.bookID == bookID
                && manifest.contentVersion == contentVersion {
                try? Disk.fm.removeItem(at: entry)
            }
        }
    }

    /// Test/diagnostic visibility into the number of durable verified bytes.
    func verifiedByteCount(plan: NativeReadingCopyPlan, ownerID: String) throws -> Int {
        let hashes = try expectedPartHashes(plan: plan)
        let dir = directory(plan: plan, ownerID: ownerID)
        guard let manifest = try? Disk.read(Manifest.self, from: dir.appendingPathComponent("manifest.json")),
              manifest.matches(ownerID: ownerID, plan: plan, partHashes: hashes) else { return 0 }
        var total = 0
        for offset in stride(from: 0, to: plan.compressedBytes, by: NativeReadingCopyPlan.partBytes) {
            let url = partURL(dir, offset: offset)
            guard let data = try? Data(contentsOf: url),
                  data.count == min(NativeReadingCopyPlan.partBytes, plan.compressedBytes - offset),
                  Disk.hash(data) == hashes[offset / NativeReadingCopyPlan.partBytes] else { continue }
            total += data.count
        }
        return total
    }
}
