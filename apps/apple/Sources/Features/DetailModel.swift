import Foundation
import Observation

@MainActor @Observable
final class DetailModel {
    enum Action: Equatable { case opening(String?), favorite, mark, rating }

    let card: MediaCard
    private let model: AppModel
    private var loadedRevision: UInt64?
    private(set) var state: LoadState<MediaDetail> = .loading
    private(set) var choices: LoadState<EpisodeChoices> = .loading
    private(set) var action: Action?
    private(set) var marks: [TitleStatus] = []
    private(set) var failure: String?
    var kind: String
    var reader: ChapterRoute?

    init(card: MediaCard, model: AppModel) {
        self.card = card
        self.model = model
        kind = card.updateType?.lowercased() == "sub" ? "sub" : "dub"
    }

    var busy: Bool { action != nil }
    var authenticated: Bool { model.session?.authenticated == true }
    var accountRevision: UInt64? { model.session?.revision }

    var visibleEpisodes: LoadState<EpisodeChoices> {
        if case .ready(let value) = choices, value.selectedKind != kind { return .loading }
        return choices
    }

    func load() async {
        guard let core = model.core else { return }
        let revision = accountRevision
        if case .ready = state, loadedRevision == revision { return }
        state = .loading
        choices = .loading
        failure = nil
        do {
            let detail: MediaDetail = try await core.call(.media, [
                "slug": .string(card.slug), "mediaType": .string(card.mediaType)
            ])
            try Task.checkCancellation()
            let mediaKind: MediaKind = try await core.call(.mediaKind, ["mediaType": .string(detail.mediaType)])
            try Task.checkCancellation()
            guard accountRevision == revision else { return }
            marks = mediaKind.marks
            loadedRevision = revision
            state = .ready(detail)
        } catch {
            if !Task.isCancelled, accountRevision == revision { state = .failed(error.localizedDescription) }
        }
    }

    func loadEpisodes() async {
        guard let core = model.core, case .ready(let detail) = state, detail.hasEpisodes else { return }
        if case .ready(let value) = choices, value.selectedKind == kind { return }
        let requested = kind
        let revision = accountRevision
        // Keep the picker mounted and focused while the selected list changes.
        if case .failed = choices { choices = .loading }
        do {
            let value: EpisodeChoices = try await core.call(.episodeChoices, [
                "mediaId": .string(detail.mediaId), "kind": .string(requested)
            ])
            try Task.checkCancellation()
            guard kind == requested, accountRevision == revision else { return }
            choices = .ready(value)
            kind = value.selectedKind
        } catch {
            if !Task.isCancelled, kind == requested, accountRevision == revision { choices = .failed(error.localizedDescription) }
        }
    }

    func open(_ episode: Episode? = nil) async {
        await perform(.opening(episode?.id)) { detail, core in
            if detail.mediaType == "manga" {
                let value: ContinueChapter = try await core.call(.continueChapter, [
                    "mediaId": .string(detail.mediaId), "slug": .string(detail.slug)
                ])
                guard let number = value.chapter else { throw CoreFailure(code: "not_found", message: "No chapter") }
                reader = ChapterRoute(number: number, chapters: value.chapters)
            } else {
                try await model.openPlayer(for: detail, episode: episode)
            }
            return nil
        }
    }

    func setFavorite() async {
        struct FavoriteResult: Decodable { let selected: Bool }
        await perform(.favorite) { detail, core in
            let result: FavoriteResult = try await core.call(.setFavorite, [
                "mediaId": .string(detail.mediaId), "mediaType": .string(detail.mediaType),
                "selected": .bool(detail.favorite != true)
            ])
            var next = detail
            next.favorite = result.selected
            return next
        }
    }

    func setMark(_ status: TitleStatus) async {
        struct MarkResult: Decodable { let mark: TitleMark? }
        await perform(.mark) { detail, core in
            let result: MarkResult = try await core.call(.setMark, [
                "mediaId": .string(detail.mediaId), "mediaType": .string(detail.mediaType),
                "status": .string(status.rawValue), "current": .string((detail.mark?.status ?? .notselected).rawValue)
            ])
            var next = detail
            next.mark = result.mark
            return next
        }
    }

    func setRating(_ value: Int) async {
        guard authenticated else { return }
        struct Saved: Decodable { let rating: Double }
        await perform(.rating) { detail, core in
            guard detail.iRated != Double(value) else { return nil }
            let saved: Saved = try await core.call(.setRating, [
                "mediaId": .string(detail.mediaId), "mediaType": .string(detail.mediaType),
                "rating": .integer(Int64(value))
            ])
            var next = detail
            next.iRated = saved.rating
            return next
        }
    }

    private func perform(_ action: Action, _ operation: (MediaDetail, CoreClient) async throws -> MediaDetail?) async {
        guard !busy, case .ready(let detail) = state, let core = model.core, accountRevision == loadedRevision else { return }
        let revision = accountRevision
        self.action = action
        failure = nil
        defer { self.action = nil }
        do {
            if let next = try await operation(detail, core), revision == accountRevision {
                state = .ready(next)
            }
        } catch {
            if revision == accountRevision { failure = error.localizedDescription }
        }
    }
}
