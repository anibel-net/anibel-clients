#if !os(tvOS)
import SwiftUI
import WebKit

struct DrivePreviewView: View {
    let preview: DrivePreview
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if AppModel.fixtureDirectory == nil {
                    DriveWebView(url: preview.url)
                } else {
                    Text("Google Drive")
                }
            }
            .navigationTitle(preview.title).inlinePageTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыць", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Link(destination: preview.url) {
                        Label("Адкрыць у Google Drive", systemImage: "arrow.up.right.square")
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 480)
        #endif
    }
}

private struct DriveWebView {
    let url: URL

    @MainActor func makeView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsAirPlayForMediaPlayback = true
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        #endif
        let view = WKWebView(frame: .zero, configuration: config)
        view.load(URLRequest(url: url))
        return view
    }
}

#if os(iOS)
extension DriveWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeView() }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
extension DriveWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeView() }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif
#endif
