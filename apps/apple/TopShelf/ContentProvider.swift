import Foundation
import TVServices

final class ContentProvider: TVTopShelfContentProvider {
    nonisolated(nonsending) override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        // Read only the public, wide featured artwork. tvOS advances the slides
        // while the icon has focus and pauses when someone moves up to a slide.
        let directory = URL.cachesDirectory.appendingPathComponent("Featured", isDirectory: true)
        guard let core = try? await CoreClient.open(directory: directory) else { return nil }
        let slides: [FeaturedSlide]? = try? await core.call(.slider, ["limit": .integer(12)])
        await core.close()
        guard let slides, !Task.isCancelled else { return nil }

        var items: [TVTopShelfItem] = []
        if let artwork = Bundle.main.url(forResource: "2320x720", withExtension: "png") {
            let first = TVTopShelfItem(identifier: "Anibel.Net")
            first.title = "Anibel.Net"
            first.setImageURL(artwork, for: .screenScale1x)
            first.setImageURL(Bundle.main.url(forResource: "4640x1440", withExtension: "png") ?? artwork, for: .screenScale2x)
            first.displayAction = TVTopShelfAction(url: TVTitleLink.home)
            items.append(first)
        }

        var seen = Set<TVTitleLink>()
        for slide in slides {
            guard let card = slide.card, let link = TVTitleLink(kind: card.mediaType, slug: card.slug),
                  let image = imageURL(slide.img), image.scheme == "https", image.host != nil,
                  image.user == nil, image.password == nil, seen.insert(link).inserted else { continue }
            let item = TVTopShelfItem(identifier: link.url.absoluteString)
            item.title = card.name
            item.setImageURL(image, for: .screenScale1x)
            item.setImageURL(image, for: .screenScale2x)
            item.displayAction = TVTopShelfAction(url: link.url)
            items.append(item)
        }
        // Returning nil restores the system's static artwork when the feed is empty.
        guard !seen.isEmpty else { return nil }
        return TVTopShelfInsetContent(items: items)
    }
}
