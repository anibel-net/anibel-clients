import SwiftUI

struct RatingMenu: View {
    let feature: DetailModel
    let detail: MediaDetail
    let signIn: () -> Void

    @ViewBuilder private var label: some View {
        if feature.authenticated, let score = detail.iRated.flatMap(Int.init(exactly:)), (1...10).contains(score) {
            Label("\(score) / 10", systemImage: "star.fill")
        } else {
            Label("Ацаніць", systemImage: "star")
        }
    }

    var body: some View {
        Group {
            if feature.authenticated {
                Menu {
                    ForEach((1...10).reversed(), id: \.self) { score in
                        Button { Task { await feature.setRating(score) } } label: {
                            Text("\(score) / 10")
                            if detail.iRated == Double(score) { Image(systemName: "checkmark") }
                        }
                        .accessibilityIdentifier("rate-\(score)")
                    }
                } label: { label }
            } else {
                Button(action: signIn) { label }
            }
        }
        .disabled(feature.busy).accessibilityIdentifier("title-rating")
    }
}

struct DiscussionLink: View {
    @Environment(AppModel.self) private var model
    let detail: MediaDetail

    var body: some View {
        NavigationLink {
            CommentsView(detail: detail, model: model)
        } label: {
            Label("Каментарыі", systemImage: "bubble.left.and.bubble.right")
        }.accessibilityIdentifier("title-comments")
    }
}

private enum Composer: Identifiable {
    case root, reply(MediaComment)
    var id: String { parent?.id ?? "" }
    var parent: MediaComment? {
        if case .reply(let comment) = self { return comment }
        return nil
    }
}

struct CommentsView: View {
    @State private var comments: CommentsModel
    @State private var composer: Composer?

    init(detail: MediaDetail, model: AppModel) {
        _comments = State(initialValue: CommentsModel(detail: detail, model: model))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                #if os(tvOS)
                Text("Каментарыі").font(.title.bold())
                #endif
                Text(comments.detail.name).font(.headline).foregroundStyle(.secondary)
                actions
                switch comments.state {
                case .loading: ProgressView().frame(maxWidth: .infinity)
                case .failed(let message):
                    FailureView(message: message) { Task { await comments.load(reload: true) } }
                case .ready(let discussion):
                    if discussion.rows.isEmpty {
                        Text("Каментарыяў пакуль няма.").foregroundStyle(.secondary)
                    }
                    ForEach(discussion.rows) { row in
                        comment(row)
                            .onAppear {
                                if row.id == discussion.rows.last?.id, discussion.next != nil, comments.moreError == nil {
                                    Task { await comments.load(more: true) }
                                }
                            }
                    }
                    if let error = comments.moreError {
                        Text(error).foregroundStyle(.secondary)
                        Button("Паспрабаваць яшчэ") { Task { await comments.load(more: true) } }
                    } else if comments.loading { ProgressView() }
                }
            }
            #if os(tvOS)
            .frame(maxWidth: 1200, alignment: .leading).padding(72)
            #else
            .frame(maxWidth: 780, alignment: .leading).padding(22)
            #endif
            .frame(maxWidth: .infinity, alignment: .center)
        }
        #if !os(tvOS)
        .navigationTitle("Каментарыі").inlinePageTitle().softScrollEdges()
        .refreshable { await comments.load(reload: true) }
        #endif
        .task { await comments.load() }
        .sheet(item: $composer, onDismiss: {
            comments.draft = ""
            comments.sendError = nil
        }) { target in
            CommentEditor(comments: comments, target: target)
        }
    }

    @ViewBuilder private var actions: some View {
        if comments.detail.disableComments == true {
            Text("Новыя каментарыі адключаныя.").foregroundStyle(.secondary)
        } else if comments.canPost {
            Button { composer = .root } label: { Label("Напісаць каментар", systemImage: "square.and.pencil") }
                .buttonStyle(.borderedProminent).accessibilityIdentifier("comment-new")
        } else {
            NavigationLink {
                #if os(tvOS)
                TVSignInView()
                #else
                SettingsView()
                #endif
            } label: { Label("Увайсці, каб каментаваць", systemImage: "person.crop.circle") }
            .buttonStyle(.bordered).accessibilityIdentifier("comment-login")
        }
    }

    private func comment(_ row: Discussion.Row) -> some View {
        let item = row.comment
        return VStack(alignment: .leading, spacing: 14) {
            if row.depth == 0 { Divider().padding(.vertical, 4) }
            HStack {
                Text(item.author).font(.headline)
                Spacer()
                if item.created > 0 {
                    Text(Date(timeIntervalSince1970: Double(item.created) / 1000), style: .date)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            #if os(tvOS)
            TVReadingText(text: item.content)
            #else
            Text(verbatim: item.content).textSelection(.enabled)
            #endif
            if comments.canPost && row.depth < 2 {
                Button { composer = .reply(item) } label: {
                    Label("Адказаць", systemImage: "arrowshape.turn.up.left")
                }
                .accessibilityIdentifier("reply-" + item.id)
            }
        }
        .padding(.leading, row.depth == 0 ? 0 : 18)
        .overlay(alignment: .leading) {
            if row.depth > 0 { Capsule().fill(.quaternary).frame(width: 3) }
        }
        .padding(.leading, CGFloat(row.depth) * 18)
    }
}

private struct CommentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var comments: CommentsModel
    let target: Composer

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(target.parent.map { "Адказ для \($0.author)" } ?? "Новы каментар").font(.title2.bold())
            if let parent = target.parent {
                Text(verbatim: parent.content).lineLimit(3).foregroundStyle(.secondary)
            }
            #if os(tvOS)
            TextField("Каментар", text: $comments.draft).accessibilityIdentifier("comment-input")
            #else
            TextField("Каментар", text: $comments.draft, axis: .vertical).lineLimit(4...10)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("comment-input")
            #endif
            Text("\(comments.count) / 2000").font(.caption).foregroundStyle(.secondary)
            if let error = comments.sendError { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Скасаваць", role: .cancel) { dismiss() }
                Spacer()
                if comments.sending { ProgressView() }
                Button("Даслаць") {
                    Task { if await comments.send(replyTo: target.parent?.id) { dismiss() } }
                }
                .buttonStyle(.borderedProminent).disabled(!comments.canSend || comments.loading)
                .accessibilityIdentifier("comment-send")
            }
        }
        .disabled(comments.sending)
        .interactiveDismissDisabled(comments.sending)
        .padding(28)
        #if os(tvOS)
        .frame(width: 1060)
        #elseif os(macOS)
        .frame(width: 520)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}
