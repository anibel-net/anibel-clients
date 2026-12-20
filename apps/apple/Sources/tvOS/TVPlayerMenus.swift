#if os(tvOS)
import UIKit

extension PlayerSession {
    var transportMenus: [UIMenuElement] {
        var menus: [UIMenuElement] = []
        if !opened.subtitlePaths.isEmpty {
            let actions = subtitleOptions.map { option in
                UIAction(title: subtitleLabel(option), state: subtitle == option ? .on : .off) { [weak self] _ in
                    self?.selectSubtitle(option)
                }
            }
            menus.append(UIMenu(title: "Субцітры", image: UIImage(systemName: "captions.bubble"),
                                options: .singleSelection, children: actions))
        }
        if !qualities.isEmpty {
            let actions = qualities.map { option in
                UIAction(title: option.label, state: quality == option ? .on : .off) { [weak self] _ in
                    self?.selectQuality(option)
                }
            }
            menus.append(UIMenu(title: "Якасць", image: UIImage(systemName: "gearshape"),
                                options: .singleSelection, children: actions))
        }
        return menus
    }
}
#endif
