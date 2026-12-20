#if os(macOS)
import SwiftUI

struct MacReaderView: View {
    let page: ChapterPage
    let change: (Double) -> Void
    @AppStorage("readerWidth") private var width = 0.84

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(page.chapter.images.enumerated()), id: \.offset) { index, item in
                        RemoteImage(address: item.large) { phase in
                            if let image = phase.image { image.resizable().scaledToFit() }
                            else if phase.error != nil {
                                Label("Не ўдалося адкрыць старонку", systemImage: "photo").frame(height: 240)
                            } else { ProgressView().frame(height: 240) }
                        }.accessibilityLabel("Старонка \(index + 1)")
                    }
                    HStack { chapters }.padding(18)
                }
                .frame(width: proxy.size.width * min(1, max(0.4, width)))
                .frame(maxWidth: .infinity)
            }.id(page.chapter.id)
        }
        .toolbar {
            ToolbarItemGroup {
                chapters.labelStyle(.iconOnly)
                Slider(value: $width, in: 0.4...1) { Text("Шырыня старонкі") }
                    .labelsHidden().frame(width: 110).help("Шырыня старонкі")
            }
        }
    }

    @ViewBuilder private var chapters: some View {
        if let previous = page.previous {
            Button("Папярэдні раздзел", systemImage: "chevron.left") { change(previous) }
        }
        if let next = page.next {
            Button("Наступны раздзел", systemImage: "chevron.right") { change(next) }
        }
    }
}
#endif
