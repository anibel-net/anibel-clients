import SwiftUI

enum ImageLoading {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        let directory = AppModel.fixtureDirectory ?? URL.cachesDirectory.appendingPathComponent("Anibel", isDirectory: true)
        configuration.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024,
                                          directory: directory.appendingPathComponent("Images", isDirectory: true))
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()

    static func request(_ url: URL) -> URLRequest { URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad) }
}

struct RemoteImage<Content: View>: View {
    let address: String?
    @ViewBuilder let content: (AsyncImagePhase) -> Content

    var body: some View {
        if #available(iOS 27, macOS 27, tvOS 27, *) {
            AsyncImage(request: imageURL(address).map(ImageLoading.request), content: content)
                .asyncImageURLSession(ImageLoading.session)
        } else {
            AsyncImage(url: imageURL(address), content: content)
        }
    }
}
