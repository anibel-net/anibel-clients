import SwiftUI

struct SearchView: View {
    private struct Discovery: Sendable { let genres: [String]; let cards: [MediaCard] }
    @Environment(AppModel.self) private var model
    @State private var input = ""
    @State private var query = ""
    @State private var history: [String] = []
    @State private var discovery: LoadState<Discovery> = .loading
    private var tileWidth: CGFloat {
        #if os(tvOS)
        210
        #elseif os(macOS)
        160
        #else
        104
        #endif
    }
    var body: some View {
        Group {
            if query.isEmpty {
                ScrollView {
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
                                                if let card = data.cards.first(where: { $0.genres?.contains(genre) == true }) { CoverImage(address: card.poster) }
                                                else { Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.white.opacity(0.3)) }
                                            }
                                            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom))
                                            .overlay(alignment: .bottomLeading) { Text(metadataLabel(genre)).font(.subheadline.bold()).foregroundStyle(.white).padding(12) }
                                            .clipShape(.rect(cornerRadius: 14))
                                    }
                                    #if os(tvOS)
                                    .buttonStyle(.card)
                                    #else
                                    .buttonStyle(.plain)
                                    #endif
                                    .accessibilityIdentifier("search-genre-" + genre)
                                }
                            }
                        }
                    }.padding(20)
                }
            } else { BrowseView(mode: .search(query)) }
        }
        #if os(iOS)
        .searchable(text: $input, placement: .navigationBarDrawer(displayMode: .always), prompt: "Назва анімэ, кіно ці мангі")
        #else
        .searchable(text: $input, prompt: "Назва анімэ, кіно ці мангі")
        #endif
        .onSubmit(of: .search) { submit(input) }
        .onChange(of: input) { _, text in if text.isEmpty { query = "" } }
        .task {
            history = (try? await model.core?.call(.searchHistory, as: [String].self)) ?? []
            await load()
        }
    }
    private func submit(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        input = text
        query = text
        guard !text.isEmpty else { return }
        Task { history = (try? await model.core?.call(.searchHistory, ["action": .string("add"), "query": .string(text)], as: [String].self)) ?? history }
    }
    private func load() async {
        guard let core = model.core else { return }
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
