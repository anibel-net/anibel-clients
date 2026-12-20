import Foundation
import Observation

@MainActor @Observable
final class SearchModel {
    struct Discovery: Sendable {
        let genres: [String]
        let cards: [MediaCard]

        func artwork(for genre: String) -> String? {
            cards.first { $0.genres?.contains(genre) == true }?.poster
        }
    }
    var input = "" {
        didSet { if input.isEmpty { query = "" } }
    }
    private(set) var query = ""
    private(set) var history: [String] = []
    private(set) var discovery: LoadState<Discovery> = .loading

    func submit(_ value: String, using model: AppModel) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        input = text
        query = text
        guard !text.isEmpty else { return }
        Task { history = (try? await model.core?.call(.searchHistory, ["action": .string("add"), "query": .string(text)], as: [String].self)) ?? history }
    }
    func load(using model: AppModel) async {
        guard let core = model.core else { return }
        history = (try? await core.call(.searchHistory, as: [String].self)) ?? []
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
