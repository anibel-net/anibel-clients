import Foundation
import Observation

@MainActor @Observable
final class HomeFeed {
    private(set) var slides: LoadState<[FeaturedSlide]> = .loading
    let rows: [UpdateKind: BrowseModel]

    init(kinds: [UpdateKind], limit: Int64 = 6) {
        rows = Dictionary(uniqueKeysWithValues: kinds.map { ($0, BrowseModel(mode: .updates($0), limit: limit)) })
    }

    func load(using model: AppModel, reload: Bool = false) async {
        guard let core = model.core else { return }
        await loadSlides(core, reload: reload)
        guard !Task.isCancelled else { return }
        await withTaskGroup(of: Void.self) { group in
            for row in rows.values {
                group.addTask { await row.load(model, reload: reload) }
            }
        }
    }

    private func loadSlides(_ core: CoreClient, reload: Bool) async {
        if !reload, case .ready = slides { return }
        slides = .loading
        do {
            let values: [FeaturedSlide] = try await core.call(.slider, ["limit": .integer(6)], reload: reload)
            try Task.checkCancellation()
            var keys = Set<String>()
            slides = .ready(values.filter { $0.img != nil && keys.insert($0.key).inserted })
        } catch {
            if !Task.isCancelled { slides = .failed(error.localizedDescription) }
        }
    }
}
