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
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }
    }
}

// One clock per update row. Mixed rows and catalog results keep their format label.
enum PosterBadge {
    case format
    case updated(Date)

    func label(for card: MediaCard) -> String? {
        switch self {
        case .format: card.badge
        case .updated(let date): card.releaseLabel(at: date)
        }
    }
}

struct PosterBadges<Content: View>: View {
    let section: UpdateKind?
    @ViewBuilder let content: (PosterBadge) -> Content

    var body: some View {
        if let section, section != .all {
            TimelineView(.periodic(from: .now, by: 60)) { tick in content(.updated(tick.date)) }
        } else {
            content(.format)
        }
    }
}

#if !os(tvOS)
struct TitleGrid: View {
    let cards: [MediaCard]
    var section: UpdateKind?
    var body: some View {
        PosterBadges(section: section) { badge in
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 18)], alignment: .leading, spacing: 24) {
                ForEach(cards) { card in
                    TitleCard(card: card, badge: badge)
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
                Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                    .overlay { CoverImage(address: card.poster) }
                    .overlay(alignment: .topLeading) {
                        if let label {
                            Text(label)
                                .font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 4)
                                .background(.black.opacity(0.78), in: .capsule).padding(7)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)) }
                Text(card.name).font(.subheadline.weight(.semibold)).lineLimit(2, reservesSpace: true).frame(maxWidth: .infinity, alignment: .leading)
                if let update = card.updateLabel { Text(update).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                else if !card.subtitle.isEmpty { Text(card.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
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
