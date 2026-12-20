import SwiftUI

struct BrowseView: View {
    enum Mode: Equatable { case updates(UpdateKind), catalog, genre(String), search(String), library(PersonalList) }
    let mode: Mode
    @Environment(AppModel.self) private var model
    @State private var kind = CatalogKind.anime
    @State private var state: LoadState<MediaPage> = .loading
    @State private var loadingMore = false
    @State private var moreError: String?
    @State private var filters: [CatalogFilter: Set<String>]
    @State private var showFilters = false
    init(mode: Mode) {
        self.mode = mode
        _filters = State(initialValue: { if case .genre(let name) = mode { [.genre: [name]] } else { [:] } }())
    }
    var body: some View {
        VStack(spacing: 0) {
            if showsCatalogTypes {
                Picker("Тып", selection: $kind) {
                    ForEach(CatalogKind.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 12).accessibilityIdentifier("catalog-types")
            }
            Group {
            switch state {
            case .loading: ProgressView("Загрузка…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message): FailureView(message: message) { Task { await load(reload: true) } }
            case .ready(let page):
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if page.docs.isEmpty {
                            ContentUnavailableView("Пакуль нічога няма", systemImage: "rectangle.stack", description: Text("Змяніце запыт або вярніцеся пазней."))
                        } else { TitleGrid(cards: page.docs) }
                        if let moreError { Text(moreError).foregroundStyle(.red) }
                        if page.hasMore {
                            Button { Task { await loadMore(page) } } label: {
                                if loadingMore { ProgressView() } else { Text("Паказаць яшчэ") }
                            }.buttonStyle(.bordered).disabled(loadingMore).frame(maxWidth: .infinity)
                        }
                    }.padding()
                }.pullToRefresh { await load(reload: true) }
            }
            }
        }
        .inlinePageTitle().softScrollEdges()
        .toolbar {
            if showsCatalogTypes {
                ToolbarItem(placement: .primaryAction) {
                    Button { showFilters = true } label: {
                        Label(filters.isEmpty ? "Фільтры" : "Фільтры: \(filters.values.reduce(0) { $0 + $1.count })", systemImage: filters.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    }.accessibilityIdentifier("catalog-filters")
                }
            }
        }
        .sheet(isPresented: $showFilters) { CatalogFiltersSheet(kind: kind, selection: $filters) }
        .onChange(of: kind) { _, _ in filters = filters.filter { $0.key == .genre } }
        .task(id: requestKey) { await load() }
    }
    private var showsCatalogTypes: Bool { switch mode { case .catalog, .genre: true; default: false } }
    private struct RequestKey: Equatable { let mode: Mode; let kind: CatalogKind; let account: UInt64?; let filters: [CatalogFilter: Set<String>] }
    private var requestKey: RequestKey { RequestKey(mode: mode, kind: kind, account: model.session?.revision, filters: filters) }
    private func request(offset: Int64, reload: Bool) async throws -> MediaPage {
        guard let core = model.core else { throw CancellationError() }
        switch mode {
        case .updates(let updateKind):
            // The core preserves the server's update keys and page cursor.
            return try await core.call(.updatesPage, ["type": .string(updateKind.rawValue), "offset": .integer(offset), "limit": .integer(24)], reload: reload)
        case .catalog, .genre:
            let args: [String: JSONValue] = ["mediaType": .string(kind.rawValue), "offset": .integer(offset), "limit": .integer(24), "filters": .object(CatalogFilter.arguments(filters))]
            return try await core.call(.mediaList, args, reload: reload)
        case .search(let query):
            let cards: [MediaCard] = try await core.call(.search, ["query": .string(query), "limit": .integer(100)], reload: reload)
            return MediaPage(docs: cards, nextOffset: 0, hasMore: false)
        case .library(let list):
            let cards: [MediaCard] = try await core.call(.personalList, ["kind": .string(list.rawValue)], reload: reload)
            return MediaPage(docs: cards, nextOffset: 0, hasMore: false)
        }
    }
    private func load(reload: Bool = false) async {
        let key = requestKey
        state = .loading
        moreError = nil
        do {
            let page = try await request(offset: 0, reload: reload)
            try Task.checkCancellation()
            guard requestKey == key else { return }
            state = .ready(page)
        } catch {
            if !Task.isCancelled, requestKey == key { state = .failed(error.localizedDescription) }
        }
    }
    private func loadMore(_ current: MediaPage) async {
        guard !loadingMore else { return }
        let key = requestKey
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next = try await request(offset: current.nextOffset, reload: false)
            try Task.checkCancellation()
            guard requestKey == key, case .ready(let visible) = state, visible.nextOffset == current.nextOffset else { return }
            var ids = Set(current.docs.map(\.id))
            let rows = current.docs + next.docs.filter { ids.insert($0.id).inserted }
            state = .ready(MediaPage(docs: rows, nextOffset: next.nextOffset, hasMore: next.hasMore && next.nextOffset > current.nextOffset))
            moreError = nil
        } catch { if !Task.isCancelled, requestKey == key { moreError = error.localizedDescription } }
    }
}

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var list = PersonalList.favorites
    var body: some View {
        if model.session?.authenticated == true {
            VStack(spacing: 0) {
                Picker("Спіс", selection: $list) { ForEach(PersonalList.allCases) { Text($0.label).tag($0) } }.padding()
                BrowseView(mode: .library(list)).id(list)
            }
        } else {
            ContentUnavailableView("Ваша калекцыя", systemImage: "bookmark", description: Text("Увайдзіце праз кнопку ўліковага запісу, каб адкрыць абранае і асабістыя спісы."))
        }
    }
}
