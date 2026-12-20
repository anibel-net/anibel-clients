import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    #if os(tvOS)
    @State private var feed = HomeFeed(kinds: TVHomeView.sections)
    #else
    @State private var feed = HomeFeed(kinds: UpdateKind.home)
    #endif

    var body: some View {
        Group {
            #if os(tvOS)
            TVHomeView(feed: feed) { Task { await feed.load(using: model, reload: true) } }
            #else
            content
            #endif
        }
        .task { await feed.load(using: model) }
    }

    #if !os(tvOS)
    private var content: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    switch feed.slides {
                    case .loading:
                        Rectangle().fill(.quaternary).overlay { ProgressView("Загрузка…") }.frame(height: heroHeight(geometry.size.width))
                    case .failed(let message):
                        VStack(alignment: .leading, spacing: 10) {
                            Text(message).foregroundStyle(.secondary)
                            Button("Паспрабаваць яшчэ") { Task { await feed.load(using: model, reload: true) } }
                        }.padding(24)
                    case .ready(let items):
                        if !items.isEmpty { FeaturedCarousel(slides: items).frame(height: heroHeight(geometry.size.width)) }
                    }
                    ForEach(UpdateKind.home) { kind in
                        HomeShelf(kind: kind, state: feed.rows[kind]?.state ?? .loading)
                    }
                    NavigationLink {
                        BrowseView(mode: .updates(.all)).navigationTitle("Усе абнаўленні")
                    } label: { Label("Усе абнаўленні", systemImage: "arrow.right") }
                        .buttonStyle(.bordered).padding(.horizontal, 24).padding(.bottom, 36)
                }
            }
            .background(Color.appBackground)
            .refreshable { await feed.load(using: model, reload: true) }
            #if os(iOS)
            .ignoresSafeArea(.container, edges: .top)
            #endif
        }
    }

    private func heroHeight(_ width: CGFloat) -> CGFloat {
        #if os(macOS)
        min(540, max(360, width * 0.55))
        #else
        width < 600 ? min(660, max(480, width * 1.35)) : 480
        #endif
    }
    #endif
}

#if !os(tvOS)
private struct HomeShelf: View {
    let kind: UpdateKind
    let state: LoadState<MediaPage>
    #if os(macOS)
    private let cardWidth: CGFloat = 166
    #else
    private let cardWidth: CGFloat = 132
    #endif
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                BrowseView(mode: .updates(kind)).navigationTitle(kind.label)
            } label: {
                HStack(spacing: 6) {
                    Text(kind.label).font(.title2.bold())
                    Image(systemName: "chevron.right").font(.headline.bold()).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 24).accessibilityIdentifier("home-section-" + kind.rawValue)
            switch state {
            case .loading:
                HStack(spacing: 14) {
                    ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 12).fill(.quaternary).frame(width: cardWidth, height: cardWidth * 1.5) }
                }.padding(.horizontal, 24).accessibilityHidden(true)
            case .failed(let message): Text(message).foregroundStyle(.secondary).padding(.horizontal, 24)
            case .ready(let page):
                let cards = page.docs
                if cards.isEmpty { Text("Пакуль няма абнаўленняў.").foregroundStyle(.secondary).padding(.horizontal, 24) }
                else {
                    PosterBadges(section: kind) { badge in
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(cards) { card in TitleCard(card: card, badge: badge).frame(width: cardWidth) }
                            }.scrollTargetLayout().padding(.horizontal, 24).padding(.vertical, 4)
                        }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
                    }
                }
            }
        }
    }
}

private struct FeaturedCarousel: View {
    let slides: [FeaturedSlide]
    @State private var selected: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(slides, id: \.key) { slide in
                        FeaturedPage(slide: slide).frame(width: geometry.size.width, height: geometry.size.height).id(slide.key)
                    }
                }.scrollTargetLayout()
            }
            .scrollIndicators(.hidden).scrollTargetBehavior(.paging).scrollPosition(id: $selected)
            .overlay(alignment: .bottom) {
                if slides.count > 1 {
                    HStack(spacing: 0) {
                        ForEach(Array(slides.enumerated()), id: \.element.key) { index, slide in
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy) { selected = slide.key }
                            } label: {
                                Capsule().fill(.primary.opacity((selected ?? slides.first?.key) == slide.key ? 1 : 0.3))
                                    .frame(width: (selected ?? slides.first?.key) == slide.key ? 22 : 6, height: 6).frame(width: 32, height: 32)
                            }.buttonStyle(.plain).accessibilityLabel("Слайд \(index + 1): \(slide.title?.text ?? AnibelApp.displayName)")
                        }
                    }.padding(.bottom, 8)
                }
            }
        }.accessibilityIdentifier("home-featured")
    }
}

private struct FeaturedPage: View {
    let slide: FeaturedSlide
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.overlay { CoverImage(address: slide.img) }.clipped()
            LinearGradient(stops: [.init(color: Color.appBackground.opacity(0.2), location: 0), .init(color: .clear, location: 0.3), .init(color: Color.appBackground.opacity(0.65), location: 0.62), .init(color: .appBackground, location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 14) {
                if let title = slide.title { Text(title.text).font(.largeTitle.bold()).multilineTextAlignment(.center).lineLimit(3) }
                if let content = slide.content, !content.plainText.isEmpty {
                    Text(content.plainText).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                }
                if let card = slide.card {
                    NavigationLink(value: card) { Label("Пра тайтл", systemImage: "play.fill").frame(minWidth: 180) }
                        .primaryMediaAction()
                        .accessibilityIdentifier("featured-open")
                } else if let url = slide.destination {
                    Link(destination: url) { Label("Падрабязней", systemImage: "arrow.up.right").frame(minWidth: 180) }
                        .primaryMediaAction()
                }
            }.padding(.horizontal, 30).padding(.bottom, 52).frame(maxWidth: 760)
        }.clipped()
    }
}
#endif
