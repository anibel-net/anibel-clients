#if os(tvOS)
import AVKit

/// AVKit accepts flat action lists on the transport bar. Rebuild them only
/// when the selection changes, never for a subtitle image update.
@MainActor
final class TVPlayerMenus {
    private struct Selection: Equatable {
        let sessionId: UInt64
        let qualities: [PlaybackQuality]
        let quality: PlaybackQuality
        let subtitle: PlayerSession.Subtitle
        let mode: UpscaleMode
        let label: String
    }
    private var selection: Selection?

    private func metadata(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }

    func update(_ controller: AVPlayerViewController, session: PlayerSession) {
        let current = Selection(sessionId: session.opened.sessionId, qualities: session.qualities,
                                quality: session.quality, subtitle: session.subtitle,
                                mode: session.upscaleMode, label: session.upscaleLabel)
        guard current != selection, let item = session.player.currentItem else { return }
        if current.sessionId != selection?.sessionId {
            controller.allowedSubtitleOptionLanguages = session.opened.subtitlePaths.isEmpty ? nil : []
            item.externalMetadata = [
                metadata(.commonIdentifierTitle, session.title),
                metadata(.iTunesMetadataTrackSubTitle, session.episodeTitle)
            ]
        }
        selection = current
        var menus: [UIMenuElement] = []
        if !session.opened.subtitlePaths.isEmpty {
            let actions = session.subtitleOptions.map { option in
                UIAction(title: session.subtitleLabel(option), state: current.subtitle == option ? .on : .off) { [weak session] _ in
                    session?.selectSubtitle(option)
                }
            }
            menus.append(UIMenu(title: "Субцітры", image: UIImage(systemName: "captions.bubble"),
                                options: .singleSelection, children: actions))
        }
        let choices = session.qualities.map { option in
            UIAction(title: option.label, state: current.quality == option ? .on : .off) { [weak session] _ in
                session?.selectQuality(option)
            }
        }
        if !choices.isEmpty {
            menus.append(UIMenu(title: "Якасць", image: UIImage(systemName: "gearshape"),
                                options: .singleSelection, children: choices))
        }
        let options = UpscaleMode.allCases.map { mode in
            UIAction(title: mode.label,
                     attributes: mode == .off || session.canUpscale ? [] : .disabled,
                     state: current.mode == mode ? .on : .off) { [weak session] _ in
                session?.setUpscale(mode)
            }
        }
        menus.append(UIMenu(title: current.label, image: UIImage(systemName: "sparkles"),
                            options: .singleSelection, children: options))
        controller.transportBarCustomMenuItems = menus
    }
}
#endif
