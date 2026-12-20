import Foundation
import Observation

@MainActor @Observable
final class BrowseModel {
    enum Mode: Equatable { case updates(UpdateKind), catalog, genre(String), credit(CatalogKind, LocalizationCredit), search(String), library(PersonalList) }
    let mode: Mode
    private let limit: Int64
    var kind = CatalogKind.anime {
        didSet { if kind != oldValue { filters = filters.filter { $0.key == .genre } } }
    }
    var filters: [CatalogFilter: Set<String>] = [:]
    private(set) var state: LoadState<MediaPage> = .loading
    private var paging: Task<Void, Never>?
    var loadingMore: Bool { paging != nil }
    private(set) var moreError: String?
    private var loadedKey: RequestKey?

    init(mode: Mode, limit: Int64 = 24) {
        self.limit = limit
        self.mode = mode
        switch mode {
        case .genre(let name): filters = [.genre: [name]]
        case .credit(let type, let person):
            kind = type
            filters = [person.role: [person.name]]
        default: break
        }
    }

    var filterTitle: String? {
        switch mode {
        case .genre(let name) where filters[.genre]?.contains(name) == true: metadataLabel(name)
        case .credit(_, let person) where filters[person.role]?.contains(person.name) == true: person.name
        default: nil
        }
    }

    var filterLabel: String {
        let count = filters.values.reduce(0) { $0 + $1.count }
        return count == 0 ? "Фільтры" : "Фільтры (\(count))"
    }

    var showsCatalogTypes: Bool { switch mode { case .catalog, .genre, .credit: true; default: false } }
    struct RequestKey: Equatable { let mode: Mode; let kind: CatalogKind; let account: UInt64?; let filters: [CatalogFilter: Set<String>] }
    func key(for model: AppModel) -> RequestKey { RequestKey(mode: mode, kind: kind, account: model.session?.revision, filters: filters) }
    private func request(_ model: AppModel, offset: Int64, reload: Bool) async throws -> MediaPage {
        guard let core = model.core else { throw CancellationError() }
        switch mode {
        case .updates(let updateKind):
            // The core preserves the server's update keys and page cursor.
            return try await core.call(.updatesPage, ["type": .string(updateKind.rawValue), "offset": .integer(offset), "limit": .integer(limit)], reload: reload)
        case .catalog, .genre, .credit:
            let args: [String: JSONValue] = ["mediaType": .string(kind.rawValue), "offset": .integer(offset), "limit": .integer(limit), "filters": .object(CatalogFilter.arguments(filters))]
            return try await core.call(.mediaList, args, reload: reload)
        case .search(let query):
            let cards: [MediaCard] = try await core.call(.search, ["query": .string(query), "limit": .integer(100)], reload: reload)
            return MediaPage(docs: cards, nextOffset: 0, hasMore: false)
        case .library(let list):
            let cards: [MediaCard] = try await core.call(.personalList, ["kind": .string(list.rawValue)], reload: reload)
            return MediaPage(docs: cards, nextOffset: 0, hasMore: false)
        }
    }
    func load(_ model: AppModel, reload: Bool = false) async {
        let key = key(for: model)
        if !reload, loadedKey == key, case .ready = state {
            // A title can leave a personal list without changing the signed-in account.
            guard case .library = mode else { return }
        }
        paging?.cancel()
        paging = nil
        state = .loading
        moreError = nil
        do {
            let page = try await request(model, offset: 0, reload: reload)
            try Task.checkCancellation()
            guard self.key(for: model) == key else { return }
            loadedKey = key
            var ids = Set<MediaCard.ID>()
            state = .ready(MediaPage(docs: page.docs.filter { ids.insert($0.id).inserted },
                                     nextOffset: page.nextOffset, hasMore: page.hasMore))
        } catch {
            if !Task.isCancelled, self.key(for: model) == key { state = .failed(error.localizedDescription) }
        }
    }
    func approachEnd(_ id: MediaCard.ID, in page: MediaPage, distance: Int, using model: AppModel) {
        guard moreError == nil, distance > 0,
              page.docs.suffix(distance).contains(where: { $0.id == id }) else { return }
        loadMore(page, using: model)
    }

    func loadMore(_ current: MediaPage, using model: AppModel) {
        let key = key(for: model)
        guard !loadingMore, current.hasMore, key == loadedKey, case .ready(let page) = state,
              page.nextOffset == current.nextOffset else { return }
        moreError = nil
        paging = Task {
            defer { if !Task.isCancelled { paging = nil } }
            do {
                let next = try await request(model, offset: current.nextOffset, reload: false)
                try Task.checkCancellation()
                guard self.key(for: model) == key else { return }
                var ids = Set(current.docs.map(\.id))
                let rows = current.docs + next.docs.filter { ids.insert($0.id).inserted }
                state = .ready(MediaPage(docs: rows, nextOffset: next.nextOffset, hasMore: next.hasMore))
            } catch {
                if !Task.isCancelled, self.key(for: model) == key { moreError = error.localizedDescription }
            }
        }
    }
}
