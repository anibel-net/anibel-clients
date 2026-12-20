import Foundation
import Observation

struct MediaComment: Decodable, Identifiable, Sendable {
    struct User: Decodable, Sendable {
        let username: String
        let displayName: String?
    }
    let id: String
    let content: String
    let created: Int64
    let user: User?
    let replies: [MediaComment]

    var author: String {
        [user?.displayName, user?.username].compactMap { $0 }.first { !$0.isEmpty } ?? "Карыстальнік"
    }
}

struct Discussion: Sendable {
    struct Row: Identifiable, Sendable {
        let comment: MediaComment
        let depth: Int
        var id: String { comment.id }
    }

    let rows: [Row]
    let next: Int64?

    init(roots: [MediaComment], total: Int64, previous: Discussion?) {
        var result = previous?.rows ?? []
        var ids = Set(result.map(\.id))
        func append(_ value: MediaComment, depth: Int) {
            guard !value.id.isEmpty, ids.insert(value.id).inserted else { return }
            result.append(Row(comment: value, depth: depth))
            for reply in value.replies { append(reply, depth: depth + 1) }
        }
        for root in roots { append(root, depth: 0) }
        rows = result
        // The API counts roots only, even when a page has nested replies.
        let (offset, overflow) = (previous?.next ?? 0).addingReportingOverflow(Int64(roots.count))
        next = !overflow && !roots.isEmpty && offset < total ? offset : nil
    }
}

@MainActor @Observable
final class CommentsModel {
    let detail: MediaDetail
    private let model: AppModel
    private(set) var state: LoadState<Discussion> = .loading
    private(set) var moreError: String?
    private(set) var sending = false
    private(set) var loading = false
    var draft = ""
    var sendError: String?
    var canPost: Bool { detail.disableComments != true && model.session?.authenticated == true }
    private var text: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var count: Int { text.unicodeScalars.count }
    var canSend: Bool { canPost && !sending && (1...2000).contains(count) }

    init(detail: MediaDetail, model: AppModel) {
        self.detail = detail
        self.model = model
    }

    private var arguments: [String: JSONValue] {
        ["mediaId": .string(detail.mediaId), "mediaType": .string(detail.mediaType)]
    }

    func load(more: Bool = false, reload: Bool = false) async {
        struct Page: Decodable { let docs: [MediaComment]; let totalDocs: Int64 }
        guard let core = model.core, !loading else { return }
        var previous: Discussion?
        if case .ready(let discussion) = state {
            if more, discussion.next != nil { previous = discussion }
            else if !reload { return }
        }
        moreError = nil
        loading = true
        defer { loading = false }
        let revision = model.session?.revision
        var args = arguments
        args["limit"] = .integer(20)
        args["offset"] = .integer(previous?.next ?? 0)
        do {
            let page: Page = try await core.call(.comments, args, reload: reload)
            try Task.checkCancellation()
            guard revision == model.session?.revision else { return }
            state = .ready(Discussion(roots: page.docs, total: page.totalDocs, previous: previous))
        } catch {
            guard !Task.isCancelled, revision == model.session?.revision else { return }
            if previous == nil { state = .failed(error.localizedDescription) }
            else { moreError = error.localizedDescription }
        }
    }

    func send(replyTo: String?) async -> Bool {
        guard let core = model.core, canSend, !loading else { return false }
        let revision = model.session?.revision
        sending = true
        sendError = nil
        defer { sending = false }
        var args = arguments
        args["content"] = .string(text)
        if let replyTo { args["replyTo"] = .string(replyTo) }
        do {
            let _: MediaComment = try await core.call(.addComment, args)
            guard revision == model.session?.revision else { return false }
            draft = ""
            await load(reload: true)
            return true
        } catch {
            if revision == model.session?.revision { sendError = error.localizedDescription }
            return false
        }
    }
}
