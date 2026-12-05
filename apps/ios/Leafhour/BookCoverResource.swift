import SwiftUI
import PDFKit
import ImageIO
import LeafhourCore

struct BookCoverResource {
    let key: String
    let book: LocalBook?
    let path: String?
    let ownerID: String?
    let cloud: CloudLibraryClient
    let library: OfflineLibrary?

    private static let cache = CloudCoverCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LeafhourCovers", isDirectory: true))

    @MainActor private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 96
        cache.totalCostLimit = 36 * 1024 * 1024
        return cache
    }()
    @MainActor private static var pending: [String: Task<UIImage?, Never>] = [:]

    private var cacheKey: String { cloud.baseURL.absoluteString + "|" + key }

    @MainActor var cachedThumbnail: UIImage? { Self.thumbnails.object(forKey: cacheKey as NSString) }

    @MainActor func load() async -> UIImage? {
        if let ownerID, path != nil, await cloud.activeAccount()?.id != ownerID { return nil }
        guard !Task.isCancelled else { return nil }
        if let cachedThumbnail { return cachedThumbnail }
        if let task = Self.pending[cacheKey] { return await task.value }

        let task = Task {
            defer { Self.pending[cacheKey] = nil }
            let image = await readThumbnail()
            if let ownerID, path != nil, await cloud.activeAccount()?.id != ownerID { return nil as UIImage? }
            if let image, let cgImage = image.cgImage {
                Self.thumbnails.setObject(image, forKey: cacheKey as NSString, cost: cgImage.bytesPerRow * cgImage.height)
            }
            return image
        }
        Self.pending[cacheKey] = task
        return await task.value
    }

    private func readThumbnail() async -> UIImage? {
        if let ownerID, let path, let bytes = try? await Self.cache.data(path: path, ownerID: ownerID, client: cloud) {
            return await Task.detached(priority: .utility) { Self.thumbnail(bytes) }.value
        }
        guard let book, book.cloud == nil, let library else { return nil }
        let localCover = try? await library.localCoverURL(book.id)
        let original = book.kind == .pdf ? try? await library.originalURL(book.id) : nil
        return await Task.detached(priority: .utility) {
            if let original, let page = PDFDocument(url: original)?.page(at: 0) {
                return page.thumbnail(of: CGSize(width: 420, height: 630), for: .mediaBox)
            }
            if let localCover, let bytes = try? Data(contentsOf: localCover) { return Self.thumbnail(bytes) }
            return nil
        }.value
    }

    private static func thumbnail(_ bytes: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 840, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

extension LibraryModel {
    func coverResource(_ item: LibraryShelfItem) -> BookCoverResource {
        let owner = account?.id
        let identity = item.local?.cloud
        let path = item.cloud?.coverPath ?? identity.map { "/api/library/books/" + CloudJSON.component($0.bookID) + "/cover?v=" + CloudJSON.component($0.contentVersion) }
        return BookCoverResource(key: importAccountContext.uuidString + ":" + (path ?? (item.local?.id ?? item.id) + ":" + (item.local?.sourceVersion ?? "")), book: item.local, path: path,
                                 ownerID: owner, cloud: cloud, library: library)
    }
    func coverResource(_ book: LocalBook) -> BookCoverResource {
        coverResource(LibraryShelfItem(id: book.id, local: book, cloud: cloudBooks.first { $0.id == book.cloud?.bookID }))
    }
}
