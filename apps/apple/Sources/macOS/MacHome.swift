#if os(macOS)
import SwiftUI

struct MacHome: View {
    @Environment(AppModel.self) private var model
    @State private var feed = HomeFeed(kinds: UpdateKind.home, limit: 12)

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    switch feed.slides {
                    case .loading: ProgressView().frame(maxWidth: .infinity, minHeight: 278)
                    case .failed(let message): FailureView(message: message, retry: reload)
                    case .ready(let slides):
                        if !slides.isEmpty {
                            MacFeatured(slides: slides)
                                .frame(height: min(448, max(280, geometry.size.width * 0.39)))
                                .padding(.horizontal, 24)
                        }
                    }
                    ForEach(UpdateKind.home) { kind in
                        switch feed.rows[kind]?.state ?? .loading {
                        case .loading: ProgressView().frame(maxWidth: .infinity).padding()
                        case .failed(let message): FailureView(message: message, retry: reload)
                        case .ready(let page):
                            if !page.docs.isEmpty {
                                MacShelf(title: kind.label, cards: page.docs, section: kind)
                            }
                        }
                    }
                }.padding(.top, 12).padding(.bottom, 30)
            }
        }
        .toolbar {
            Button("Абнавіць", systemImage: "arrow.clockwise", action: reload)
                .help("Абнавіць (⌘R)").keyboardShortcut("r")
        }
        .task { await feed.load(using: model) }
    }

    private func reload() { Task { await feed.load(using: model, reload: true) } }
}

private struct MacFeatured: View {
    let slides: [FeaturedSlide]
    @State private var selected = 0

    var body: some View {
        GeometryReader { proxy in
            let index = min(selected, slides.count - 1)
            let slide = slides[index]
            ZStack(alignment: .bottomLeading) {
                Color.black
                CoverImage(address: slide.img)
                LinearGradient(stops: [.init(color: .black.opacity(0.85), location: 0),
                                       .init(color: .black.opacity(0.5), location: 0.4),
                                       .init(color: .clear, location: 0.85)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                VStack(alignment: .leading, spacing: 12) {
                    if let title = slide.title {
                        Text(title.text).font(.system(size: min(43, max(28, proxy.size.width * 0.042)), weight: .bold))
                            .lineLimit(3).minimumScaleFactor(0.75)
                    }
                    if let summary = slide.content?.plainText, !summary.isEmpty {
                        Text(summary).font(.body).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                    }
                    if let card = slide.card {
                        NavigationLink(value: card) {
                            Label("Падрабязней", systemImage: "info.circle")
                                .font(.headline).padding(.horizontal, 18).padding(.vertical, 9)
                                .foregroundStyle(.black).background(.white, in: .capsule)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("featured-open")
                    } else if let url = slide.destination {
                        Link(destination: url) { Label("Падрабязней", systemImage: "arrow.up.right.square") }
                            .tint(.white).font(.headline)
                    }
                }
                .frame(maxWidth: proxy.size.width * 0.60, alignment: .leading)
                .padding(30)
            }
            .overlay(alignment: .bottomTrailing) {
                if slides.count > 1 {
                    HStack(spacing: 8) {
                        Button("Папярэдні", systemImage: "chevron.left") {
                            selected = index == 0 ? slides.count - 1 : index - 1
                        }
                        Text("\(index + 1) / \(slides.count)").monospacedDigit().font(.callout)
                        Button("Наступны", systemImage: "chevron.right") {
                            selected = (index + 1) % slides.count
                        }
                    }
                    .buttonStyle(.plain).labelStyle(.iconOnly).fontWeight(.semibold)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.black.opacity(0.56), in: .capsule).padding(22)
                }
            }
            .foregroundStyle(.white)
            .clipShape(.rect(cornerRadius: 16))
        }
    }
}

struct MacShelf: View {
    let title: String
    let cards: [MediaCard]
    var section: UpdateKind?
    @State private var leading: MediaCard.ID?
    private var first: Int { cards.firstIndex { $0.id == leading } ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(title).font(.title2.bold())
                Spacer()
                if let section {
                    NavigationLink("Усе") { MacBrowse(mode: .updates(section)).navigationTitle(section.label) }
                        .buttonStyle(.link).accessibilityIdentifier("home-section-" + section.rawValue)
                }
                if cards.count > 3 {
                    Group {
                        Button("Назад", systemImage: "chevron.left") { move(-3) }.disabled(first == 0)
                        Button("Наперад", systemImage: "chevron.right") { move(3) }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }.padding(.horizontal, 24)
            PosterBadges(section: section) { badge in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(cards) { card in
                            MacPoster(card: card, badge: badge).frame(width: 158)
                        }
                    }
                    .scrollTargetLayout().padding(.vertical, 3)
                }
                .contentMargins(.horizontal, 24, for: .scrollContent)
                .scrollPosition(id: $leading, anchor: .leading)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
        }
    }

    private func move(_ amount: Int) {
        guard !cards.isEmpty else { return }
        withAnimation { leading = cards[max(0, min(cards.count - 1, first + amount))].id }
    }
}

struct MacPoster: View {
    let card: MediaCard
    let badge: PosterBadge
    @State private var hovered = false

    var body: some View {
        NavigationLink(value: card) {
            VStack(alignment: .leading, spacing: 5) {
                PosterArtwork(card: card, badge: badge)
                    .clipShape(.rect(cornerRadius: 9))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(hovered ? Color.accentColor : .primary.opacity(0.12), lineWidth: hovered ? 2 : 1)
                    }
                    .padding(.bottom, 3)
                Text(card.name).fontWeight(.semibold).lineLimit(1)
                Text([card.updateLabel, card.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1, reservesSpace: true)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.help(card.name)
        .accessibilityLabel(card.name).accessibilityValue([badge.label(for: card), card.updateLabel].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("poster-" + card.slug)
    }
}
#endif
