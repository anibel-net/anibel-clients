#if os(tvOS)
import SwiftUI

enum TVLayout {
    static let margin: CGFloat = 80
    static let columns = 5
    static let spacing: CGFloat = 38
    static let posterColumns = Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: columns)
}

struct TVCardArtwork: ViewModifier {
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content.clipShape(.rect(cornerRadius: 18))
            .overlay {
                if focused { RoundedRectangle(cornerRadius: 18).strokeBorder(.white, lineWidth: 5) }
            }
    }
}

struct TVCard<Control: View>: View {
    let title: String
    let caption: String
    var badge: String? = nil
    @ViewBuilder let control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            control()
                .buttonStyle(.card)
                .accessibilityLabel(title)
                .accessibilityValue([badge, caption].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.medium)).lineLimit(2)
                if !caption.isEmpty { Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }.accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TVPoster: View {
    let card: MediaCard
    var badge: PosterBadge = .format

    var body: some View {
        let label = badge.label(for: card)
        TVCard(title: card.name, caption: caption, badge: label) {
            NavigationLink(value: card) {
                Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                    .overlay { CoverImage(address: card.poster) }
                    .overlay(alignment: .topLeading) {
                        if let label {
                            Text(label)
                                .font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                                .foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 7)
                                .background(.black.opacity(0.78), in: .capsule).padding(14)
                        }
                    }
                    .modifier(TVCardArtwork())
            }
            .accessibilityIdentifier("poster-" + card.id)
        }
    }

    private var caption: String {
        if case .updated = badge, card.updateType == "CINEMA", let version = card.versionLabel { return version }
        return card.updateLabel ?? card.subtitle
    }
}

struct TVShelf<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    let columns: Int
    @ViewBuilder let cell: (Item) -> Cell

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: TVLayout.spacing) {
                ForEach(items) { item in
                    cell(item)
                        .containerRelativeFrame(.horizontal, count: columns, span: 1, spacing: TVLayout.spacing)
                }
            }
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .focusSection()
    }
}

struct TVBanner<Content: View>: View {
    let artwork: String?
    var fallback: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CoverImage(address: artwork, fallback: fallback).accessibilityHidden(true)
            LinearGradient(stops: [
                .init(color: .appBackground.opacity(0.92), location: 0),
                .init(color: .appBackground.opacity(0.64), location: 0.37),
                .init(color: .clear, location: 0.77)
            ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.clear, .appBackground], startPoint: .center, endPoint: .bottom)
            content()
                .padding(.horizontal, TVLayout.margin)
                .padding(.bottom, 28)
        }
        .frame(height: 680)
    }
}

struct TVBannerTitle: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.system(size: 68, weight: .bold))
            .lineLimit(3).minimumScaleFactor(0.7)
            .frame(maxWidth: 1020, alignment: .leading)
            .foregroundStyle(.primary)
    }
}
#endif
