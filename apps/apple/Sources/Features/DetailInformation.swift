import SwiftUI

#if !os(tvOS)
struct DetailInformation: View {
    let detail: MediaDetail
    let select: (LocalizationCredit) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let genres = detail.genres, !genres.isEmpty { Text(genres.map(metadataLabel).joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary) }
                if let text = detail.description?.plainText {
                    Text(text)
                        .textSelection(.enabled)
                }
                DetailFacts(detail: detail)
                if !detail.credits.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Каманда лакалізацыі").font(.title2.bold())
                        ForEach(detail.credits) { person in
                            Button { select(person) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(person.role.label).font(.subheadline).foregroundStyle(.secondary)
                                        Text(person.name).font(.body.weight(.medium))
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("credit-" + person.id)
                        }
                    }
                }
            }.padding(24).frame(maxWidth: 800, alignment: .leading).frame(maxWidth: .infinity)
        }.navigationTitle(detail.name).inlinePageTitle().softScrollEdges()
    }
}

#endif

struct DetailFacts: View {
    let detail: MediaDetail
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Інфармацыя").font(.title2.bold())
            if let year = detail.year { fact("Год выхаду", String(year)) }
            if let studio = detail.studio, !studio.isEmpty { fact("Студыя", studio) }
            if let status = detail.status, !status.isEmpty { fact("Статус", metadataLabel(status)) }
            if let country = detail.country, !country.isEmpty { fact("Краіна", Locale(identifier: "be").localizedString(forRegionCode: country) ?? country) }
            if let rating = detail.rating { fact("Рэйтынг", rating.formatted(.number.precision(.fractionLength(1))) + " / 10") }
            if let languages = detail.language, !languages.isEmpty {
                Text(detail.hasEpisodes ? "Субцітры і агучка" : "Версіі").font(.title2.bold()).padding(.top, 4)
                Text(languages.map(metadataLabel).joined(separator: " · ")).foregroundStyle(.secondary)
                    #if os(tvOS)
                    .readingFocus()
                    #endif
            }
        }
    }
    private func fact(_ name: String, _ value: String) -> some View {
        #if os(tvOS)
        LabeledContent(name, value: value).readingFocus()
        #else
        VStack(alignment: .leading, spacing: 4) { Text(name).font(.subheadline); Text(value).font(.subheadline).foregroundStyle(.secondary) }
        #endif
    }
}
