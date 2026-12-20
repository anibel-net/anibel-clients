#if os(macOS)
import SwiftUI

struct MacBrowse: View {
    @Environment(AppModel.self) private var model
    @State private var browser: BrowseModel
    @State private var showFilters = false

    init(mode: BrowseModel.Mode, kind: CatalogKind? = nil) {
        let browser = BrowseModel(mode: mode)
        if let kind { browser.kind = kind }
        _browser = State(initialValue: browser)
    }

    private var updateSection: UpdateKind? {
        if case .updates(let kind) = browser.mode { return kind }
        return nil
    }

    var body: some View {
        @Bindable var browser = browser
        VStack(spacing: 0) {
            if !browser.filters.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(CatalogFilter.allCases) { filter in
                            ForEach((browser.filters[filter] ?? []).sorted(), id: \.self) { value in
                                Button {
                                    browser.filters.toggle(value, for: filter)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(metadataLabel(value))
                                        Image(systemName: "xmark").font(.caption.bold())
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Color.accentColor.opacity(0.15), in: .capsule)
                                }.buttonStyle(.plain).help(filter.label)
                            }
                        }
                        Button("Скінуць") { browser.filters.removeAll() }.buttonStyle(.link)
                    }.padding(.horizontal, 24).padding(.vertical, 8)
                }
            }
            results.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            if browser.showsCatalogTypes {
                Button {
                    showFilters.toggle()
                } label: {
                    Label(browser.filterLabel, systemImage: browser.filters.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }.help(browser.filterLabel).accessibilityIdentifier("catalog-filters")
            }
            Button("Абнавіць", systemImage: "arrow.clockwise", action: reload)
                .help("Абнавіць (⌘R)").keyboardShortcut("r")
        }
        .inspector(isPresented: $showFilters) {
            CatalogFiltersSheet(kind: browser.kind, selection: $browser.filters)
                .id(browser.kind).inspectorColumnWidth(min: 218, ideal: 255, max: 340)
        }
        .task(id: browser.key(for: model)) { await browser.load(model) }
    }

    @ViewBuilder private var results: some View {
        switch browser.state {
        case .loading: ProgressView("Загрузка…")
        case .failed(let message): FailureView(message: message, retry: reload)
        case .ready(let page):
            if page.docs.isEmpty {
                ContentUnavailableView("Нічога не знойдзена", systemImage: "rectangle.stack",
                                       description: Text("Змяніце запыт або вярніцеся пазней."))
            } else {
                ScrollView {
                    PosterBadges(section: updateSection) { badge in
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), spacing: 18)], alignment: .leading, spacing: 22) {
                            ForEach(page.docs) { card in
                                MacPoster(card: card, badge: badge)
                                    .onAppear { browser.approachEnd(card.id, in: page, distance: 10, using: model) }
                            }
                        }
                    }
                    if browser.loadingMore { ProgressView().padding() }
                    if let error = browser.moreError {
                        Text(error).foregroundStyle(.secondary)
                        Button("Паспрабаваць яшчэ") { browser.loadMore(page, using: model) }
                    }
                }
                .contentMargins(.horizontal, 24, for: .scrollContent)
                .contentMargins(.vertical, 16, for: .scrollContent)
            }
        }
    }

    private func reload() { Task { await browser.load(model, reload: true) } }
}

struct MacFilters: View {
    let kind: CatalogKind
    let data: CatalogFilters
    @Binding var selection: [CatalogFilter: Set<String>]
    @State private var query = ""
    @State private var expanded: Set<CatalogFilter> = [.language, .status, .genre]

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Фільтры").font(.headline)
                Spacer()
                Button("Скінуць") { selection.removeAll() }.disabled(selection.isEmpty)
            }
            TextField("Пошук у фільтрах", text: $query).textFieldStyle(.roundedBorder)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(CatalogFilter.priority) { key in
                        let values = key.options(data, kind: kind).filter {
                            query.isEmpty || metadataLabel($0).localizedStandardContains(query)
                        }
                        if !values.isEmpty {
                            DisclosureGroup(isExpanded: expansion(key)) {
                                LazyVStack(alignment: .leading, spacing: 7) {
                                    ForEach(values, id: \.self) { value in
                                        Toggle(metadataLabel(value), isOn: Binding(
                                            get: { selection[key]?.contains(value) == true },
                                            set: { _ in selection.toggle(value, for: key) }
                                        )).toggleStyle(.checkbox).accessibilityIdentifier("filter-option-" + key.rawValue + "-" + value)
                                    }
                                }.padding(.vertical, 6)
                            } label: { Text(key.label).fontWeight(.medium) }
                            Divider()
                        }
                    }
                }
            }
        }.padding(14)
    }

    private func expansion(_ key: CatalogFilter) -> Binding<Bool> {
        Binding(get: { !query.isEmpty || expanded.contains(key) }, set: { value in
            if value { expanded.insert(key) } else { expanded.remove(key) }
        })
    }
}

private extension CatalogFilter {
    static var priority: [Self] {
        let main: [Self] = [.language, .status, .year, .genre, .format]
        return main + allCases.filter { !main.contains($0) }
    }
}

struct MacSearch: View {
    @Environment(AppModel.self) private var model
    let search: SearchModel

    var body: some View {
        Group {
            if search.query.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !search.history.isEmpty {
                            Text("Нядаўнія запыты").font(.title2.bold())
                            ScrollView(.horizontal) {
                                HStack {
                                    ForEach(search.history, id: \.self) { query in
                                        Button(query) { search.submit(query, using: model) }
                                    }
                                }
                            }
                        }
                        Text("Жанры").font(.title2.bold())
                        switch search.discovery {
                        case .loading: ProgressView()
                        case .failed(let message): FailureView(message: message) { Task { await search.load(using: model) } }
                        case .ready(let data):
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 184), spacing: 14)], spacing: 14) {
                                ForEach(data.genres, id: \.self) { genre in
                                    NavigationLink {
                                        MacBrowse(mode: .genre(genre)).navigationTitle(metadataLabel(genre))
                                    } label: {
                                        Color.accentColor.opacity(0.38).aspectRatio(1.85, contentMode: .fit)
                                            .overlay { if let url = data.artwork(for: genre) { CoverImage(address: url) } }
                                            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                                            .overlay(alignment: .bottomLeading) {
                                                Text(metadataLabel(genre)).font(.title3.bold()).foregroundStyle(.white).padding(12)
                                            }
                                            .clipShape(.rect(cornerRadius: 10)).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
                }
            } else {
                MacBrowse(mode: .search(search.query)).id(search.query)
            }
        }
        .task { await search.load(using: model) }
    }
}
#endif
