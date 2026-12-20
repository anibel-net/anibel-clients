#if os(macOS)
import SwiftUI

struct MacDetailView: View {
    private enum Tab: Hashable { case media, information, comments }

    let detail: MediaDetail
    @Bindable var feature: DetailModel
    @Environment(AppModel.self) private var model
    @State private var selection: Tab?
    @State private var signingIn = false

    private var tab: Tab { selection ?? (detail.hasEpisodes || !detail.chapters.isEmpty ? .media : .information) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header
                if let failure = feature.failure { Text(failure).foregroundStyle(.red).padding(.horizontal, 24) }
                HStack {
                    Picker("Раздзел", selection: Binding(get: { tab }, set: { selection = $0 })) {
                        if detail.hasEpisodes || !detail.chapters.isEmpty {
                            Text(detail.hasEpisodes ? "Серыі" : "Раздзелы").tag(Tab.media)
                        }
                        Text("Інфармацыя").tag(Tab.information)
                        Text("Каментарыі").tag(Tab.comments)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityIdentifier("detail-tabs")
                    Spacer()
                    if tab == .media, case .ready(let value) = feature.choices, value.kinds.count > 1 {
                        Picker("Версія", selection: $feature.kind) {
                            ForEach(value.kinds, id: \.self) { Text(metadataLabel($0)).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityIdentifier("episode-version")
                    }
                }.padding(.horizontal, 24)
                Group {
                    switch tab {
                    case .media: media
                    case .information: information
                    case .comments: MacComments(detail: detail, model: model) { signingIn = true }
                    }
                }.padding(.horizontal, 24)
                if !detail.relations.isEmpty { MacShelf(title: "Звязаныя тайтлы", cards: detail.relations) }
                if !detail.recommendations.isEmpty { MacShelf(title: "Рэкамендацыі", cards: detail.recommendations) }
            }.padding(.bottom, 28)
        }
        .toolbar {
            if let address = detail.trailer, let url = URL(string: address),
               ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                Link(destination: url) { Label("Трэйлер", systemImage: "film") }.help("Адкрыць трэйлер")
            }
            ShareLink(item: detail.websiteURL) { Label("Падзяліцца", systemImage: "square.and.arrow.up") }
        }
        .sheet(isPresented: $signingIn) { MacSignIn() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 24) {
            CoverImage(address: detail.poster)
                .frame(width: 152, height: 228).clipShape(.rect(cornerRadius: 9))
                .shadow(color: .black.opacity(0.36), radius: 12, y: 7)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    MediaIndicators(card: detail.card)
                    if let year = detail.year { Text(String(year)) }
                    if let rating = detail.rating, rating > 0 {
                        Label(rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
                    }
                    Text((detail.genres ?? []).prefix(3).map(metadataLabel).joined(separator: " · ")).lineLimit(1)
                }.foregroundStyle(.white.opacity(0.85)).font(.callout.weight(.medium))
                Text(detail.name).font(.system(size: 32, weight: .bold)).lineLimit(3).minimumScaleFactor(0.74)
                if let text = detail.description?.plainText, !text.isEmpty {
                    Button { selection = .information } label: {
                        Text(text).lineLimit(3).multilineTextAlignment(.leading).lineSpacing(2)
                            .foregroundStyle(.white.opacity(0.85)).frame(maxWidth: 540, alignment: .leading)
                    }.buttonStyle(.plain).help("Поўнае апісанне")
                }
                actions.padding(.top, 6)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .padding(26)
        .foregroundStyle(.white)
        .background {
            ZStack {
                Color.black
                if detail.wallpaper != nil { CoverImage(address: detail.wallpaper, fallback: detail.poster) }
                else { CoverImage(address: detail.poster).blur(radius: 20) }
                LinearGradient(colors: [.black.opacity(0.84), .black.opacity(0.68), .black.opacity(0.32)],
                               startPoint: .leading, endPoint: .trailing)
            }.clipped()
        }
        .clipShape(.rect(cornerRadius: 15))
        .padding(.horizontal, 24).padding(.top, 12)
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { primaryActions; collectionActions }.fixedSize()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) { primaryActions }
                HStack(spacing: 10) { collectionActions }
            }.fixedSize()
        }
        .environment(\.colorScheme, .dark).disabled(feature.busy)
    }

    @ViewBuilder private var primaryActions: some View {
        if detail.canContinue {
            Button { Task { await feature.open() } } label: {
                Label("Працягнуць", systemImage: detail.hasEpisodes ? "play.fill" : "book.fill")
                    .font(.headline).padding(.horizontal, 14).padding(.vertical, 8)
                    .foregroundStyle(.black).background(.white, in: .capsule)
                    .opacity(feature.action == .opening(nil) ? 0.4 : 1)
            }.buttonStyle(.plain).accessibilityIdentifier("play-continue")
        } else {
            Link(destination: detail.websiteURL) { Label(AnibelApp.displayName, systemImage: "arrow.up.right.square") }
                .tint(.white)
        }
        Button {
            if feature.authenticated { Task { await feature.setFavorite() } }
            else { signingIn = true }
        } label: {
            Image(systemName: detail.favorite == true ? "heart.fill" : "heart")
                .frame(width: 32, height: 32).background(.white.opacity(0.17), in: .circle)
        }
        .buttonStyle(.plain).accessibilityLabel(detail.favorite == true ? "У абраным" : "У абранае")
    }

    @ViewBuilder private var collectionActions: some View {
        Menu {
            if feature.authenticated {
                ForEach(feature.marks) { status in
                    Button { Task { await feature.setMark(status) } } label: {
                        Text(status.label)
                        if (detail.mark?.status ?? .notselected) == status { Image(systemName: "checkmark") }
                    }
                }
            } else { Button("Увайсці, каб задаць статус") { signingIn = true } }
        } label: {
            Label(detail.mark?.status?.label ?? "Мой статус", systemImage: "checklist")
        }.fixedSize().accessibilityIdentifier("title-status")
        RatingMenu(feature: feature, detail: detail) { signingIn = true }.fixedSize()
    }

    @ViewBuilder private var media: some View {
        if detail.hasEpisodes {
            switch feature.visibleEpisodes {
            case .loading: ProgressView("Загрузка серый…")
            case .failed(let message): FailureView(message: message) { Task { await feature.loadEpisodes() } }
            case .ready(let value):
                if value.items.isEmpty { Text("Серыі пакуль недаступныя.").foregroundStyle(.secondary) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16)], alignment: .leading, spacing: 20) {
                    ForEach(value.items) { episode in
                        EpisodeCard(episode: episode, artwork: detail.wallpaper ?? detail.poster, busy: feature.busy,
                                    opening: feature.action == .opening(episode.id)) { Task { await feature.open(episode) } }
                    }
                }
            }
        }
        if !detail.chapters.isEmpty {
            LazyVStack(spacing: 10) {
                ForEach(detail.chapters) { chapter in
                    Button {
                        feature.reader = ChapterRoute(number: chapter.chapter, chapters: detail.chapters.map(\.chapter))
                    } label: {
                        HStack {
                            Label(chapter.name, systemImage: "book")
                            if let title = chapter.title { Text(title).foregroundStyle(.secondary) }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }

    private var information: some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 14) {
                if let text = detail.description?.plainText, !text.isEmpty {
                    Text(text).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if let genres = detail.genres { Text(genres.map(metadataLabel).joined(separator: " · ")).foregroundStyle(.secondary) }
                if !detail.credits.isEmpty, let kind = CatalogKind(rawValue: detail.mediaType) {
                    Text("Каманда лакалізацыі").font(.title3.bold()).padding(.top, 8)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 164), spacing: 14)], alignment: .leading, spacing: 12) {
                        ForEach(detail.credits) { person in
                            NavigationLink {
                                MacBrowse(mode: .credit(kind, person)).navigationTitle(person.name)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(person.name).fontWeight(.medium).foregroundStyle(.tint)
                                    Text(person.role.label).font(.callout).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("credit-" + person.id)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 10) {
                if let year = detail.year { LabeledContent("Год", value: String(year)) }
                if let studio = detail.studio { LabeledContent("Студыя", value: studio) }
                if let status = detail.status { LabeledContent("Статус", value: metadataLabel(status)) }
                if let country = detail.country { LabeledContent("Краіна", value: metadataLabel(country)) }
                if let languages = detail.language, !languages.isEmpty {
                    LabeledContent("Версіі", value: languages.map(metadataLabel).joined(separator: " · "))
                }
            }.frame(width: 212)
        }
    }
}

struct MacEpisodeCard<Picture: View>: View {
    let episode: Episode
    let preview: VideoPreview?
    let play: () -> Void
    @ViewBuilder let picture: () -> Picture
    @State private var hovered = false

    var body: some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 6) {
                picture().aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { if hovered { Color.black.opacity(0.24).overlay { Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.white) } } }
                    .overlay(alignment: .bottomTrailing) {
                        if let label = episode.sourceLabel ?? preview?.durationLabel {
                            Text(label).font(.caption.monospacedDigit().bold()).foregroundStyle(.white)
                                .padding(5).background(.black.opacity(0.8), in: .rect(cornerRadius: 5)).padding(7)
                        }
                    }.clipShape(.rect(cornerRadius: 9))
                HStack {
                    Text(episode.name).fontWeight(.semibold)
                    if episode.watched == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                }
                Text(episode.title ?? "").foregroundStyle(.secondary).lineLimit(1, reservesSpace: true)
            }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.accessibilityIdentifier("episode-" + episode.id)
    }
}
#endif
