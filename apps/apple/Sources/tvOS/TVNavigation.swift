#if os(tvOS)
import SwiftUI

struct TVNavigation<Content: View>: View {
    @Environment(AppModel.self) private var model
    @Binding var topShelf: TVTitleLink?
    let content: (AppPage) -> Content

    var body: some View {
        if let link = topShelf {
            // Selecting a poster opens a focused detail screen. Replacing a link
            // must also discard navigation and title state for the previous one.
            NavigationStack {
                DetailView(card: link.card, model: model)
                    .onExitCommand { topShelf = nil }
                    .navigationDestination(for: MediaCard.self) { card in DetailView(card: card, model: model) }
            }
            .id(link)
        } else if #available(tvOS 18, *) {
            tabs.tabViewStyle(.sidebarAdaptable)
        } else {
            tabs
        }
    }

    private var tabs: some View {
        TabView {
            ForEach(AppPage.allCases) { page in
                content(page)
                    .tabItem { Label(page.label, systemImage: page.symbol) }
            }
        }
    }
}
#endif
