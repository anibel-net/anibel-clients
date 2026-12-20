#if os(tvOS)
import SwiftUI

struct TVHomeView: View {
    static let sections = UpdateKind.home + [.all]
    let feed: HomeFeed
    let retry: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 44) {
                switch feed.slides {
                case .loading: ProgressView("Загрузка…").frame(maxWidth: .infinity, minHeight: 680)
                case .failed(let message): FailureView(message: message, retry: retry).frame(height: 500)
                case .ready(let slides):
                    TVFeatured(slides: slides)
                }
                ForEach(Self.sections) { kind in
                    if let browser = feed.rows[kind] {
                        TVUpdateRow(kind: kind, browser: browser)
                    }
                }
            }.padding(.bottom, 48)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground)
        .ignoresSafeArea(.container, edges: [.top, .horizontal])
    }
}

private struct TVUpdateRow: View {
    @Environment(AppModel.self) private var model
    let kind: UpdateKind
    let browser: BrowseModel
    @FocusState private var focused: MediaCard.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            Text(kind == .all ? "Усе абнаўленні" : kind.label)
                .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("home-section-" + kind.rawValue)
            switch browser.state {
            case .loading: ProgressView().frame(height: 360)
            case .failed(let message): FailureView(message: message) { Task { await browser.load(model, reload: true) } }
            case .ready(let page):
                if page.docs.isEmpty {
                    Text("Пакуль няма абнаўленняў.").foregroundStyle(.secondary)
                } else {
                    PosterBadges(section: kind) { badge in
                        TVShelf(items: page.docs, columns: TVLayout.columns) { card in
                            TVPoster(card: card, badge: badge).focused($focused, equals: card.id)
                        }
                    }
                    .onChange(of: focused) { _, id in
                        guard let id, page.hasMore, page.docs.suffix(3).contains(where: { $0.id == id }) else { return }
                        Task { await browser.loadMore(page, using: model) }
                    }
                    if let error = browser.moreError {
                        Button(error) { Task { await browser.loadMore(page, using: model) } }
                    }
                }
            }
        }.padding(.horizontal, TVLayout.margin)
    }
}

private struct TVFeatured: View {
    let slides: [FeaturedSlide]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(slides, id: \.key) { slide in
                    TVBanner(artwork: slide.img) {
                        VStack(alignment: .leading, spacing: 24) {
                            if let name = slide.title?.text { TVBannerTitle(name: name) }
                            if let content = slide.content?.plainText, !content.isEmpty {
                                Text(content).lineLimit(2).font(.body).foregroundStyle(.primary.opacity(0.85))
                                    .frame(maxWidth: 920, alignment: .leading)
                            }
                            if let card = slide.card {
                                NavigationLink(value: card) {
                                    Label("Пра тайтл", systemImage: "play.fill")
                                }
                                .buttonBorderShape(.capsule)
                                .accessibilityValue(card.name)
                                .accessibilityIdentifier("featured-open")
                            } else if let url = slide.destination {
                                Link("Падрабязней", destination: url).buttonBorderShape(.capsule)
                            }
                            if slides.count > 1 {
                                HStack(spacing: 12) {
                                    ForEach(slides, id: \.key) { item in
                                        Circle().fill(.primary.opacity(item.key == slide.key ? 1 : 0.36))
                                            .frame(width: 12, height: 12)
                                    }
                                }.accessibilityHidden(true)
                            }
                        }
                    }
                    .containerRelativeFrame(.horizontal)
                }
            }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .focusSection()
    }
}
#endif
