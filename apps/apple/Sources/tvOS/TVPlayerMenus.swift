#if os(tvOS)
import AVKit

/// AVKit accepts flat action lists on the transport bar. Rebuild them only
/// when the selection changes, never for a subtitle image update.
@MainActor
final class TVPlayerMenus {
    private struct Selection: Equatable {
        let quality: PlaybackQuality
        let subtitle: PlayerSession.Subtitle
        let enabled: Bool
        let label: String
    }
    private var selection: Selection?

    func update(_ controller: AVPlayerViewController, session: PlayerSession) {
        let current = Selection(quality: session.quality, subtitle: session.subtitle,
                                enabled: session.upscaleEnabled, label: session.upscaleLabel)
        guard current != selection else { return }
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
        let options = [false, true].map { enabled in
            UIAction(title: enabled ? "Уключыць" : "Выключыць",
                     attributes: !enabled || session.canUpscale ? [] : .disabled,
                     state: current.enabled == enabled ? .on : .off) { [weak session] _ in
                session?.setUpscale(enabled)
            }
        }
        menus.append(UIMenu(title: current.label, image: UIImage(systemName: "sparkles"),
                            options: .singleSelection, children: options))
        controller.transportBarCustomMenuItems = menus
    }
}
#endif
