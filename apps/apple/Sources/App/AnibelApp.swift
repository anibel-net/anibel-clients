import SwiftUI

@main
struct AnibelApp: App {
    @State private var model = AppModel()
    @AppStorage("appearance") private var appearance = AppAppearance.system
    var body: some Scene {
        WindowGroup {
            AppRoot()
                .environment(model)
                .softScrollEdges()
                .preferredColorScheme(appearance.colorScheme)
                .task { await model.start() }
                #if os(macOS)
                .frame(minWidth: 760, minHeight: 600)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1080, height: 760)
        #endif
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { switch self { case .system: "Як у сістэме"; case .light: "Светлы"; case .dark: "Цёмны" } }
    var colorScheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

enum LoadState<Value: Sendable>: Sendable {
    case loading, ready(Value), failed(String)
}

@MainActor @Observable
final class AppModel {
    enum Startup { case idle, loading, ready(CoreClient), failed(String) }
    private enum Playback { case idle, opening, active(PlayerSession) }
    #if DEBUG
    nonisolated static let fixtureDirectory = ProcessInfo.processInfo.environment["ANIBEL_TEST_DATA_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
    #else
    nonisolated static let fixtureDirectory: URL? = nil
    #endif
    var startup = Startup.idle
    var session: Session?
    var accountNotice: String?
    private var playback = Playback.idle
    var player: PlayerSession? { if case .active(let session) = playback { session } else { nil } }
    private var credentials: CredentialStore.Type? { Self.fixtureDirectory == nil ? CredentialStore.self : nil }
    var core: CoreClient? { if case .ready(let core) = startup { core } else { nil } }
    func start() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ANIBEL_UNIT_TESTS"] == "1" { return }
        #endif
        guard case .idle = startup else { return }
        startup = .loading
        var opened: CoreClient?
        do {
            #if os(tvOS)
            let base = URL.cachesDirectory
            #else
            let base = URL.applicationSupportDirectory
            #endif
            let client: CoreClient
            if let directory = Self.fixtureDirectory {
                let server = "http://127.0.0.1:8774"
                client = try await CoreClient.open(directory: directory, baseURL: server + "/graphql", videoBaseURL: server)
            } else {
                client = try await CoreClient.open(directory: base.appendingPathComponent("Anibel", isDirectory: true))
            }
            opened = client
            let capabilities: CoreCapabilities = try await client.call(.capabilities)
            guard capabilities.protocolVersion == 2 else { throw CoreFailure(code: "protocol", message: "Unsupported core protocol") }
            do {
                if let saved = try credentials?.read() {
                    let _: CoreStatus = try await client.call(.setToken, saved.restoreArgs)
                }
            } catch { accountNotice = "Не ўдалося адкрыць захаваны ўліковы запіс. Увайдзіце яшчэ раз." }
            session = try await client.call(.session)
            startup = .ready(client)
        } catch {
            if let opened { await opened.close() }
            startup = .failed(error.localizedDescription)
        }
    }
    func refreshSession() async {
        guard let core else { return }
        do {
            let current: Session = try await core.call(.session)
            let signedOut = session?.authenticated == true && !current.authenticated
            session = current
            if signedOut { try credentials?.clear() }
        } catch { accountNotice = error.localizedDescription }
    }
    func login(username: String, password: String) async throws {
        guard let core else { return }
        let user: LoginUser = try await core.call(.login, ["username": .string(username), "password": .string(password)])
        do { try credentials?.write(user) }
        catch { accountNotice = "Уваход выкананы. Не ўдалося захаваць уліковы запіс на гэтай прыладзе." }
        session = try await core.call(.session)
    }
    func logout() async throws {
        guard let core else { return }
        let _: CoreStatus = try await core.call(.logout)
        session = try await core.call(.session)
        try credentials?.clear()
    }

    func openPlayer(for detail: MediaDetail, episode: Episode?) async throws {
        guard let core, case .idle = playback else { return }
        playback = .opening
        do {
            let selected: Episode
            if let episode { selected = episode }
            else {
                let value: ContinueEpisode = try await core.call(.continueEpisode, ["mediaId": .string(detail.mediaId)])
                guard let episode = value.episode else { throw CoreFailure(code: "not_found", message: "No episode") }
                selected = episode
            }
            let session = try await PlayerSession.open(core: core, episode: selected, mediaId: detail.mediaId, title: detail.name)
            playback = .active(session)
        } catch {
            playback = .idle
            throw error
        }
    }

    func closePlayer(_ session: PlayerSession) async {
        guard player === session, session.phase != .closed else { return }
        await session.close()
        playback = .idle
    }
}

private enum AppPage: String, CaseIterable, Identifiable {
    case home, catalog, search, library, settings
    var id: String { rawValue }
    var label: String {
        switch self { case .home: "Галоўная"; case .catalog: "Каталог"; case .search: "Пошук"; case .library: "Мая калекцыя"; case .settings: "Налады" }
    }
    var symbol: String {
        switch self { case .home: "house"; case .catalog: "square.grid.2x2"; case .search: "magnifyingglass"; case .library: "bookmark"; case .settings: "gearshape" }
    }
}

struct AppRoot: View {
    @Environment(AppModel.self) private var model
    @State private var selection: AppPage? = .home
    @State private var showSettings = false
    var body: some View {
        Group {
            switch model.startup {
            case .idle, .loading: ProgressView("Адкрываем Anibel…")
            case .failed(let message):
                FailureView(message: message) { model.startup = .idle; Task { await model.start() } }
            case .ready:
                #if os(macOS)
                NavigationSplitView {
                    List(AppPage.allCases, selection: $selection) { page in
                        Label(page.label, systemImage: page.symbol).tag(page)
                    }.navigationTitle("Anibel").navigationSplitViewColumnWidth(min: 180, ideal: 210)
                } detail: { page(selection ?? .home) }
                #else
                TabView {
                    page(.home).tabItem { Label("Галоўная", systemImage: "house") }
                    page(.catalog).tabItem { Label("Каталог", systemImage: "square.grid.2x2") }
                    page(.library).tabItem { Label("Мая калекцыя", systemImage: "bookmark") }
                    page(.search).tabItem { Label("Пошук", systemImage: "magnifyingglass") }
                    #if os(tvOS)
                    page(.settings).tabItem { Label("Налады", systemImage: "gearshape") }
                    #endif
                }
                #endif
            }
        }
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsView().toolbar { ToolbarItem(placement: .primaryAction) { Button("Закрыць", systemImage: "xmark") { showSettings = false } } } }.softScrollEdges() }
        #if os(macOS)
        .sheet(item: playerSelection) { session in
            PlayerScreen(session: session).softScrollEdges().interactiveDismissDisabled()
        }
        #else
        .fullScreenCover(item: playerSelection) { session in
            PlayerScreen(session: session).interactiveDismissDisabled()
        }
        #endif
    }
    private var playerSelection: Binding<PlayerSession?> {
        Binding(get: { model.player }, set: { value in
            if value == nil, let session = model.player { Task { await model.closePlayer(session) } }
        })
    }
    private func page(_ page: AppPage) -> some View {
        NavigationStack {
            Group {
                switch page {
                case .home: HomeView()
                case .catalog: BrowseView(mode: .catalog)
                case .search: SearchView()
                case .library: LibraryView()
                case .settings: SettingsView()
                }
            }
            #if !os(tvOS)
            .navigationTitle(page.label)
            .inlinePageTitle()
            #endif
            .navigationDestination(for: MediaCard.self) { card in DetailView(card: card) }
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if model.session?.authenticated == true {
                            Button { showSettings = true } label: { Label(model.session?.username ?? "Anibel", systemImage: "checkmark.circle.fill") }
                        } else { Button("Увайсці", systemImage: "person.crop.circle") { showSettings = true } }
                        Divider()
                        Button("Налады ўліковага запісу", systemImage: "gearshape") { showSettings = true }
                    } label: { AccountAvatar(address: model.session?.avatar, name: model.session?.username) }
                        .accessibilityLabel("Уліковы запіс")
                }
                #endif
            }
        }
    }
}
