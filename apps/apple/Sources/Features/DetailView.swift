import SwiftUI

struct DetailView: View {
    @State private var feature: DetailModel

    init(card: MediaCard, model: AppModel) {
        _feature = State(initialValue: DetailModel(card: card, model: model))
    }

    var body: some View {
        @Bindable var feature = feature
        Group {
            switch feature.state {
            case .loading: ProgressView("Загрузка…")
            case .failed(let message): FailureView(message: message) { Task { await feature.load() } }
            case .ready(let detail):
                Group {
                    #if os(tvOS)
                    TVDetailView(detail: detail, feature: feature)
                    #elseif os(macOS)
                    MacDetailView(detail: detail, feature: feature)
                    #else
                    DetailContent(detail: detail, feature: feature)
                    #endif
                }
                .task(id: feature.kind) { await feature.loadEpisodes() }
            }
        }
        #if !os(tvOS)
        .navigationTitle(feature.card.name).inlinePageTitle().softScrollEdges()
        #endif
        .task(id: feature.accountRevision) { await feature.load() }
        .navigationDestination(item: $feature.reader) { route in
            ReaderView(slug: feature.card.slug, initial: route)
        }
    }
}

#if os(iOS)
private struct DetailContent: View {
    private enum Sheet: Identifiable {
        case information, account
        var id: Self { self }
    }
    let detail: MediaDetail
    @Bindable var feature: DetailModel
    @State private var sheet: Sheet?
    @State private var selectedCredit: LocalizationCredit?

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    hero(detail, width: geometry.size.width)
                    if let failure = feature.failure { Text(failure).foregroundStyle(.red).padding(.horizontal, 24) }
                    if detail.hasEpisodes { episodeSection(detail) }
                    if !detail.chapters.isEmpty { chapterSection(detail) }
                    if let address = detail.trailer, let url = URL(string: address), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Трэйлер").font(.title2.bold())
                            Link(destination: url) {
                                Color.clear.frame(height: 180).overlay { CoverImage(address: detail.wallpaper ?? detail.poster) }
                                    .overlay(.black.opacity(0.25)).overlay { Label("Адкрыць трэйлер", systemImage: "play.circle.fill").font(.headline).foregroundStyle(.white) }
                                    .clipShape(.rect(cornerRadius: 16))
                            }
                        }.padding(.horizontal, 24)
                    }
                    if !detail.relations.isEmpty { relatedRow("Звязаныя тайтлы", cards: detail.relations) }
                    if !detail.recommendations.isEmpty { relatedRow("Рэкамендацыі", cards: detail.recommendations) }
                    if !detail.credits.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Каманда лакалізацыі").font(.title2.bold()).padding(.horizontal, 24)
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 20) {
                                    ForEach(detail.credits) { person in
                                        Button { selectedCredit = person } label: {
                                            VStack(spacing: 8) {
                                                AccountAvatar(address: nil, name: person.name, size: 78)
                                                Text(person.name).font(.subheadline).lineLimit(2)
                                                Text(person.role.label).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                            }.multilineTextAlignment(.center).frame(width: 110)
                                        }.buttonStyle(.plain)
                                    }
                                }.padding(.horizontal, 24)
                            }.scrollIndicators(.hidden)
                        }
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Пра тайтл").font(.title2.bold())
                        Button { sheet = .information } label: {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(detail.name).font(.title3.bold())
                                if let genres = detail.genres, !genres.isEmpty { Text(genres.map(metadataLabel).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                                if let text = detail.description?.plainText, !text.isEmpty { Text(text).font(.body).foregroundStyle(.secondary).lineLimit(4) }
                                Label("Больш", systemImage: "chevron.right").font(.subheadline.weight(.semibold))
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).background(.primary.opacity(0.06), in: .rect(cornerRadius: 20))
                        }.buttonStyle(.plain).accessibilityIdentifier("detail-information")
                        DetailFacts(detail: detail)
                    }.padding(.horizontal, 24).padding(.bottom, 36)
                }
            }.background(Color.appBackground)
            #if os(iOS)
            .ignoresSafeArea(.container, edges: .top)
            #endif
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: detail.websiteURL) { Label("Падзяліцца", systemImage: "square.and.arrow.up") }
            }
        }
        .navigationDestination(item: $selectedCredit) { person in
            BrowseView(mode: .credit(CatalogKind(rawValue: detail.mediaType) ?? .anime, person))
        }
        .sheet(item: $sheet) { selection in
            NavigationStack {
                Group {
                    switch selection {
                    case .information:
                        DetailInformation(detail: detail) { person in
                            sheet = nil
                            selectedCredit = person
                        }
                    case .account: SettingsView()
                    }
                }
                .toolbar { ToolbarItem(placement: .primaryAction) { Button("Закрыць", systemImage: "xmark") { sheet = nil } } }
            }.inlinePageTitle().softScrollEdges()
        }
    }
    private func hero(_ detail: MediaDetail, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Color.clear.overlay { CoverImage(address: width < 600 ? detail.poster ?? detail.wallpaper : detail.wallpaper ?? detail.poster) }.clipped().accessibilityHidden(true)
                LinearGradient(stops: [.init(color: Color.appBackground.opacity(0.2), location: 0), .init(color: .clear, location: 0.25), .init(color: Color.appBackground.opacity(0.65), location: 0.72), .init(color: .appBackground, location: 1)], startPoint: .top, endPoint: .bottom)
                VStack(spacing: 16) {
                    Text(detail.name).font(.largeTitle.bold()).multilineTextAlignment(.center).lineLimit(3)
                    HStack(spacing: 12) {
                        MediaIndicators(card: detail.card)
                        Text((detail.genres ?? []).prefix(2).map(metadataLabel).joined(separator: " · "))
                    }.font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        if detail.canContinue {
                            Button { Task { await feature.open() } } label: {
                                Label("Працягнуць", systemImage: detail.mediaType == "manga" ? "book.fill" : "play.fill").font(.headline).frame(minWidth: 160)
                                    .opacity(feature.action == .opening(nil) ? 0 : 1).overlay { if feature.action == .opening(nil) { ProgressView().tint(Color.appBackground) } }
                            }.primaryMediaAction().disabled(feature.busy)
                        }
                        Button {
                            if feature.authenticated { Task { await feature.setFavorite() } }
                            else { sheet = .account }
                        } label: { Image(systemName: detail.favorite == true ? "checkmark" : "plus").font(.title2).frame(width: 28, height: 28)
                                .opacity(feature.action == .favorite ? 0 : 1).overlay { if feature.action == .favorite { ProgressView() } } }
                            .buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.large).tint(.primary).disabled(feature.busy)
                            .accessibilityLabel(detail.favorite == true ? "У абраным" : "У абранае")
                    }
                    HStack(spacing: 12) {
                        Menu {
                            if feature.authenticated {
                                ForEach(feature.marks) { status in
                                    Button { Task { await feature.setMark(status) } } label: {
                                        Text(status.label)
                                        if detail.mark?.status == status || (detail.mark == nil && status == .notselected) { Image(systemName: "checkmark") }
                                    }.accessibilityIdentifier("title-status-" + status.rawValue)
                                }
                            } else { Button("Увайсці, каб задаць статус") { sheet = .account } }
                        } label: {
                            Label(detail.mark?.status?.label ?? "Мой статус", systemImage: "checklist").font(.subheadline.weight(.semibold))
                                .opacity(feature.action == .mark ? 0 : 1).overlay { if feature.action == .mark { ProgressView() } }
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(feature.busy).accessibilityIdentifier("title-status")
                        RatingMenu(feature: feature, detail: detail) { sheet = .account }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
                    }
                    if detail.mediaType == "books" || detail.mediaType == "games" {
                        Link("Адкрыць на \(AnibelApp.displayName)", destination: detail.websiteURL).buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }.padding(.horizontal, 24).padding(.bottom, 24).frame(maxWidth: 760)
            }.frame(height: width < 600 ? min(780, max(580, width * 1.55)) : 500)
            Button { sheet = .information } label: {
                VStack(alignment: .leading, spacing: 10) {
                    if let text = detail.description?.plainText, !text.isEmpty { Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    HStack {
                        if let year = detail.year { Text(String(year)) }
                        if let rating = detail.rating { Label(rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill") }
                        Spacer()
                        Text("БОЛЬШ").font(.caption.bold())
                    }.font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24)
            }.buttonStyle(.plain).accessibilityIdentifier("detail-summary")
            DiscussionLink(detail: detail)
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .padding(.horizontal, 24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder private func episodeSection(_ detail: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Серыі").font(.title2.bold())
                Spacer()
                if case .ready(let value) = feature.choices {
                    if value.kinds.count > 1 {
                        Picker("Версія", selection: $feature.kind) {
                            ForEach(value.kinds, id: \.self) { Text(metadataLabel($0)).tag($0) }
                        }.pickerStyle(.menu)
                    }
                    NavigationLink {
                        List {
                            if let failure = feature.failure { Text(failure).foregroundStyle(.red) }
                            ForEach(value.items) { episode in
                                EpisodeCard(episode: episode, artwork: detail.wallpaper ?? detail.poster, busy: feature.busy, opening: feature.action == .opening(episode.id), compact: true) { Task { await feature.open(episode) } }
                                    .listRowSeparator(.hidden)
                            }
                        }.listStyle(.plain).navigationTitle("Усе серыі").inlinePageTitle().softScrollEdges()
                    } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("Усе серыі")
                    .disabled(value.selectedKind != feature.kind)
                }
            }.padding(.horizontal, 24)
            switch feature.visibleEpisodes {
            case .loading: ProgressView("Загрузка серый…").padding(.horizontal, 24)
            case .failed(let message):
                Text(message).foregroundStyle(.secondary).padding(.horizontal, 24)
                Button("Паспрабаваць яшчэ") { Task { await feature.loadEpisodes() } }.padding(.horizontal, 24)
            case .ready(let value):
                if value.items.isEmpty { Text("Серыі пакуль недаступныя.").foregroundStyle(.secondary).padding(.horizontal, 24) }
                else {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(value.items) { episode in EpisodeCard(episode: episode, artwork: detail.wallpaper ?? detail.poster, busy: feature.busy, opening: feature.action == .opening(episode.id)) { Task { await feature.open(episode) } }.frame(width: 278) }
                        }.scrollTargetLayout().padding(.horizontal, 24).padding(.vertical, 4)
                    }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }
    private func chapterSection(_ detail: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Раздзелы").font(.title2.bold())
            ForEach(detail.chapters) { chapter in
                NavigationLink { ReaderView(slug: detail.slug, initial: ChapterRoute(number: chapter.chapter, chapters: detail.chapters.map(\.chapter))) } label: { Label(chapter.name, systemImage: "book.closed").frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(.bordered)
            }
        }.padding(.horizontal, 24)
    }
    private func relatedRow(_ title: String, cards: [MediaCard]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.bold()).padding(.horizontal, 24)
            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 14) { ForEach(cards) { TitleCard(card: $0).frame(width: 132) } }.padding(.horizontal, 24) }.scrollIndicators(.hidden)
        }
    }
}
#endif
