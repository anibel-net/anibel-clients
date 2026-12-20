#if os(tvOS)
import SwiftUI

struct DetailInformation: View {
    let detail: MediaDetail

    var body: some View {
        HStack(alignment: .top, spacing: 104) {
            Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                .overlay { CoverImage(address: detail.poster ?? detail.wallpaper) }
                .clipShape(.rect(cornerRadius: 24))
                .frame(width: 470)
                .accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    Text(detail.name).font(.title.bold())
                    if let genres = detail.genres, !genres.isEmpty {
                        Text(genres.map(metadataLabel).joined(separator: " · ")).foregroundStyle(.secondary)
                    }
                    if let text = detail.description?.plainText, !text.isEmpty {
                        Text(text).focusable()
                    }
                    DetailFacts(detail: detail)
                    if !detail.credits.isEmpty {
                        Text("Каманда лакалізацыі").font(.title2.bold())
                        ForEach(detail.credits) { person in
                            LabeledContent(person.role.label, value: person.name).focusable()
                        }
                    }
                }.padding(.horizontal, 24).padding(.vertical, 36)
            }
        }
        .padding(.horizontal, 80)
        .padding(.top, 40)
    }
}
#endif
