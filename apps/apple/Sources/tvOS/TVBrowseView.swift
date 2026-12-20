#if os(tvOS)
import SwiftUI

struct TVBrowseView: View {
    @Environment(AppModel.self) private var model
    @Bindable var browser: BrowseModel
    @Binding var showFilters: Bool
    @FocusState private var focusedPoster: MediaCard.ID?

    private var firstPoster: MediaCard.ID? {
        if case .ready(let page) = browser.state { page.docs.first?.id } else { nil }
    }

    var body: some View {
        Group {
            switch browser.state {
            case .loading: ProgressView("Загрузка…")
            case .failed(let message):
                FailureView(message: message) { Task { await browser.load(model, reload: true) } }
            case .ready(let page):
                if page.docs.isEmpty {
                    ContentUnavailableView("Пакуль нічога няма", systemImage: "rectangle.stack",
                                           description: Text("Змяніце запыт або вярніцеся пазней."))
                } else {
                    results(page)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            if browser.showsCatalogTypes {
                controls.padding(.top, 48)
            }
        }
        .ignoresSafeArea(.container, edges: browser.showsCatalogTypes ? .top : [])
        .onChange(of: firstPoster) { _, id in
            if browser.showsCatalogTypes, let id { focusedPoster = id }
        }
    }

    private var controls: some View {
        HStack(spacing: 28) {
            if case .genre(let name) = browser.mode {
                Text(metadataLabel(name)).font(.title3.bold()).lineLimit(1)
            }
            Spacer(minLength: 0)
            Menu {
                Picker("Тып", selection: $browser.kind) {
                    ForEach(CatalogKind.allCases) { Text($0.label).tag($0) }
                }
            } label: {
                HStack { Text(browser.kind.label); Image(systemName: "chevron.down").font(.caption.bold()) }
            }.accessibilityIdentifier("catalog-types")
            Button { showFilters = true } label: {
                Label(browser.filterLabel, systemImage: "line.3.horizontal.decrease")
            }.accessibilityIdentifier("catalog-filters")
        }
        .buttonBorderShape(.capsule)
        .focusSection()
    }

    private func results(_ page: MediaPage) -> some View {
        ScrollView {
            LazyVGrid(columns: TVLayout.posterColumns, alignment: .leading, spacing: 44) {
                ForEach(page.docs) { card in
                    TVPoster(card: card).focused($focusedPoster, equals: card.id)
                }
            }
            .padding(.top, 36)
            .focusSection()
            if let error = browser.moreError { Text(error).foregroundStyle(.red) }
            if page.hasMore {
                Button {
                    Task { await browser.loadMore(page, using: model) }
                } label: {
                    if browser.loadingMore { ProgressView() } else { Text("Паказаць яшчэ") }
                }.disabled(browser.loadingMore).padding(.vertical, 40)
            }
        }
        .scrollIndicators(.hidden)
    }
}

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var list = PersonalList.favorites

    var body: some View {
        if model.session?.authenticated == true {
            VStack(alignment: .trailing) {
                Picker("Спіс", selection: $list) {
                    ForEach(PersonalList.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.menu)
                BrowseView(mode: .library(list)).id(list)
            }
        } else {
            ContentUnavailableView {
                Label("Ваша калекцыя", systemImage: "bookmark")
            } description: {
                Text("Увайдзіце ў \(AnibelApp.displayName), каб адкрыць абранае і асабістыя спісы.")
            } actions: {
                NavigationLink("Увайсці") { TVSignInView() }
            }
        }
    }
}
#endif
