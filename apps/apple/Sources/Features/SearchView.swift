import SwiftUI

struct SearchView: View {
    struct Discovery: Sendable {
        let genres: [String]
        let cards: [MediaCard]

        func artwork(for genre: String) -> String? {
            cards.first { $0.genres?.contains(genre) == true }?.poster
        }
    }
    @Environment(AppModel.self) private var model
    @State private var input = ""
    @State private var query = ""
    @State private var history: [String] = []
    @State private var discovery: LoadState<Discovery> = .loading
    #if !os(tvOS)
    private var tileWidth: CGFloat {
        #if os(macOS)
        160
        #else
        104
        #endif
    }
    #endif

    var body: some View {
        Group {
            #if os(tvOS)
            results.safeAreaInset(edge: .top, spacing: 0) {
                TVSearchField(prompt: "Пошук па назве", text: $input)
                    .frame(maxWidth: 1100).padding(.top, 48)
                    .accessibilityIdentifier("title-search")
                    .onSubmit { submit(input) }
            }
            .ignoresSafeArea(.container, edges: .top)
            #else
            results
                #if os(iOS)
                .searchable(text: $input, placement: .navigationBarDrawer(displayMode: .always), prompt: "Назва анімэ, кіно ці мангі")
                #else
                .searchable(text: $input, prompt: "Назва анімэ, кіно ці мангі")
                #endif
                .onSubmit(of: .search) { submit(input) }
            #endif
        }
        .onChange(of: input) { _, text in if text.isEmpty { query = "" } }
        .task {
            history = (try? await model.core?.call(.searchHistory, as: [String].self)) ?? []
            await load()
        }
    }

    @ViewBuilder private var results: some View {
        if query.isEmpty {
            ScrollView {
                #if os(tvOS)
                TVSearchView(history: history, discovery: discovery, submit: submit) { Task { await load() } }
                #else
                suggestions
                #endif
            }
        } else {
            BrowseView(mode: .search(query)).id(query)
        }
    }

    #if !os(tvOS)
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 24) {
            if !history.isEmpty {
                Text("Нядаўнія запыты").font(.headline)
                ScrollView(.horizontal) {
                    HStack { ForEach(history, id: \.self) { text in Button(text) { submit(text) }.buttonStyle(.bordered).buttonBorderShape(.capsule) } }
                }.scrollIndicators(.hidden)
            }
            switch discovery {
            case .loading: ProgressView("Загрузка…").frame(maxWidth: .infinity).padding(40)
            case .failed(let message): FailureView(message: message) { Task { await load() } }
            case .ready(let data):
                LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 12)], spacing: 12) {
                    ForEach(data.genres, id: \.self) { genre in
                        NavigationLink {
                            BrowseView(mode: .genre(genre)).navigationTitle(metadataLabel(genre)).inlinePageTitle()
                        } label: {
                            Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                                .background(LinearGradient(colors: [.accentColor, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .overlay {
                                    if let address = data.artwork(for: genre) { CoverImage(address: address) }
                                    else { Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.white.opacity(0.3)) }
                                }
                                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom))
                                .overlay(alignment: .bottomLeading) { Text(metadataLabel(genre)).font(.subheadline.bold()).foregroundStyle(.white).padding(12) }
                                .clipShape(.rect(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search-genre-" + genre)
                    }
                }
            }
        }.padding(20)
    }
    #endif

    private func submit(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        input = text
        query = text
        guard !text.isEmpty else { return }
        Task { history = (try? await model.core?.call(.searchHistory, ["action": .string("add"), "query": .string(text)], as: [String].self)) ?? history }
    }
    private func load() async {
        guard let core = model.core else { return }
        if case .ready = discovery { return }
        discovery = .loading
        do {
            let filters: CatalogFilters = try await core.call(.filters)
            let cards: [MediaCard] = (try? await core.call(.trends, ["type": .string("all"), "limit": .integer(30)])) ?? []
            try Task.checkCancellation()
            let genres = Set(filters.genres ?? []).filter { !$0.isEmpty }.sorted { metadataLabel($0).localizedStandardCompare(metadataLabel($1)) == .orderedAscending }
            discovery = .ready(Discovery(genres: genres, cards: cards))
        } catch { if !Task.isCancelled { discovery = .failed(error.localizedDescription) } }
    }
}
