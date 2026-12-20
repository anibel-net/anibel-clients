#if os(tvOS)
import SwiftUI

struct TVSearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 24) {
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button("Ачысціць", systemImage: "xmark") { text = "" }
                    .labelStyle(.iconOnly).buttonBorderShape(.circle)
            }
        }
        .focusSection()
    }
}

struct TVSearchView: View {
    let history: [String]
    let discovery: LoadState<SearchModel.Discovery>
    let submit: (String) -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            if !history.isEmpty {
                Text("Нядаўнія запыты").font(.title3.bold())
                ScrollView(.horizontal) {
                    HStack(spacing: 28) {
                        ForEach(history, id: \.self) { text in
                            Button(text) { submit(text) }.buttonBorderShape(.capsule)
                        }
                    }
                }.scrollClipDisabled().scrollIndicators(.hidden).focusSection()
            }
            switch discovery {
            case .loading: ProgressView("Загрузка…").frame(maxWidth: .infinity, minHeight: 300)
            case .failed(let message): FailureView(message: message, retry: retry)
            case .ready(let data):
                Text("Жанры").font(.title3.bold())
                let columns = Array(repeating: GridItem(.flexible(), spacing: TVLayout.spacing), count: 4)
                LazyVGrid(columns: columns, spacing: TVLayout.spacing) {
                    ForEach(data.genres, id: \.self) { genre in
                        NavigationLink {
                            BrowseView(mode: .genre(genre))
                        } label: {
                            tile(genre, artwork: data.artwork(for: genre))
                        }
                        .buttonStyle(.card)
                        .accessibilityIdentifier("search-genre-" + genre)
                    }
                }.focusSection()
            }
        }.padding(.vertical, 40)
    }

    private func tile(_ genre: String, artwork: String?) -> some View {
        Color.clear.aspectRatio(16 / 9, contentMode: .fit)
            .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                if let artwork { CoverImage(address: artwork) }
                else { Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.white.opacity(0.3)) }
            }
            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.86)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottomLeading) {
                Text(metadataLabel(genre)).font(.headline).foregroundStyle(.white).lineLimit(2).padding(24)
            }
            .modifier(TVCardArtwork())
    }
}
#endif
