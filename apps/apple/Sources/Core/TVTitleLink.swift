import Foundation

// The extension passes only a public title route. The app loads the title
// through the current session, including the viewer's own collection state.
struct TVTitleLink: Hashable, Sendable {
    static let home = URL(string: "anibel-net://home")!
    let kind: CatalogKind
    let slug: String

    init?(kind: String, slug: String) {
        guard let kind = CatalogKind(rawValue: kind), (1...512).contains(slug.utf8.count),
              slug != ".", slug != "..", slug.allSatisfy({
                  $0.isLetter || $0.isNumber || "-_.".contains($0)
              }) else { return nil }
        self.kind = kind
        self.slug = slug
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == "anibel-net", url.host?.lowercased() == "title",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil else { return nil }
        let parts = url.pathComponents
        guard parts.count == 3, parts[0] == "/" else { return nil }
        self.init(kind: parts[1], slug: parts[2])
    }

    var url: URL {
        URL(string: "anibel-net://title")!.appending(component: kind.rawValue).appending(component: slug)
    }

    var card: MediaCard { MediaCard(mediaId: "", mediaType: kind.rawValue, slug: slug) }
}
