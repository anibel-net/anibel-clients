import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var slides: LoadState<[FeaturedSlide]> = .loading
    @State private var rows: [UpdateKind: LoadState<[MediaCard]>] = [:]
    @State private var requestID = UUID()

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    switch slides {
                    case .loading:
                        Rectangle().fill(.quaternary).overlay { ProgressView("Загрузка…") }.frame(height: heroHeight(geometry.size.width))
                    case .failed(let message):
                        VStack(alignment: .leading, spacing: 10) {
                            Text(message).foregroundStyle(.secondary)
                            Button("Паспрабаваць яшчэ") { Task { await load(reload: true) } }
                        }.padding(24)
                    case .ready(let items):
                        if !items.isEmpty { FeaturedCarousel(slides: items).frame(height: heroHeight(geometry.size.width)) }
                    }
                    ForEach(UpdateKind.home) { kind in
                        HomeShelf(kind: kind, state: rows[kind] ?? .loading)
                    }
                    NavigationLink {
                        BrowseView(mode: .updates(.all)).navigationTitle("Усе абнаўленні")
                    } label: { Label("Усе абнаўленні", systemImage: "arrow.right") }
                        .buttonStyle(.bordered).padding(.horizontal, 24).padding(.bottom, 36)
                }
            }
            .background(Color.appBackground)
            .pullToRefresh { await load(reload: true) }
            #if os(iOS)
            .ignoresSafeArea(.container, edges: .top)
            #endif
        }
        .task { await load() }
    }

    private func heroHeight(_ width: CGFloat) -> CGFloat {
        #if os(tvOS)
        520
        #elseif os(macOS)
        min(540, max(360, width * 0.55))
        #else
        width < 600 ? min(660, max(480, width * 1.35)) : 480
        #endif
    }

    private func load(reload: Bool = false) async {
        guard let core = model.core else { return }
        if !reload, case .ready = slides, rows.count == UpdateKind.home.count { return }
        let current = UUID()
        requestID = current
        slides = .loading
        rows = [:]
        do {
            let values: [FeaturedSlide] = try await core.call(.slider, ["limit": .integer(6)], reload: reload)
            var keys = Set<String>()
            if requestID == current, !Task.isCancelled {
                slides = .ready(values.filter { $0.img != nil && keys.insert($0.key).inserted })
            }
        } catch { if requestID == current, !Task.isCancelled { slides = .failed(error.localizedDescription) } }
        guard !Task.isCancelled, requestID == current else { return }
        await withTaskGroup(of: (UpdateKind, LoadState<[MediaCard]>).self) { group in
            for kind in UpdateKind.home {
                group.addTask {
                    do {
                        let cards: [MediaCard] = try await core.call(.updates, ["type": .string(kind.rawValue), "offset": .integer(0), "limit": .integer(6)], reload: reload)
                        var keys = Set<String>()
                        return (kind, .ready(cards.filter { keys.insert($0.id).inserted }))
                    } catch { return (kind, .failed(error.localizedDescription)) }
                }
            }
            for await (kind, state) in group {
                if requestID == current, !Task.isCancelled { rows[kind] = state }
            }
        }
    }
}

private struct HomeShelf: View {
    let kind: UpdateKind
    let state: LoadState<[MediaCard]>
    #if os(tvOS)
    private let cardWidth: CGFloat = 210
    #elseif os(macOS)
    private let cardWidth: CGFloat = 166
    #else
    private let cardWidth: CGFloat = 132
    #endif
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                BrowseView(mode: .updates(kind)).navigationTitle(kind.label)
            } label: {
                HStack(spacing: 6) {
                    Text(kind.label).font(.title2.bold())
                    Image(systemName: "chevron.right").font(.headline.bold()).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 24).accessibilityIdentifier("home-section-" + kind.rawValue)
            switch state {
            case .loading:
                HStack(spacing: 14) {
                    ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 12).fill(.quaternary).frame(width: cardWidth, height: cardWidth * 1.5) }
                }.padding(.horizontal, 24).accessibilityHidden(true)
            case .failed(let message): Text(message).foregroundStyle(.secondary).padding(.horizontal, 24)
            case .ready(let cards):
                if cards.isEmpty { Text("Пакуль няма абнаўленняў.").foregroundStyle(.secondary).padding(.horizontal, 24) }
                else {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(cards) { card in TitleCard(card: card).frame(width: cardWidth) }
                        }.scrollTargetLayout().padding(.horizontal, 24).padding(.vertical, 4)
                    }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }
}

private struct FeaturedCarousel: View {
    let slides: [FeaturedSlide]
    @State private var selected: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(slides, id: \.key) { slide in
                        FeaturedPage(slide: slide).frame(width: geometry.size.width, height: geometry.size.height).id(slide.key)
                    }
                }.scrollTargetLayout()
            }
            .scrollIndicators(.hidden).scrollTargetBehavior(.paging).scrollPosition(id: $selected)
            .overlay(alignment: .bottom) {
                if slides.count > 1 {
                    HStack(spacing: 0) {
                        ForEach(Array(slides.enumerated()), id: \.element.key) { index, slide in
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy) { selected = slide.key }
                            } label: {
                                Capsule().fill(.primary.opacity((selected ?? slides.first?.key) == slide.key ? 1 : 0.3))
                                    .frame(width: (selected ?? slides.first?.key) == slide.key ? 22 : 6, height: 6).frame(width: 32, height: 32)
                            }.buttonStyle(.plain).accessibilityLabel("Слайд \(index + 1): \(slide.title?.text ?? "Anibel")")
                        }
                    }.padding(.bottom, 8)
                }
            }
        }.accessibilityIdentifier("home-featured")
        #if os(tvOS)
        .clipped()
        .focusSection()
        #endif
    }
}

private struct FeaturedPage: View {
    let slide: FeaturedSlide
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.overlay { CoverImage(address: slide.img) }.clipped()
            LinearGradient(stops: [.init(color: Color.appBackground.opacity(0.2), location: 0), .init(color: .clear, location: 0.3), .init(color: Color.appBackground.opacity(0.65), location: 0.62), .init(color: .appBackground, location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 14) {
                if let title = slide.title { Text(title.text).font(.largeTitle.bold()).multilineTextAlignment(.center).lineLimit(3) }
                if let content = slide.content, !content.plainText.isEmpty {
                    Text(content.plainText).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                }
                if let card = slide.card {
                    NavigationLink(value: card) { Label("Пра тайтл", systemImage: "play.fill").frame(minWidth: 180) }
                        .primaryMediaAction()
                        .accessibilityIdentifier("featured-open")
                } else if let url = slide.destination {
                    Link(destination: url) { Label("Падрабязней", systemImage: "arrow.up.right").frame(minWidth: 180) }
                        .primaryMediaAction()
                }
            }.padding(.horizontal, 30).padding(.bottom, 52).frame(maxWidth: 760)
        }.clipped()
    }
}
