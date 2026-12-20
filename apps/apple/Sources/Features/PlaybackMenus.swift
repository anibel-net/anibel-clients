#if os(iOS)
import SwiftUI
import AVFoundation

struct PlaybackMenus: View {
    let session: PlayerSession

    var body: some View {
        Menu {
            if session.usesAirPlay { Text("AirPlay выбірае якасць аўтаматычна.") }
            if !session.qualities.isEmpty {
                Picker("Якасць", selection: Binding(get: { session.quality }, set: session.selectQuality)) {
                    ForEach(session.qualities, id: \.self) { quality in
                        Text(quality.label).tag(quality).disabled(session.usesAirPlay && quality != .automatic)
                    }
                }
                Divider()
            }
            Toggle(session.upscaleLabel, isOn: Binding(get: { session.upscaleEnabled }, set: session.setUpscale))
                .disabled(!session.canUpscale)
        } label: {
            label("Якасць", symbol: session.upscaleEnabled ? "sparkles" : "gearshape")
        }.accessibilityIdentifier("player-quality")
        if session.subtitleOptions.count > 1 {
            Menu {
                if session.player.isExternalPlaybackActive, !session.opened.subtitlePaths.isEmpty {
                    Text("Субцітры Anibel.Net бачныя толькі на гэтай прыладзе.")
                }
                Picker("Субцітры", selection: Binding(get: { session.subtitle }, set: session.selectSubtitle)) {
                    ForEach(session.subtitleOptions, id: \.self) { option in
                        Text(session.subtitleLabel(option)).tag(option)
                    }
                }
            } label: {
                label("Субцітры", symbol: "captions.bubble")
            }.accessibilityIdentifier("player-subtitles")
        }
    }

    private func label(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .frame(width: 44, height: 44)
    }
}
#endif
