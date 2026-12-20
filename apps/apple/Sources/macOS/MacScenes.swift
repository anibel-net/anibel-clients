#if os(macOS)
import SwiftUI

struct MacScenes: Scene {
    let model: AppModel
    let appearance: AppAppearance
    @State private var player = MacPlaybackWindow()

    var body: some Scene {
        Window(AnibelApp.displayName, id: "library") {
            Group {
                switch model.startup {
                case .idle, .loading: ProgressView("Адкрываем \(AnibelApp.displayName)…")
                case .failed(let message):
                    FailureView(message: message) {
                        model.startup = .idle
                        Task { await model.start() }
                    }
                case .ready: MacLibrary()
                }
            }
            .frame(minWidth: 860, minHeight: 540)
            .environment(model)
            .preferredColorScheme(appearance.colorScheme)
            .onChange(of: model.destination?.id, initial: true) { _, _ in
                player.showDestination(of: model)
            }
            .task { await model.start() }
        }
        .defaultSize(width: 1220, height: 800)
        .commands { SidebarCommands() }

        Settings {
            MacSettings()
                .environment(model)
                .preferredColorScheme(appearance.colorScheme)
        }
    }
}

private enum MacPage: Hashable {
    case home, updates, search, catalog(CatalogKind), collection(PersonalList)
}

struct MacLibrary: View {
    @Environment(AppModel.self) private var model
    @State private var selection: MacPage? = .home
    @State private var search = SearchModel()
    @State private var searching = false
    @State private var signingIn = false

    var body: some View {
        @Bindable var search = search
        NavigationSplitView {
            List(selection: $selection) {
                Label("Галоўная", systemImage: "house").tag(MacPage.home)
                Label("Абнаўленні", systemImage: "clock").tag(MacPage.updates)
                Label("Пошук", systemImage: "magnifyingglass").tag(MacPage.search)
                Section("Каталог") {
                    ForEach(CatalogKind.allCases) { kind in
                        Label(kind.label, systemImage: kind.symbol)
                            .tag(MacPage.catalog(kind)).accessibilityIdentifier("catalog-" + kind.rawValue)
                    }
                }
                Section("Мая калекцыя") {
                    ForEach(PersonalList.allCases) { list in
                        Label(list.label, systemImage: list.symbol).tag(MacPage.collection(list))
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 178, ideal: 212, max: 290)
            .safeAreaInset(edge: .bottom, spacing: 0) { account }
        } detail: {
            NavigationStack {
                content
                    .navigationDestination(for: MediaCard.self) { card in DetailView(card: card, model: model) }
            }
            .id(selection)
        }
        .searchable(text: $search.input, isPresented: $searching, placement: .toolbar, prompt: "Пошук па назве")
        .onChange(of: searching) { _, active in if active { selection = .search } }
        .onChange(of: selection) { _, page in searching = page == .search }
        .onSubmit(of: .search) {
            selection = .search
            search.submit(search.input, using: model)
        }
        .sheet(isPresented: $signingIn) { MacSignIn() }
    }

    @ViewBuilder private var content: some View {
        switch selection ?? .home {
        case .home: MacHome().navigationTitle("Галоўная")
        case .updates: MacBrowse(mode: .updates(.all)).navigationTitle("Абнаўленні")
        case .search: MacSearch(search: search).navigationTitle("Пошук")
        case .catalog(let kind): MacBrowse(mode: .catalog, kind: kind).navigationTitle(kind.label)
        case .collection(let list):
            Group {
                if model.session?.authenticated == true {
                    MacBrowse(mode: .library(list))
                } else {
                    ContentUnavailableView {
                        Label(list.label, systemImage: list.symbol)
                    } description: {
                        Text("Увайдзіце, каб адкрыць сваю калекцыю.")
                    } actions: {
                        Button("Увайсці") { signingIn = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle(list.label)
        }
    }

    private var account: some View {
        HStack(spacing: 10) {
            if model.session?.authenticated == true {
                SettingsLink { accountLabel(model.session?.username ?? AnibelApp.displayName) }
            } else {
                Button { signingIn = true } label: { accountLabel("Увайсці") }
                    .accessibilityIdentifier("mac-account")
            }
            SettingsLink { Label("Налады", systemImage: "gearshape").labelStyle(.iconOnly) }
                .help("Налады (⌘,)")
                .accessibilityIdentifier("mac-settings")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.bar)
    }

    private func accountLabel(_ title: String) -> some View {
        HStack(spacing: 9) {
            AccountAvatar(address: model.session?.avatar, name: model.session?.username, size: 29)
            Text(title).fontWeight(.medium).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

private extension PersonalList {
    var symbol: String {
        switch self {
        case .favorites: "heart"
        case .inprogress: "play.circle"
        case .done: "checkmark.circle"
        case .planned: "bookmark"
        case .dropped: "pause.circle"
        }
    }
}
#endif
