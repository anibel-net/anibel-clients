import SwiftUI

struct ChapterRoute: Hashable {
    let number: Double
    let chapters: [Double]
}

struct ReaderView: View {
    let slug: String
    let initial: ChapterRoute
    @Environment(AppModel.self) private var model
    @State private var number: Double?
    @State private var state: LoadState<ChapterPage> = .loading
    var body: some View {
        Group {
            switch state {
            case .loading: ProgressView("Загрузка раздзела…")
            case .failed(let message): FailureView(message: message) { Task { await load() } }
            case .ready(let page):
                #if os(tvOS)
                TVReaderView(page: page) { number = $0 }
                #elseif os(macOS)
                MacReaderView(page: page) { number = $0 }
                #else
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            Color.clear.frame(height: 1).id("start")
                            ForEach(Array(page.chapter.images.enumerated()), id: \.offset) { _, item in
                                RemoteImage(address: item.large) { phase in
                                    if let image = phase.image { image.resizable().scaledToFit() }
                                    else if phase.error != nil { Label("Не ўдалося адкрыць старонку", systemImage: "photo").frame(height: 240) }
                                    else { ProgressView().frame(height: 240) }
                                }
                                    .frame(maxWidth: 1100)
                            }
                            HStack {
                                if let previous = page.previous { Button("Папярэдні раздзел") { number = previous } }
                                Spacer()
                                if let next = page.next { Button("Наступны раздзел") { number = next } }
                            }.padding()
                        }.frame(maxWidth: .infinity)
                    }.onChange(of: number) { _, _ in proxy.scrollTo("start") }
                }
                #endif
            }
        }
        .navigationTitle("Раздзел \((number ?? initial.number).formatted())")
        .inlinePageTitle().softScrollEdges()
        #if os(iOS)
        .toolbar(.hidden, for: .tabBar)
        #endif
        .task(id: number ?? initial.number) { await load() }
    }
    private func load() async {
        guard let core = model.core else { return }
        state = .loading
        do {
            let page: ChapterPage = try await core.call(.readerOpen, ["slug": .string(slug), "chapter": .number(number ?? initial.number), "chapters": .array(initial.chapters.map(JSONValue.number))])
            try Task.checkCancellation()
            state = .ready(page)
        } catch { if !Task.isCancelled { state = .failed(error.localizedDescription) } }
    }
}
