#if os(tvOS)
import SwiftUI

struct TVReaderView: View {
    let page: ChapterPage
    let changeChapter: (Double) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 24) {
                ForEach(Array(page.chapter.images.enumerated()), id: \.offset) { index, item in
                    RemoteImage(address: item.large) { phase in
                        if let image = phase.image { image.resizable().scaledToFit() }
                        else if phase.error != nil { Label("Не ўдалося адкрыць старонку", systemImage: "photo") }
                        else { ProgressView() }
                    }
                    .frame(maxWidth: .infinity)
                    .containerRelativeFrame(.vertical)
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(index + 1) / \(page.chapter.images.count)").font(.caption.monospacedDigit())
                            .foregroundStyle(.white).padding(14).background(.black.opacity(0.7), in: .capsule).padding()
                    }
                    .focusable()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Старонка \(index + 1)")
                    .accessibilityIdentifier("reader-page-\(index)")
                }
                HStack(spacing: 32) {
                    if let previous = page.previous {
                        Button("Папярэдні раздзел") { changeChapter(previous) }
                    }
                    if let next = page.next {
                        Button("Наступны раздзел") { changeChapter(next) }
                    }
                }.buttonBorderShape(.capsule).padding(.vertical, 32)
            }
        }
        .clipped()
        .scrollIndicators(.hidden)
        .id(page.chapter.id)
    }
}
#endif
