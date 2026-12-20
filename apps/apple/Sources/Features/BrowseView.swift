import SwiftUI

struct BrowseView: View {
    @Environment(AppModel.self) private var model
    @State private var browser: BrowseModel
    @State private var showFilters = false

    init(mode: BrowseModel.Mode) {
        _browser = State(initialValue: BrowseModel(mode: mode))
    }

    var body: some View {
        @Bindable var browser = browser
        Group {
            #if os(tvOS)
            TVBrowseView(browser: browser, showFilters: $showFilters)
            #else
            content
            #endif
        }
        #if os(tvOS)
        .navigationDestination(isPresented: $showFilters) { CatalogFiltersSheet(kind: browser.kind, selection: $browser.filters) }
        #else
        .sheet(isPresented: $showFilters) { NavigationStack { CatalogFiltersSheet(kind: browser.kind, selection: $browser.filters) }.softScrollEdges() }
        #endif
        .task(id: browser.key(for: model)) { await browser.load(model) }
    }

    #if !os(tvOS)
    private var updateSection: UpdateKind? {
        if case .updates(let kind) = browser.mode { return kind }
        return nil
    }

    private var content: some View {
        @Bindable var browser = browser
        return VStack(spacing: 0) {
            if browser.showsCatalogTypes {
                Picker("Тып", selection: $browser.kind) {
                    ForEach(CatalogKind.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 12).accessibilityIdentifier("catalog-types")
            }
            Group {
            switch browser.state {
            case .loading: ProgressView("Загрузка…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message): FailureView(message: message) { Task { await browser.load(model, reload: true) } }
            case .ready(let page):
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if page.docs.isEmpty {
                            ContentUnavailableView("Пакуль нічога няма", systemImage: "rectangle.stack", description: Text("Змяніце запыт або вярніцеся пазней."))
                        } else { TitleGrid(cards: page.docs, section: updateSection) }
                        if let error = browser.moreError { Text(error).foregroundStyle(.red) }
                        if page.hasMore {
                            Button { Task { await browser.loadMore(page, using: model) } } label: {
                                if browser.loadingMore { ProgressView() } else { Text("Паказаць яшчэ") }
                            }.buttonStyle(.bordered).disabled(browser.loadingMore).frame(maxWidth: .infinity)
                        }
                    }.padding()
                }.refreshable { await browser.load(model, reload: true) }
            }
            }
        }
        .inlinePageTitle().softScrollEdges()
        .toolbar {
            if browser.showsCatalogTypes {
                ToolbarItem(placement: .primaryAction) {
                    Button { showFilters = true } label: {
                        Label(browser.filterLabel, systemImage: browser.filters.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    }.accessibilityIdentifier("catalog-filters")
                }
            }
        }
    }
    #endif
}

#if !os(tvOS)
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var list = PersonalList.favorites
    var body: some View {
        if model.session?.authenticated == true {
            VStack(spacing: 0) {
                Picker("Спіс", selection: $list) { ForEach(PersonalList.allCases) { Text($0.label).tag($0) } }.padding()
                BrowseView(mode: .library(list)).id(list)
            }
        } else {
            ContentUnavailableView("Ваша калекцыя", systemImage: "bookmark", description: Text("Увайдзіце праз кнопку ўліковага запісу, каб адкрыць абранае і асабістыя спісы."))
        }
    }
}
#endif
