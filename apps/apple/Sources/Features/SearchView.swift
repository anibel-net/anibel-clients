#if !os(macOS)
import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var search = SearchModel()

    private func submit(_ text: String) { search.submit(text, using: model) }

    var body: some View {
        @Bindable var search = search
        Group {
            #if os(tvOS)
            results.safeAreaInset(edge: .top, spacing: 0) {
                TVSearchField(prompt: "Пошук па назве", text: $search.input)
                    .frame(maxWidth: 1100).padding(.top, 48)
                    .accessibilityIdentifier("title-search")
                    .onSubmit { submit(search.input) }
            }
            .ignoresSafeArea(.container, edges: .top)
            #else
            results
                .searchable(text: $search.input, placement: .navigationBarDrawer(displayMode: .always), prompt: "Назва анімэ, кіно ці мангі")
                .onSubmit(of: .search) { submit(search.input) }
            #endif
        }
        .task { await search.load(using: model) }
    }

    @ViewBuilder private var results: some View {
        if search.query.isEmpty {
            ScrollView {
                #if os(tvOS)
                TVSearchView(history: search.history, discovery: search.discovery, submit: submit) { Task { await search.load(using: model) } }
                #else
                suggestions
                #endif
            }
        } else {
            BrowseView(mode: .search(search.query)).id(search.query)
        }
    }

    #if !os(tvOS)
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 24) {
            if !search.history.isEmpty {
                Text("Нядаўнія запыты").font(.headline)
                ScrollView(.horizontal) {
                    HStack { ForEach(search.history, id: \.self) { text in Button(text) { submit(text) }.buttonStyle(.bordered).buttonBorderShape(.capsule) } }
                }.scrollIndicators(.hidden)
            }
            switch search.discovery {
            case .loading: ProgressView("Загрузка…").frame(maxWidth: .infinity).padding(40)
            case .failed(let message): FailureView(message: message) { Task { await search.load(using: model) } }
            case .ready(let data):
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                    ForEach(data.genres, id: \.self) { genre in
                        NavigationLink {
                            BrowseView(mode: .genre(genre))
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
}
#endif
