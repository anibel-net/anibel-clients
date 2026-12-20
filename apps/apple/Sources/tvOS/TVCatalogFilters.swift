#if os(tvOS)
import SwiftUI

struct TVCatalogFilters: View {
    let kind: CatalogKind
    let data: CatalogFilters
    @Binding var selection: [CatalogFilter: Set<String>]
    @Environment(\.dismiss) private var dismiss

    private let common: [CatalogFilter] = [.genre, .year, .format, .status]

    var body: some View {
        let versions = CatalogFilter.language.options(data, kind: kind)
        let extra = CatalogFilter.allCases.filter {
            $0 != .language && !common.contains($0) && !$0.options(data, kind: kind).isEmpty
        }
        TVSettingsPanel(title: "Фільтры", symbol: "line.3.horizontal.decrease.circle",
                        explanation: summary) {
            if !versions.isEmpty {
                Section(CatalogFilter.language.label) {
                    CatalogOptionRows(key: .language, values: versions, selection: $selection)
                }
            }
            Section("Асноўныя фільтры") {
                CatalogFilterLinks(keys: common, kind: kind, data: data, selection: $selection)
                if !extra.isEmpty {
                    NavigationLink("Яшчэ фільтры") {
                        TVSettingsPanel(title: "Яшчэ фільтры", symbol: "checklist", explanation: summary) {
                            CatalogFilterLinks(keys: extra, kind: kind, data: data, selection: $selection)
                        }
                    }.accessibilityIdentifier("filters-more")
                }
            }
            Section {
                Button("Гатова") { dismiss() }.accessibilityIdentifier("filters-done")
                Button("Скінуць") { selection = [:] }
                    .disabled(selection.isEmpty).accessibilityIdentifier("filters-clear")
            }
        }
    }

    private var summary: String {
        let labels = CatalogFilter.allCases.flatMap { (selection[$0] ?? []).sorted().map(metadataLabel) }
        return labels.isEmpty ? "Выберыце фільтры для раздзела «\(kind.label)»." : labels.joined(separator: " · ")
    }
}
#endif
