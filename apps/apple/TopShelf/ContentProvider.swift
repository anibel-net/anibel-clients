import Foundation
import TVServices

final class ContentProvider: TVTopShelfContentProvider {
    nonisolated(nonsending) override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        // The extension has its own sandbox. Never restore credentials or read viewing history.
        let directory = URL.cachesDirectory.appendingPathComponent("Updates", isDirectory: true)
        guard let core = try? await CoreClient.open(directory: directory) else { return nil }
        let page: MediaPage? = try? await core.call(.updatesPage, [
            "type": .string(UpdateKind.all.rawValue), "offset": .integer(0), "limit": .integer(24)
        ])
        await core.close()
        guard let page, !Task.isCancelled else { return nil }

        var seen = Set<TVTitleLink>()
        var items: [TVTopShelfSectionedItem] = []
        for card in page.docs {
            guard let link = TVTitleLink(kind: card.mediaType, slug: card.slug),
                  let poster = imageURL(card.poster), poster.scheme == "https", poster.host != nil,
                  poster.user == nil, poster.password == nil, seen.insert(link).inserted else { continue }
            let item = TVTopShelfSectionedItem(identifier: link.url.absoluteString)
            item.imageShape = .poster
            item.setImageURL(poster, for: .screenScale1x)
            item.setImageURL(poster, for: .screenScale2x)
            item.title = card.name
            item.displayAction = TVTopShelfAction(url: link.url)
            items.append(item)
            if items.count == 12 { break }
        }
        guard !items.isEmpty else { return nil }
        let section = TVTopShelfItemCollection(items: items)
        section.title = "Апошнія абнаўленні"
        return TVTopShelfSectionedContent(sections: [section])
    }
}
