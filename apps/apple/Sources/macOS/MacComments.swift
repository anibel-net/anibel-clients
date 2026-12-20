#if os(macOS)
import SwiftUI

struct MacComments: View {
    @State private var comments: CommentsModel
    @State private var editor: Editor?
    let signIn: () -> Void

    private enum Editor: Identifiable {
        case comment, reply(MediaComment)
        var parent: MediaComment? { if case .reply(let comment) = self { comment } else { nil } }
        var id: String { parent?.id ?? "" }
    }

    init(detail: MediaDetail, model: AppModel, signIn: @escaping () -> Void) {
        _comments = State(initialValue: CommentsModel(detail: detail, model: model))
        self.signIn = signIn
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            HStack {
                if comments.detail.disableComments == true {
                    Text("Новыя каментарыі адключаныя.").foregroundStyle(.secondary)
                } else if comments.canPost {
                    Button("Напісаць каментар", systemImage: "square.and.pencil") { editor = .comment }
                        .accessibilityIdentifier("comment-new")
                } else {
                    Button("Увайсці, каб каментаваць", action: signIn)
                }
                Spacer()
                Button("Абнавіць", systemImage: "arrow.clockwise") { Task { await comments.load(reload: true) } }
                    .labelStyle(.iconOnly).disabled(comments.loading)
            }
            switch comments.state {
            case .loading: ProgressView()
            case .failed(let message): FailureView(message: message) { Task { await comments.load() } }
            case .ready(let discussion):
                if discussion.rows.isEmpty { Text("Каментарыяў пакуль няма.").foregroundStyle(.secondary) }
                ForEach(discussion.rows) { row in
                    let item = row.comment
                    if row.depth == 0 { Divider() }
                    HStack(alignment: .top, spacing: 12) {
                        AccountAvatar(address: nil, name: item.author, size: 32)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.author).fontWeight(.semibold)
                                if item.created > 0 {
                                    Text(Date(timeIntervalSince1970: Double(item.created) / 1000), style: .date)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if comments.canPost && row.depth < 2 {
                                    Button("Адказаць") { editor = .reply(item) }.buttonStyle(.link)
                                }
                            }
                            Text(verbatim: item.content).textSelection(.enabled).lineSpacing(2)
                        }
                    }.padding(.leading, CGFloat(min(row.depth, 3)) * 32)
                }
                if let error = comments.moreError { Text(error).foregroundStyle(.red) }
                if discussion.next != nil {
                    Button("Яшчэ каментарыі") { Task { await comments.load(more: true) } }.disabled(comments.loading)
                }
            }
        }
        .task { await comments.load() }
        .sheet(item: $editor, onDismiss: { comments.draft = ""; comments.sendError = nil }) { target in
            composer(parent: target.parent)
        }
    }

    private func composer(parent: MediaComment?) -> some View {
        @Bindable var comments = comments
        return VStack(alignment: .leading, spacing: 12) {
            Text(parent.map { "Адказ для \($0.author)" } ?? "Новы каментар").font(.title3.bold())
            if let parent { Text(verbatim: parent.content).lineLimit(2).foregroundStyle(.secondary) }
            TextEditor(text: $comments.draft)
                .padding(6).frame(height: 130).background(.background, in: .rect(cornerRadius: 7))
                .accessibilityLabel("Каментар").accessibilityIdentifier("comment-input")
            if let error = comments.sendError { Text(error).foregroundStyle(.red) }
            HStack {
                Text("\(comments.count) / 2000").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Скасаваць") { editor = nil }.keyboardShortcut(.cancelAction)
                Button("Даслаць") {
                    Task { if await comments.send(replyTo: parent?.id) { editor = nil } }
                }.keyboardShortcut(.return, modifiers: .command)
                    .disabled(!comments.canSend || comments.loading).accessibilityIdentifier("comment-send")
            }
        }.padding(20).frame(width: 465).disabled(comments.sending).interactiveDismissDisabled(comments.sending)
    }
}
#endif
