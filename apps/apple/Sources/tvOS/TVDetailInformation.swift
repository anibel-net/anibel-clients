#if os(tvOS)
import SwiftUI

struct DetailInformation: View {
    let detail: MediaDetail

    var body: some View {
        HStack(alignment: .top, spacing: 92) {
            VStack(spacing: 28) {
                Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                    .overlay { CoverImage(address: detail.poster ?? detail.wallpaper) }
                    .clipShape(.rect(cornerRadius: 24))
                    .accessibilityHidden(true)
                Text(detail.name).font(.title3.bold()).lineLimit(3).multilineTextAlignment(.center)
            }.frame(width: 440).padding(.top, 36)
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    Text("Пра тайтл").font(.title.bold())
                    if let genres = detail.genres, !genres.isEmpty {
                        Text(genres.map(metadataLabel).joined(separator: " · ")).foregroundStyle(.secondary)
                    }
                    if let text = detail.description?.plainText { TVReadingText(text: text) }
                    DetailFacts(detail: detail)
                    if !detail.credits.isEmpty {
                        Text("Каманда лакалізацыі").font(.title2.bold()).padding(.top)
                        ForEach(detail.credits) { person in
                            NavigationLink {
                                BrowseView(mode: .credit(CatalogKind(rawValue: detail.mediaType) ?? .anime, person))
                            } label: {
                                HStack {
                                    Text(person.role.label).opacity(0.75)
                                    Spacer()
                                    Text(person.name)
                                    Image(systemName: "chevron.right").font(.caption.bold())
                                }.lineLimit(2)
                            }
                            .accessibilityIdentifier("credit-" + person.id)
                        }
                    }
                }.padding(.horizontal, 32).padding(.vertical, 46)
            }
        }
        .padding(.horizontal, TVLayout.margin)
        .padding(.top, 40)
    }
}

// The focus engine scrolls between views. Give long, single-paragraph descriptions
// intermediate stops so the remote can reach every line.
struct TVReadingText: View {
    let text: String

    private var blocks: [Substring] {
        var result: [Substring] = []
        for paragraph in text.split(whereSeparator: \.isNewline) {
            var rest = paragraph
            while !rest.isEmpty {
                let prefix = rest.prefix(320)
                let end = prefix.endIndex == rest.endIndex ? prefix.endIndex :
                    prefix.lastIndex(where: \.isWhitespace) ?? prefix.endIndex
                let split = end == rest.startIndex ? prefix.endIndex : end
                result.append(rest[..<split])
                rest = rest[split...].drop(while: \.isWhitespace)
            }
        }
        return result
    }

    var body: some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { _, paragraph in
            Text(paragraph).fixedSize(horizontal: false, vertical: true).readingFocus()
        }
    }
}

private struct ReadingFocus: ViewModifier {
    @Environment(\.isFocused) private var focused
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if focused { Capsule().fill(.primary).frame(width: 5).offset(x: -24) }
            }
    }
}

extension View {
    func readingFocus() -> some View {
        modifier(ReadingFocus()).focusable().focusEffectDisabled()
    }
}
#endif
