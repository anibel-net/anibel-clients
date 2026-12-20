#if os(macOS)
import SwiftUI
import AVKit

/// One nonmodal window follows the session owned by the app. A delayed close
/// from the old window must never stop a replacement episode.
@MainActor
final class MacPlaybackWindow: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private var onClose: (() -> Void)?

    func showDestination(of model: AppModel) {
        let old = window
        old?.delegate = nil
        old?.close()
        window = nil
        onClose = nil
        guard let target = model.destination else { return }

        let frame = NSRect(x: 0, y: 0, width: 1024, height: 576)
        let window: NSWindow
        switch target {
        case .video(let session):
            let video = MacVideoWindow(contentRect: frame,
                                      styleMask: [.closable, .titled, .miniaturizable, .resizable, .fullSizeContentView],
                                      backing: .buffered, defer: false)
            video.session = session
            video.title = session.title + " — " + session.episodeTitle
            video.titleVisibility = .hidden
            video.titlebarAppearsTransparent = true
            video.backgroundColor = .black
            video.appearance = NSAppearance(named: .darkAqua)
            let host = NSHostingView(rootView: MacPlayerView(session: session, window: video))
            host.sizingOptions = []
            video.contentView = host
            window = video
        case .drive(let preview):
            window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
            window.title = preview.title
            window.contentView = NSHostingView(rootView: MacDriveView(preview: preview))
        }

        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.contentMinSize = NSSize(width: 600, height: 338)
        window.collectionBehavior = [.fullScreenPrimary]
        if !window.setFrameUsingName("AnibelPlayback") { window.center() }
        window.setFrameAutosaveName("AnibelPlayback")
        window.delegate = self
        self.window = window
        onClose = { Task { await model.dismissPlayer(target) } }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        window = nil
        onClose?()
        onClose = nil
    }
}

final class MacVideoWindow: NSWindow {
    weak var session: PlayerSession?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isKeyWindow, handlePlaybackKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    func handlePlaybackKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let session else { return false }
        switch event.specialKey {
        case .leftArrow: session.skip(-10)
        case .rightArrow: session.skip(10)
        case .upArrow: session.adjustVolume(by: 0.05)
        case .downArrow: session.adjustVolume(by: -0.05)
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case " ": if !event.isARepeat { session.togglePlayback() }
            case "m": if !event.isARepeat { session.player.isMuted.toggle() }
            case "f": if !event.isARepeat { toggleFullScreen(nil) }
            case "\u{1b}": if !event.isARepeat { cancelOperation(nil) }
            default: return false
            }
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        if styleMask.contains(.fullScreen) { toggleFullScreen(sender) }
        else { performClose(sender) }
    }

    func showWindowButtons(_ visible: Bool) {
        for button: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.alphaValue = visible ? 1 : 0
        }
    }
}

extension PlayerSession {
    func skip(_ seconds: Double) { seek(to: player.currentTime().seconds + seconds) }

    func adjustVolume(by change: Float) {
        player.volume = min(1, max(0, player.volume + change))
        player.isMuted = false
    }
}

private struct MacDriveView: View {
    let preview: DrivePreview

    var body: some View {
        VStack(spacing: 0) {
            if AppModel.fixtureDirectory == nil { DriveWebView(url: preview.url) }
            else { Text("Google Drive").frame(maxWidth: .infinity, maxHeight: .infinity) }
            Divider()
            Link(destination: preview.url) {
                Label("Адкрыць у Google Drive", systemImage: "arrow.up.right.square")
            }.padding(10)
        }
    }
}
#endif
