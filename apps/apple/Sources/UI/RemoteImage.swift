import ImageIO
import SwiftUI

@MainActor
enum ImageLoading {
    nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // A reset must clear artwork only, never cookies or sign-in credentials.
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let directory = AppModel.fixtureDirectory ?? URL.cachesDirectory.appendingPathComponent("Anibel", isDirectory: true)
        configuration.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024,
                                          directory: directory.appendingPathComponent("Images", isDirectory: true))
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()

    // A URLCache hit still decodes asynchronously. Keep recent frames ready for the
    // first layout after Back, including posters shared between different shelves.
    private static let decoded: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 192
        return cache
    }()
    private static var pending: [URL: Task<CGImage, Error>] = [:]

    nonisolated static func request(_ url: URL) -> URLRequest { URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad) }

    static func cached(_ url: URL) -> CGImage? { decoded.object(forKey: url as NSURL) }

    static func load(_ url: URL) async throws -> CGImage {
        if let image = cached(url) { return image }
        if let task = pending[url] { return try await task.value }
        let task = Task { try await download(url) }
        pending[url] = task
        defer { if pending[url] == task { pending[url] = nil } }
        let image = try await task.value
        guard !task.isCancelled else { throw CancellationError() }
        let (cost, overflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        if !overflow, cost <= decoded.totalCostLimit {
            decoded.setObject(image, forKey: url as NSURL, cost: cost)
        }
        return image
    }

    nonisolated private static func download(_ url: URL) async throws -> CGImage {
        let request = request(url)
        let (bytes, response) = try await session.data(for: request)
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            session.configuration.urlCache?.removeCachedResponse(for: request)
            throw URLError(.badServerResponse)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096
        ]
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            session.configuration.urlCache?.removeCachedResponse(for: request)
            throw URLError(.cannotDecodeContentData)
        }
        try Task.checkCancellation()
        return image
    }

    static func clear() async {
        for task in pending.values { task.cancel() }
        pending.removeAll()
        decoded.removeAllObjects()
        // Wait for the image session to discard pending writes and disk entries.
        await session.reset()
    }
}

struct RemoteImage<Content: View>: View {
    let address: String?
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @State private var result: (url: URL, phase: AsyncImagePhase)?

    var body: some View {
        let url = imageURL(address)
        content(phase(for: url))
            .task(id: url) {
                guard let url else { result = nil; return }
                do {
                    let image = try await ImageLoading.load(url)
                    guard !Task.isCancelled else { return }
                    result = (url, .success(Image(decorative: image, scale: 1)))
                } catch {
                    guard !Task.isCancelled else { return }
                    result = (url, .failure(error))
                }
            }
    }

    private func phase(for url: URL?) -> AsyncImagePhase {
        guard let url else { return .empty }
        if let result, result.url == url { return result.phase }
        if let image = ImageLoading.cached(url) { return .success(Image(decorative: image, scale: 1)) }
        return .empty
    }
}
