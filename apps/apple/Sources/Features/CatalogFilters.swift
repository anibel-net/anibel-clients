import SwiftUI

enum CatalogFilter: String, CaseIterable, Identifiable, Sendable {
    case format = "type", year, genre = "genres", studio = "studies", language, status, country
    case translators, editors, dubbers, audioEngineers, programmers, typpers, cleanners
    var id: String { rawValue }
    var label: String {
        switch self {
        case .format: "Фармат"; case .year: "Год"; case .genre: "Жанр"; case .studio: "Студыя"
        case .language: "Субцітры і агучка"; case .status: "Статус"; case .country: "Краіна"
        case .translators: "Пераклад"; case .editors: "Рэдактура"; case .dubbers: "Акцёры агучкі"
        case .audioEngineers: "Праца з гукам"; case .programmers: "Праграмаванне"
        case .typpers: "Вёрстка"; case .cleanners: "Ачыстка"
        }
    }
    var single: Bool { self == .status || self == .country }
    func options(_ data: CatalogFilters, kind: CatalogKind) -> [String] {
        let video = kind == .anime || kind == .cinema
        let values: [String]
        switch self {
        case .language: values = video ? ["sub", "dub"] : []
        case .status: values = kind == .games ? [] : ["ongoing", "finished"]
        case .country: values = kind == .anime ? ["china"] : []
        case .studio: values = kind == .anime ? data.values("studios") : []
        case .format: values = kind == .games ? [] : data.values("types")
        case .year: return Set(data.values("years").compactMap(Int64.init)).sorted(by: >).map(String.init)
        case .dubbers: values = video ? data.values(rawValue) : []
        default: values = data.values(rawValue)
        }
        var seen = Set<String>()
        return values.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted }
    }
    static func arguments(_ selection: [Self: Set<String>]) -> [String: JSONValue] {
        Dictionary(uniqueKeysWithValues: selection.compactMap { key, values in
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            let value: JSONValue
            if key == .status { value = .string(sorted[0]) }
            else if key == .year { value = .array(sorted.compactMap(Int64.init).map(JSONValue.integer)) }
            else { value = .array((key.single ? Array(sorted.prefix(1)) : sorted).map(JSONValue.string)) }
            return (key.rawValue, value)
        })
    }
}

struct LocalizationCredit: Identifiable, Hashable, Sendable {
    let name: String
    let role: CatalogFilter
    var id: String { role.rawValue + ":" + name }
}

extension MediaDetail {
    var credits: [LocalizationCredit] {
        let groups: [(CatalogFilter, [String]?)] = [
            (.translators, translators), (.editors, editors), (.dubbers, dubbers),
            (.audioEngineers, audioEngineers), (.programmers, programmers),
            (.typpers, typpers), (.cleanners, cleanners)
        ]
        var seen = Set<LocalizationCredit>()
        return groups.flatMap { role, names in
            (names ?? []).filter { !$0.isEmpty }.map { LocalizationCredit(name: $0, role: role) }
        }.filter { seen.insert($0).inserted }
    }
}

extension Dictionary where Key == CatalogFilter, Value == Set<String> {
    mutating func toggle(_ value: String, for key: CatalogFilter) {
        var choices = self[key] ?? []
        if choices.contains(value) { choices.remove(value) }
        else if key.single { choices = [value] }
        else { choices.insert(value) }
        self[key] = choices.isEmpty ? nil : choices
    }
}

struct CatalogFiltersSheet: View {
    let kind: CatalogKind
    @Binding var selection: [CatalogFilter: Set<String>]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var state: LoadState<CatalogFilters> = .loading
    var body: some View {
        Group {
            switch state {
            case .loading: ProgressView("Загрузка фільтраў…")
            case .failed(let message): FailureView(message: message) { Task { await load() } }
            case .ready(let data):
                #if os(macOS)
                MacFilters(kind: kind, data: data, selection: $selection)
                #elseif os(tvOS)
                TVCatalogFilters(kind: kind, data: data, selection: $selection)
                #else
                List { CatalogFilterLinks(keys: CatalogFilter.allCases, kind: kind, data: data, selection: $selection) }
                #endif
            }
        }
        #if os(iOS)
        .navigationTitle("Фільтры").inlinePageTitle().softScrollEdges()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Скінуць") { selection = [:] }.disabled(selection.isEmpty).accessibilityIdentifier("filters-clear") }
            ToolbarItem(placement: .primaryAction) { Button("Гатова", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("filters-done") }
        }
        #endif
        .task(id: kind) { await load() }
    }
    private func load() async {
        guard let core = model.core else { return }
        if case .ready = state { return }
        state = .loading
        do {
            let value: CatalogFilters = try await core.call(.filters, ["mediaType": .string(kind.rawValue)])
            try Task.checkCancellation()
            state = .ready(value)
        } catch { if !Task.isCancelled { state = .failed(error.localizedDescription) } }
    }
}

#if !os(macOS)
struct CatalogFilterLinks: View {
    let keys: [CatalogFilter]
    let kind: CatalogKind
    let data: CatalogFilters
    @Binding var selection: [CatalogFilter: Set<String>]

    var body: some View {
        ForEach(keys) { key in
            let values = key.options(data, kind: kind)
            if !values.isEmpty {
                NavigationLink {
                    CatalogFilterOptions(key: key, values: values, selection: $selection)
                } label: {
                    LabeledContent(key.label, value: (selection[key] ?? []).sorted().map(metadataLabel).joined(separator: ", "))
                        .lineLimit(1)
                }.accessibilityIdentifier("filter-" + key.rawValue)
            }
        }
    }
}

private struct CatalogFilterOptions: View {
    let key: CatalogFilter
    let values: [String]
    @Binding var selection: [CatalogFilter: Set<String>]
    @State private var query = ""
    var body: some View {
        #if os(tvOS)
        TVSettingsPanel(title: key.label, symbol: "checklist", explanation: selectionSummary,
                        search: values.count > 12 ? $query : nil) {
            options
        }
        #else
        List { options }
            .navigationTitle(key.label).inlinePageTitle().softScrollEdges()
            .searchable(text: $query, prompt: "Пошук")
        #endif
    }

    #if os(tvOS)
    private var selectionSummary: String {
        guard let choices = selection[key], !choices.isEmpty else {
            return key.single ? "Выберыце адзін варыянт." : "Можна выбраць некалькі варыянтаў."
        }
        return choices.sorted().map(metadataLabel).joined(separator: ", ")
    }
    #endif

    private var options: some View {
        let matches = values.filter { query.isEmpty || metadataLabel($0).localizedStandardContains(query) }
        return Group {
            if matches.isEmpty { Text("Нічога не знойдзена").foregroundStyle(.secondary) }
            CatalogOptionRows(key: key, values: matches, selection: $selection)
        }
    }
}

struct CatalogOptionRows: View {
    let key: CatalogFilter
    let values: [String]
    @Binding var selection: [CatalogFilter: Set<String>]

    var body: some View {
        ForEach(values, id: \.self) { value in
            let selected = selection[key]?.contains(value) == true
            Button {
                selection.toggle(value, for: key)
            } label: {
                HStack { Text(metadataLabel(value)); Spacer(); if selected { Image(systemName: "checkmark") } }
            }.accessibilityValue(selected ? "Выбрана" : "Не выбрана").accessibilityIdentifier("filter-option-" + key.rawValue + "-" + value)
        }
    }
}
#endif
