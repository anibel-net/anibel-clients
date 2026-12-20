import SwiftUI

struct FailureView: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Не ўдалося загрузіць", systemImage: "wifi.exclamationmark")
        } description: { Text(message) } actions: { Button("Паспрабаваць яшчэ", action: retry).buttonStyle(.borderedProminent) }
    }
}

struct CoverImage: View {
    let address: String?
    var fallback: String? = nil
    var body: some View {
        GeometryReader { geometry in
            RemoteImage(address: imageURL(address) == nil ? fallback : address) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else if phase.error != nil, let fallback, address != fallback, imageURL(address) != nil {
                    RemoteImage(address: fallback) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { Rectangle().fill(.quaternary) }
                    }
                } else {
                    Rectangle().fill(.quaternary).overlay {
                        if phase.error != nil || imageURL(address) == nil {
                            Image(systemName: "photo").font(.title).foregroundStyle(.secondary)
                        }
                    }
                }
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped().contentShape(Rectangle()).accessibilityHidden(true)
        }
    }
}

// One clock per update row. Mixed rows and catalog results show format icons.
enum PosterBadge {
    case format
    case updated(Date, section: UpdateKind)

    func label(for card: MediaCard) -> String? {
        switch self {
        case .format: return card.badge
        case .updated(let date, let section):
            let dateLabel = card.releaseLabel(at: date)
            if section == .cinema, let version = card.versionLabel {
                return [dateLabel, version].compactMap { $0 }.joined(separator: ", ")
            }
            return dateLabel
        }
    }
}

struct PosterBadges<Content: View>: View {
    let section: UpdateKind?
    @ViewBuilder let content: (PosterBadge) -> Content

    var body: some View {
        if let section, section != .all {
            TimelineView(.periodic(from: .now, by: 60)) { tick in content(.updated(tick.date, section: section)) }
        } else {
            content(.format)
        }
    }
}

extension CatalogKind {
    var symbol: String {
        switch self {
        case .anime: "sparkles"
        case .cinema: "film.fill"
        case .manga: "book.pages.fill"
        case .books: "books.vertical.fill"
        case .games: "gamecontroller.fill"
        }
    }
}

struct MediaIndicators: View {
    let card: MediaCard
    var showType = true

    var body: some View {
        HStack(spacing: 7) {
            if showType, let kind = CatalogKind(rawValue: card.mediaType) {
                Image(systemName: kind.symbol).accessibilityLabel(kind.label)
            }
            ForEach(card.versions) { version in
                Image(systemName: version == .dub ? "mic.fill" : "captions.bubble.fill")
                    .accessibilityLabel(version.label)
            }
        }
    }
}

struct PosterArtwork: View {
    let card: MediaCard
    let badge: PosterBadge

    var body: some View {
        Color.clear.aspectRatio(2 / 3, contentMode: .fit)
            .fixedSize(horizontal: false, vertical: true)
            .overlay { CoverImage(address: card.poster) }
            .overlay(alignment: .topLeading) {
                Group {
                    switch badge {
                    case .format: MediaIndicators(card: card)
                    case .updated(let date, let section):
                        let label = card.releaseLabel(at: date)
                        let versions = section == .cinema && !card.versions.isEmpty
                        if label != nil || versions {
                            HStack(spacing: 7) {
                                if let label { Text(label) }
                                if versions { MediaIndicators(card: card, showType: false) }
                            }
                        }
                    }
                }
                .font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(.white)
                #if os(tvOS)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(.black.opacity(0.78), in: .capsule).padding(14)
                #else
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(.black.opacity(0.78), in: .capsule).padding(7)
                #endif
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
    }
}

#if !os(tvOS)
struct TitleGrid: View {
    let cards: [MediaCard]
    var section: UpdateKind?
    var onAppear: (MediaCard) -> Void = { _ in }
    var body: some View {
        PosterBadges(section: section) { badge in
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 18)], alignment: .leading, spacing: 24) {
                ForEach(cards) { card in
                    TitleCard(card: card, badge: badge).onAppear { onAppear(card) }
                }
            }
        }
    }
}

struct TitleCard: View {
    let card: MediaCard
    var badge: PosterBadge = .format
    var body: some View {
        let label = badge.label(for: card)
        NavigationLink(value: card) {
            VStack(alignment: .leading, spacing: 6) {
                PosterArtwork(card: card, badge: badge)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)) }
                Text(card.name).font(.subheadline.weight(.semibold)).lineLimit(2, reservesSpace: true).frame(maxWidth: .infinity, alignment: .leading)
                Text(card.updateLabel ?? card.subtitle).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1, reservesSpace: true)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(card.name)
        .accessibilityValue([label, card.updateLabel].compactMap { $0 }.joined(separator: ", "))
    }
}

#endif

extension Color {
    static var appBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #elseif os(tvOS)
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white })
        #else
        Color(uiColor: .systemBackground)
        #endif
    }
}

extension View {
    #if !os(tvOS)
    func primaryMediaAction() -> some View {
        self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
            .tint(.primary).foregroundStyle(Color.appBackground)
    }
    #endif

    @ViewBuilder func inlinePageTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
    @ViewBuilder func softScrollEdges() -> some View {
        if #available(iOS 26, macOS 26, tvOS 26, *) { self.scrollEdgeEffectStyle(.soft, for: .all) }
        else { self }
    }
}

#if !os(tvOS)
struct AccountAvatar: View {
    let address: String?
    var name: String? = nil
    var size: CGFloat = 32
    var body: some View {
        Circle().fill(.quaternary).overlay {
            RemoteImage(address: address) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else if let name, let initial = name.first { Text(String(initial).uppercased()).font(.system(size: size * 0.4, weight: .semibold)) }
                else { Image(systemName: "person.fill").font(.system(size: size * 0.45)) }
            }
        }.frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
    }
}
#endif
