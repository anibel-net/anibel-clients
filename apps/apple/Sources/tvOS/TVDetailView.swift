#if os(tvOS)
import SwiftUI

struct TVDetailView: View {
    let detail: MediaDetail
    @Bindable var feature: DetailModel
    @State private var showLogin = false

    private var poster: String? { detail.poster ?? feature.card.poster }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 44) {
                TVBanner(artwork: detail.wallpaper, fallback: poster) {
                    VStack(alignment: .leading, spacing: 24) {
                        TVBannerTitle(name: detail.name)
                        HStack(spacing: 24) {
                            MediaIndicators(card: detail.card)
                            if let year = detail.year { Text(String(year)) }
                            if let rating = detail.rating {
                                Label(rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
                            }
                            if let genres = detail.genres, !genres.isEmpty {
                                Text(genres.prefix(2).map(metadataLabel).joined(separator: " · "))
                            }
                        }.font(.subheadline.weight(.medium)).lineLimit(1)
                        if let text = detail.description?.plainText, !text.isEmpty {
                            Text(text).font(.body).lineLimit(2).frame(maxWidth: 1000, alignment: .leading)
                        }
                        if !detail.canContinue {
                            Text("Файлы даступныя на сайце \(AnibelApp.displayName).").font(.subheadline).foregroundStyle(.secondary)
                        }
                        actions
                    }
                }
                if let failure = feature.failure { Text(failure).foregroundStyle(.red).padding(.horizontal, TVLayout.margin) }
                if detail.hasEpisodes { episodes.padding(.horizontal, TVLayout.margin) }
                if !detail.chapters.isEmpty {
                    VStack(alignment: .leading, spacing: 20) {
                        Text("Раздзелы").font(.title3.bold())
                        ForEach(detail.chapters) { chapter in
                            Button {
                                feature.reader = ChapterRoute(number: chapter.chapter, chapters: detail.chapters.map(\.chapter))
                            } label: {
                                Label(chapter.name, systemImage: "book.closed").frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.padding(.horizontal, TVLayout.margin)
                }
                related("Звязаныя тайтлы", cards: detail.relations)
                related("Рэкамендацыі", cards: detail.recommendations)
            }.padding(.bottom, 48)
        }
        .scrollIndicators(.hidden)
        .background(Color.appBackground)
        .ignoresSafeArea(.container, edges: [.top, .horizontal])
        .navigationDestination(isPresented: $showLogin) { TVSignInView() }
    }

    private var actions: some View {
        HStack(spacing: 28) {
            if detail.canContinue {
                Button {
                    Task { await feature.open() }
                } label: {
                    Label("Працягнуць", systemImage: detail.hasEpisodes ? "play.fill" : "book.fill")
                }
            }
            Button {
                if feature.authenticated { Task { await feature.setFavorite() } }
                else { showLogin = true }
            } label: {
                let favorite = detail.favorite == true
                Label(favorite ? "У абраным" : "У абранае", systemImage: favorite ? "checkmark" : "plus")
                    .labelStyle(.iconOnly)
            }
            if feature.authenticated {
                Menu {
                    ForEach(feature.marks) { status in
                        Button {
                            Task { await feature.setMark(status) }
                        } label: {
                            Text(status.label)
                            if (detail.mark?.status ?? .notselected) == status { Image(systemName: "checkmark") }
                        }
                    }
                } label: {
                    Label(detail.mark?.status?.label ?? "Мой статус", systemImage: "checklist")
                }.accessibilityIdentifier("title-status")
            }
            NavigationLink {
                DetailInformation(detail: detail)
            } label: {
                Label("Інфармацыя", systemImage: "info.circle")
            }.accessibilityIdentifier("detail-information")
            DiscussionLink(detail: detail)
            RatingMenu(feature: feature, detail: detail) { showLogin = true }
            if feature.busy { ProgressView() }
        }
        .disabled(feature.busy)
        .buttonBorderShape(.capsule)
        .focusSection()
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 28) {
                Text("Серыі").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                if case .ready(let value) = feature.choices, value.kinds.count > 1 {
                    Picker("Версія", selection: $feature.kind) {
                        ForEach(value.kinds, id: \.self) { Text(metadataLabel($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: CGFloat(value.kinds.count) * 228)
                    .accessibilityIdentifier("episode-version")
                } else if case .ready(let value) = feature.choices, let kind = value.kinds.first {
                    Text(metadataLabel(kind)).font(.headline).foregroundStyle(.secondary)
                }
            }
            switch feature.visibleEpisodes {
            case .loading: ProgressView("Загрузка серый…")
            case .failed(let message): FailureView(message: message) { Task { await feature.loadEpisodes() } }
            case .ready(let value):
                if value.items.isEmpty {
                    Text("Серыі пакуль недаступныя.").foregroundStyle(.secondary)
                } else {
                    TVShelf(items: value.items, columns: 4) { episode in
                        EpisodeCard(episode: episode, artwork: poster ?? detail.wallpaper, busy: feature.busy,
                                    opening: feature.action == .opening(episode.id)) {
                            Task { await feature.open(episode) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func related(_ title: String, cards: [MediaCard]) -> some View {
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 32) {
                Text(title).font(.title3.bold())
                TVShelf(items: cards, columns: TVLayout.columns) { TVPoster(card: $0) }
            }.padding(.horizontal, TVLayout.margin)
        }
    }
}

struct TVEpisodeCard<Picture: View>: View {
    let episode: Episode
    let preview: VideoPreview?
    let play: () -> Void
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        TVCard(title: title, caption: caption) {
            Button(action: play) {
                picture().aspectRatio(16 / 9, contentMode: .fit).modifier(TVCardArtwork())
            }
            .accessibilityIdentifier("episode-" + episode.id)
        }
    }

    private var title: String {
        [episode.name, episode.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var caption: String {
        [episode.sourceLabel, preview?.durationLabel, episode.watched == true ? "Прагледжана" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}
#endif
