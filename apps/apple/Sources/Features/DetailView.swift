import SwiftUI

struct DetailView: View {
    private enum Action: Equatable { case opening(String?), favorite, mark }
    private enum Sheet: Identifiable {
        case information, account
        var id: Self { self }
    }
    let card: MediaCard
    @Environment(AppModel.self) private var model
    @State private var state: LoadState<MediaDetail> = .loading
    @State private var choices: LoadState<EpisodeChoices> = .loading
    @State private var kind = "dub"
    @State private var action: Action?
    @State private var marks: [TitleStatus] = []
    @State private var failure: String?
    @State private var sheet: Sheet?
    @State private var reader: ChapterRoute?
    #if os(tvOS)
    @FocusState private var continueFocused: Bool
    #endif
    private var busy: Bool { action != nil }
    var body: some View {
        Group {
            switch state {
            case .loading: ProgressView("Загрузка…")
            case .failed(let message): FailureView(message: message) { Task { await load() } }
            case .ready(let detail):
                GeometryReader { geometry in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 32) {
                            hero(detail, width: geometry.size.width)
                            if let failure { Text(failure).foregroundStyle(.red).padding(.horizontal, 24) }
                            if detail.mediaType == "anime" || detail.mediaType == "cinema" { episodeSection(detail) }
                            if !detail.chapters.isEmpty { chapterSection(detail) }
                            #if !os(tvOS)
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
                            #endif
                            if !detail.relations.isEmpty { relatedRow("Звязаныя тайтлы", cards: detail.relations) }
                            if !detail.recommendations.isEmpty { relatedRow("Рэкамендацыі", cards: detail.recommendations) }
                            if !detail.credits.isEmpty {
                                VStack(alignment: .leading, spacing: 16) {
                                    Text("Каманда лакалізацыі").font(.title2.bold()).padding(.horizontal, 24)
                                    ScrollView(.horizontal) {
                                        LazyHStack(alignment: .top, spacing: 20) {
                                            ForEach(detail.credits) { person in
                                                VStack(spacing: 8) {
                                                    AccountAvatar(address: nil, name: person.name, size: 78)
                                                    Text(person.name).font(.subheadline).lineLimit(2)
                                                    Text(person.role.label).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                                }.multilineTextAlignment(.center).frame(width: 110)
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
            }
        }
        .navigationTitle(card.name).inlinePageTitle().softScrollEdges()
        #if !os(tvOS)
        .toolbar {
            if case .ready(let detail) = state {
                ToolbarItem(placement: .primaryAction) { ShareLink(item: detail.websiteURL) { Label("Падзяліцца", systemImage: "square.and.arrow.up") } }
            }
        }
        #endif
        .task(id: card.id) { await load() }
        .onChange(of: model.session?.revision) { _, _ in Task { await load(force: true) } }
        .navigationDestination(item: $reader) { route in ReaderView(slug: card.slug, initial: route) }
        .task(id: kind) {
            if case .ready = state {
                if case .ready(let value) = choices, value.selectedKind == kind { return }
                await loadEpisodes()
            }
        }
        .sheet(item: $sheet) { selection in
            NavigationStack {
                Group {
                    switch selection {
                    case .information: if case .ready(let detail) = state { DetailInformation(detail: detail) }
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
                    Text(([CatalogKind(rawValue: detail.mediaType)?.label ?? detail.mediaType] + (detail.genres ?? []).prefix(2).map(metadataLabel)).joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        if ["anime", "cinema", "manga"].contains(detail.mediaType) {
                            Button { Task { await continueTitle(detail) } } label: {
                                Label("Працягнуць", systemImage: detail.mediaType == "manga" ? "book.fill" : "play.fill").font(.headline).frame(minWidth: 160)
                                    .opacity(action == .opening(nil) ? 0 : 1).overlay { if action == .opening(nil) { ProgressView().tint(Color.appBackground) } }
                            }.primaryMediaAction().disabled(busy)
                            #if os(tvOS)
                            .focused($continueFocused)
                            .onAppear { continueFocused = true }
                            #endif
                        }
                        Button {
                            if model.session?.authenticated == true { Task { await setFavorite(detail) } }
                            else { sheet = .account }
                        } label: { Image(systemName: detail.favorite == true ? "checkmark" : "plus").font(.title2).frame(width: 28, height: 28)
                                .opacity(action == .favorite ? 0 : 1).overlay { if action == .favorite { ProgressView() } } }
                            .buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.large).tint(.primary).disabled(busy)
                            .accessibilityLabel(detail.favorite == true ? "У абраным" : "У абранае")
                    }
                    Menu {
                        if model.session?.authenticated == true {
                            ForEach(marks) { status in
                                Button { Task { await setMark(status, detail: detail) } } label: {
                                    Text(status.label)
                                    if detail.mark?.status == status || (detail.mark == nil && status == .notselected) { Image(systemName: "checkmark") }
                                }.accessibilityIdentifier("title-status-" + status.rawValue)
                            }
                        } else { Button("Увайсці, каб задаць статус") { sheet = .account } }
                    } label: {
                        Label(detail.mark?.status?.label ?? "Мой статус", systemImage: "checklist").font(.subheadline.weight(.semibold))
                            .opacity(action == .mark ? 0 : 1).overlay { if action == .mark { ProgressView() } }
                    }.buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(busy).accessibilityIdentifier("title-status")
                    if detail.mediaType == "books" || detail.mediaType == "games" {
                        #if !os(tvOS)
                        Link("Адкрыць на Anibel", destination: detail.websiteURL).buttonStyle(.bordered).buttonBorderShape(.capsule)
                        #else
                        Text("Файлы даступныя на сайце Anibel.").font(.subheadline).foregroundStyle(.secondary)
                        #endif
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
        }
    }
    @ViewBuilder private func episodeSection(_ detail: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Серыі").font(.title2.bold())
                Spacer()
                if case .ready(let value) = choices {
                    if value.kinds.count > 1 {
                        Picker("Версія", selection: $kind) {
                            ForEach(value.kinds, id: \.self) { Text(metadataLabel($0)).tag($0) }
                        }.pickerStyle(.menu)
                    }
                    NavigationLink {
                        List {
                            if let failure { Text(failure).foregroundStyle(.red) }
                            ForEach(value.items) { episode in
                                EpisodeCard(episode: episode, artwork: detail.wallpaper ?? detail.poster, busy: busy, opening: action == .opening(episode.id), compact: true) { Task { await play(episode) } }
                                    #if !os(tvOS)
                                    .listRowSeparator(.hidden)
                                    #endif
                            }
                        }.listStyle(.plain).navigationTitle("Усе серыі").inlinePageTitle().softScrollEdges()
                    } label: { Image(systemName: "list.bullet") }.accessibilityLabel("Усе серыі")
                }
            }.padding(.horizontal, 24)
            switch choices {
            case .loading: ProgressView("Загрузка серый…").padding(.horizontal, 24)
            case .failed(let message):
                Text(message).foregroundStyle(.secondary).padding(.horizontal, 24)
                Button("Паспрабаваць яшчэ") { Task { await loadEpisodes() } }.padding(.horizontal, 24)
            case .ready(let value):
                if value.items.isEmpty { Text("Серыі пакуль недаступныя.").foregroundStyle(.secondary).padding(.horizontal, 24) }
                else {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(value.items) { episode in EpisodeCard(episode: episode, artwork: detail.wallpaper ?? detail.poster, busy: busy, opening: action == .opening(episode.id)) { Task { await play(episode) } }.frame(width: 278) }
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
    private func load(force: Bool = false) async {
        guard let core = model.core else { return }
        if !force, case .ready(let detail) = state, detail.slug == card.slug, detail.mediaType == card.mediaType { return }
        let revision = model.session?.revision
        state = .loading
        do {
            let detail: MediaDetail = try await core.call(.media, ["slug": .string(card.slug), "mediaType": .string(card.mediaType)])
            try Task.checkCancellation()
            guard model.session?.revision == revision else { return }
            state = .ready(detail)
            let mediaKind: MediaKind = try await core.call(.mediaKind, ["mediaType": .string(detail.mediaType)])
            try Task.checkCancellation()
            guard model.session?.revision == revision else { return }
            marks = mediaKind.marks
            if detail.mediaType == "anime" || detail.mediaType == "cinema" { await loadEpisodes() }
        } catch { if !Task.isCancelled, model.session?.revision == revision { state = .failed(error.localizedDescription) } }
    }
    private func loadEpisodes() async {
        guard let core = model.core, case .ready(let detail) = state, detail.mediaType == "anime" || detail.mediaType == "cinema" else { return }
        let requested = kind
        let revision = model.session?.revision
        choices = .loading
        do {
            let value: EpisodeChoices = try await core.call(.episodeChoices, ["mediaId": .string(detail.mediaId), "kind": .string(requested)])
            try Task.checkCancellation()
            guard kind == requested, model.session?.revision == revision else { return }
            choices = .ready(value)
            kind = value.selectedKind
        } catch { if !Task.isCancelled, kind == requested, model.session?.revision == revision { choices = .failed(error.localizedDescription) } }
    }
    private func continueTitle(_ detail: MediaDetail) async {
        guard let core = model.core, !busy else { return }
        if detail.mediaType == "manga" {
            action = .opening(nil)
            failure = nil
            defer { action = nil }
            do {
                let value: ContinueChapter = try await core.call(.continueChapter, ["mediaId": .string(detail.mediaId), "slug": .string(detail.slug)])
                guard let number = value.chapter else { throw CoreFailure(code: "not_found", message: "No chapter") }
                reader = ChapterRoute(number: number, chapters: value.chapters)
            } catch { failure = error.localizedDescription }
        } else { await play() }
    }
    private func play(_ episode: Episode? = nil) async {
        guard case .ready(let detail) = state, !busy else { return }
        action = .opening(episode?.id)
        failure = nil
        defer { action = nil }
        do { try await model.openPlayer(for: detail, episode: episode) }
        catch { failure = error.localizedDescription }
    }
    private func setFavorite(_ detail: MediaDetail) async {
        guard let core = model.core, !busy else { return }
        action = .favorite
        defer { action = nil }
        do {
            let result: FavoriteResult = try await core.call(.setFavorite, ["mediaId": .string(detail.mediaId), "mediaType": .string(detail.mediaType), "selected": .bool(detail.favorite != true)])
            var next = detail
            next.favorite = result.selected
            state = .ready(next)
        } catch { failure = error.localizedDescription }
    }
    private struct FavoriteResult: Decodable, Sendable { let selected: Bool }
    private func setMark(_ status: TitleStatus, detail: MediaDetail) async {
        guard let core = model.core, !busy else { return }
        action = .mark
        failure = nil
        defer { action = nil }
        do {
            let result: MarkResult = try await core.call(.setMark, ["mediaId": .string(detail.mediaId), "mediaType": .string(detail.mediaType), "status": .string(status.rawValue), "current": .string(detail.mark?.status?.rawValue ?? "notselected")])
            var next = detail
            next.mark = result.mark
            state = .ready(next)
        } catch { failure = error.localizedDescription }
    }
    private struct MarkResult: Decodable, Sendable { let mark: TitleMark? }
}
