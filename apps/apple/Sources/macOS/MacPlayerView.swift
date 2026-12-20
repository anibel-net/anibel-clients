#if os(macOS)
import SwiftUI
import AVKit

struct MacPlayerView: View {
    let session: PlayerSession
    weak var window: MacVideoWindow?
    @Environment(\.displayScale) private var scale
    @State private var interaction: Interaction = .active(.now)

    private enum Interaction: Equatable {
        case active(Date), controls, idle
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                MacVideoSurface(session: session)
                    .allowsHitTesting(false)
                if let frame = session.subtitleImage {
                    Image(decorative: frame, scale: 1)
                        .resizable().scaledToFit().allowsHitTesting(false)
                }
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(count: 2) { window?.toggleFullScreen(nil) }
                    .onTapGesture { session.togglePlayback() }

                if interaction != .idle || session.failure != nil {
                    VStack(spacing: 0) {
                        Text(session.title + "   ·   " + session.episodeTitle)
                            .font(.headline).lineLimit(1).padding(.horizontal, 86)
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .padding(.bottom, 40)
                            .background(LinearGradient(colors: [.black.opacity(0.76), .clear], startPoint: .top, endPoint: .bottom))
                            .allowsHitTesting(false)
                        Spacer(minLength: 0)
                        if let failure = session.failure {
                            Label(failure, systemImage: "exclamationmark.triangle.fill")
                                .padding(12).background(.black.opacity(0.75), in: .rect(cornerRadius: 10))
                        }
                        MacTransport(session: session) { window?.toggleFullScreen(nil) }
                            .onHover { interaction = $0 ? .controls : .active(.now) }
                            // Keep the lower dialogue area clear, including while paused.
                            .padding(.bottom, session.subtitle == .off ? 0 : geometry.size.height * 0.20)
                    }
                    .foregroundStyle(.white)
                }
                if session.phase == .opening && session.failure == nil { ProgressView() }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { session.updateOutputSize($0, scale: scale) }
            .onChange(of: session.presentationSize) { _, _ in session.updateOutputSize(geometry.size, scale: scale) }
            .onChange(of: scale) { _, value in session.updateOutputSize(geometry.size, scale: value) }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onContinuousHover { phase in
            guard case .active = phase, interaction != .controls else { return }
            // Avoid rescheduling the hide task on every pointer event.
            if case .active(let last) = interaction, Date.now.timeIntervalSince(last) < 0.25 { return }
            interaction = .active(.now)
        }
        .onReceive(session.player.publisher(for: \.timeControlStatus)) { _ in
            if interaction != .controls { interaction = .active(.now) }
        }
        .onChange(of: interaction == .idle) { _, hidden in
            window?.showWindowButtons(!hidden)
            if hidden, let window, window.isKeyWindow, window.frame.contains(NSEvent.mouseLocation) {
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
        .task(id: interaction) {
            guard case .active = interaction else { return }
            do {
                try await Task.sleep(for: .seconds(3))
                if session.player.timeControlStatus == .playing, session.failure == nil { interaction = .idle }
            } catch { }
        }
    }
}

private struct MacVideoSurface: NSViewRepresentable {
    let session: PlayerSession

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = session.player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== session.player { view.player = session.player }
        if let overlay = view.contentOverlayView { session.enhancedVideo?.attach(to: overlay) }
    }
}

private struct MacTransport: View {
    let session: PlayerSession
    let toggleFullScreen: () -> Void
    @State private var scrub: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            VStack(spacing: 6) {
                timeline
                HStack(spacing: 9) {
                    control("gobackward.10", "Назад на 10 секунд (←)") { session.skip(-10) }
                    let paused = session.player.timeControlStatus == .paused
                    control(paused ? "play.fill" : "pause.fill", paused ? "Прайграць (прабел)" : "Паўза (прабел)",
                            action: session.togglePlayback)
                        .font(.system(size: 23)).accessibilityIdentifier("player-play-pause")
                    control("goforward.10", "Наперад на 10 секунд (→)") { session.skip(10) }
                    volume.padding(.leading, 12)
                    Spacer(minLength: 6)
                    options
                    control("arrow.up.left.and.arrow.down.right", "На ўвесь экран (F)", action: toggleFullScreen)
                        .accessibilityIdentifier("player-full-screen")
                }.font(.system(size: 18, weight: .medium))
            }
            .frame(maxWidth: 960)
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(.black.opacity(0.5), in: .rect(cornerRadius: 22))
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.14)) }
            .padding(.horizontal, 18).padding(.bottom, 16)
            .tint(.white).buttonStyle(.plain).menuStyle(.borderlessButton).menuIndicator(.hidden)
        }
    }

    private var timeline: some View {
        let length = session.player.currentItem?.duration.seconds ?? 0
        let duration = length.isFinite ? max(0, length) : 0
        let current = session.player.currentTime().seconds
        let position = scrub ?? (current.isFinite ? min(duration, max(0, current)) : 0)
        return HStack(spacing: 12) {
            Text(PlayerSession.time(position))
            Slider(value: Binding(get: { position }, set: { scrub = $0 }), in: 0...max(1, duration)) { editing in
                if !editing, let scrub {
                    session.seek(to: scrub)
                    self.scrub = nil
                }
            }.disabled(duration == 0).accessibilityLabel("Пазіцыя прагляду").accessibilityIdentifier("player-timeline")
            Text("−" + PlayerSession.time(max(0, duration - position)))
        }.font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.9))
    }

    private var volume: some View {
        let player = session.player
        let silent = player.isMuted || player.volume == 0
        return HStack(spacing: 4) {
            control(silent ? "speaker.slash.fill" : "speaker.wave.2.fill", "Гук (M)") {
                player.isMuted.toggle()
            }
            Slider(value: Binding(get: { player.isMuted ? 0 : player.volume }, set: {
                player.isMuted = false
                player.volume = $0
            }), in: 0...1)
            .controlSize(.small).frame(width: 78).accessibilityLabel("Гучнасць").help("Гучнасць (↑ ↓)")
        }
    }

    @ViewBuilder private var options: some View {
        Menu {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                Button {
                    session.player.defaultRate = Float(rate)
                    if session.player.rate > 0 { session.player.rate = Float(rate) }
                } label: {
                    Text(rate.formatted() + "×")
                    if session.player.defaultRate == Float(rate) { Image(systemName: "checkmark") }
                }
            }
        } label: { Text(session.player.defaultRate.formatted() + "×").font(.headline).frame(minWidth: 30) }
            .fixedSize().help("Хуткасць")
        if let group = session.audioGroup, !group.options.isEmpty {
            Menu {
                ForEach(group.options, id: \.self) { option in
                    Button { session.selectAudio(option) } label: {
                        Text(option.displayName)
                        if session.player.currentItem?.currentMediaSelection.selectedMediaOption(in: group) == option {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            } label: { Image(systemName: "waveform").frame(width: 28, height: 32) }
                .fixedSize().help("Аўдыя").accessibilityLabel("Аўдыя")
        }
        if session.subtitleOptions.count > 1 {
            Menu {
                Picker("Субцітры", selection: Binding(get: { session.subtitle }, set: session.selectSubtitle)) {
                    ForEach(session.subtitleOptions, id: \.self) { option in Text(session.subtitleLabel(option)).tag(option) }
                }.pickerStyle(.inline)
            } label: {
                Image(systemName: session.subtitle == .off ? "captions.bubble" : "captions.bubble.fill")
                    .frame(width: 28, height: 32)
            }.fixedSize().help("Субцітры").accessibilityLabel("Субцітры").accessibilityIdentifier("player-subtitles")
        }
        Menu {
            if !session.qualities.isEmpty {
                Picker("Якасць", selection: Binding(get: { session.quality }, set: session.selectQuality)) {
                    ForEach(session.qualities, id: \.self) { choice in Text(choice.label).tag(choice) }
                }.pickerStyle(.inline)
                Divider()
            }
            Section(session.upscaleLabel) {
                Picker(session.upscaleLabel, selection: Binding(get: { session.upscaleMode }, set: session.setUpscale)) {
                    ForEach(UpscaleMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode).disabled(mode != .off && !session.canUpscale)
                    }
                }.pickerStyle(.inline)
            }
        } label: {
            HStack(spacing: 4) {
                if session.upscaleEnabled { Image(systemName: "sparkles") }
                Text(session.quality == .automatic ? "Аўта" : session.quality.label)
            }
            .font(.callout.bold()).padding(.horizontal, 7).padding(.vertical, 4)
            .background(.white.opacity(0.15), in: .rect(cornerRadius: 6))
        }.fixedSize().help("Якасць").accessibilityIdentifier("player-quality")
    }

    private func control(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 32, height: 32).contentShape(Rectangle())
        }.help(title).accessibilityLabel(title)
    }
}
#endif
