#if os(iOS)
import SwiftUI
import AVKit

struct PlayerControls: View {
    let session: PlayerSession
    let close: () -> Void
    private enum Visibility: Equatable {
        case hidden, visible(Date), interacting
    }

    @State private var visibility = Visibility.visible(.now)
    @State private var scrub: Double?
    @State private var showInformation = false

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width > geometry.size.height
            ZStack {
                Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                    .onTapGesture { visibility = visibility == .hidden ? .visible(.now) : .hidden }
                if visibility != .hidden {
                    LinearGradient(colors: [.black.opacity(0.55), .clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea().allowsHitTesting(false)
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        let duration = session.player.currentItem?.duration.seconds ?? 0
                        let limit = duration.isFinite && duration > 0 ? duration : 0
                        let current = session.player.currentTime().seconds
                        let position = current.isFinite ? min(limit, max(0, current)) : 0
                        ZStack {
                            VStack(spacing: 0) {
                                header(wide: wide)
                                Spacer(minLength: 0)
                                footer(wide: wide, position: scrub ?? position, duration: limit)
                            }
                            transport(wide: wide, position: position)
                        }
                    }
                    .padding(.horizontal, wide ? 16 : 22)
                    .padding(.vertical, wide ? 12 : 16)
                    .buttonStyle(.plain).tint(.white).foregroundStyle(.white)
                }
            }
        }
        .task(id: visibility) {
            guard case .visible = visibility else { return }
            do {
                try await Task.sleep(for: .seconds(5))
                if !showInformation, session.player.timeControlStatus == .playing { visibility = .hidden }
            } catch { }
        }
        .sheet(isPresented: $showInformation, onDismiss: { visibility = .visible(.now) }) {
            NavigationStack {
                ScrollView { VStack(alignment: .leading, spacing: 12) { Text(session.title).font(.title2.bold()); Text(session.episodeTitle) }.frame(maxWidth: .infinity, alignment: .leading).padding(24) }
                    .navigationTitle("Інфармацыя").inlinePageTitle().softScrollEdges()
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button("Закрыць", systemImage: "xmark") { showInformation = false } } }
            }.softScrollEdges()
        }
    }
    private func interactionChanged(_ active: Bool) {
        visibility = active ? .interacting : .visible(.now)
    }

    private func header(wide: Bool) -> some View {
        HStack(spacing: 10) {
            Button(action: close) {
                Label("Закрыць", systemImage: "xmark")
                    .labelStyle(.iconOnly).font(.title2).frame(width: 48, height: 48)
                    .contentShape(Circle())
            }.playbackGlass(in: .circle).disabled(session.phase == .closed)
            if wide { title(wide: true) }
            Spacer(minLength: 0)
            AirPlayPicker(presentationChanged: interactionChanged)
                .frame(width: 48, height: 48).playbackGlass(in: .circle)
            HStack(spacing: 10) {
                Slider(value: Binding(get: { Double(session.player.volume) }, set: { session.player.volume = Float($0) }),
                       in: 0...1, onEditingChanged: interactionChanged)
                    .accessibilityLabel("Гучнасць")
                Image(systemName: "speaker.wave.2.fill")
            }
            .padding(.horizontal, 16).frame(maxWidth: wide ? 210 : 160).frame(height: 48)
            .playbackGlass(in: .capsule)
        }
    }

    private func transport(wide: Bool, position: Double) -> some View {
        HStack(spacing: wide ? 72 : 36) {
            skip(-10, position: position)
            Button { session.togglePlayback(); visibility = .visible(.now) } label: {
                Group {
                    if session.player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: session.player.timeControlStatus == .paused ? "play.fill" : "pause.fill")
                            .font(.system(size: wide ? 42 : 34))
                    }
                }.frame(width: wide ? 96 : 80, height: wide ? 96 : 80)
            }.playbackGlass(in: .circle).accessibilityIdentifier("player-play-pause")
                .accessibilityLabel(session.player.timeControlStatus == .paused ? "Прайграць" : "Паўза")
            skip(10, position: position)
        }
    }

    private func title(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.episodeTitle).font(.subheadline.weight(.medium)).lineLimit(1)
            Text(session.title).font(wide ? .title2.bold() : .headline).lineLimit(wide ? 1 : 2)
        }
    }

    private func footer(wide: Bool, position: Double, duration: Double) -> some View {
        VStack(alignment: .leading, spacing: wide ? 8 : 14) {
            if !wide {
                HStack(alignment: .bottom, spacing: 12) {
                    title(wide: false)
                    Spacer(minLength: 0)
                    settings
                }
            }
            HStack(spacing: 10) {
                Text(time(position)).frame(minWidth: 44)
                Slider(value: Binding(get: { position }, set: { scrub = $0 }), in: 0...max(1, duration)) { editing in
                    interactionChanged(editing)
                    if !editing, let scrub { session.seek(to: scrub); self.scrub = nil }
                }.disabled(duration == 0).accessibilityLabel("Пазіцыя прагляду").accessibilityIdentifier("player-timeline")
                Text("−" + time(max(0, duration - position))).frame(minWidth: 50)
            }.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.9))
            HStack {
                Button { showInformation = true } label: {
                    if wide { Label("Інфармацыя", systemImage: "info.circle").labelStyle(.iconOnly).font(.title3).frame(width: 44, height: 44) }
                    else { Text("Інфармацыя").padding(.horizontal, 18).frame(minHeight: 44) }
                }.playbackGlass(in: .capsule)
                if wide {
                    Spacer(minLength: 0)
                    settings
                }
            }
            if let failure = session.failure {
                Text(failure).font(.callout).padding(12).background(.red.opacity(0.8), in: .rect(cornerRadius: 12))
            }
        }
    }

    private func skip(_ seconds: Double, position: Double) -> some View {
        Button { session.seek(to: position + seconds); visibility = .visible(.now) } label: {
            Image(systemName: seconds < 0 ? "gobackward.10" : "goforward.10").font(.title).frame(width: 62, height: 62)
        }.playbackGlass(in: .circle).accessibilityLabel(seconds < 0 ? "Назад на 10 секунд" : "Наперад на 10 секунд")
    }
    private var settings: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                    Button { session.player.defaultRate = Float(rate); if session.player.rate > 0 { session.player.rate = Float(rate) } } label: {
                        Text(rate.formatted() + "×")
                        if session.player.defaultRate == Float(rate) { Image(systemName: "checkmark") }
                    }
                }
            } label: { Label("Хуткасць", systemImage: "gauge.with.dots.needle.50percent").frame(width: 44, height: 44) }
            if let group = session.audioGroup, !group.options.isEmpty {
                Menu {
                    ForEach(group.options, id: \.self) { option in
                        Button { session.selectAudio(option) } label: {
                            Text(option.displayName)
                            if session.player.currentItem?.currentMediaSelection.selectedMediaOption(in: group) == option { Image(systemName: "checkmark") }
                        }
                    }
                } label: { Label("Аўдыя", systemImage: "waveform").frame(width: 44, height: 44) }
            }
            Menu {
                if session.player.isExternalPlaybackActive, !session.opened.subtitlePaths.isEmpty {
                    Text("Субцітры бачныя толькі на гэтай прыладзе.")
                }
                Button { session.selectSubtitle(nil) } label: { Text("Без субцітраў"); if session.subtitleIndex == nil { Image(systemName: "checkmark") } }
                ForEach(session.opened.subtitlePaths.indices, id: \.self) { index in
                    Button { session.selectSubtitle(index) } label: { Text(session.subtitleLabel(index)); if session.subtitleIndex == index { Image(systemName: "checkmark") } }
                }
            } label: { Label("Субцітры", systemImage: "captions.bubble").frame(width: 44, height: 44) }
        }.labelStyle(.iconOnly).font(.title3).padding(.horizontal, 6).playbackGlass(in: .capsule)
    }
    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "0:00" }
        let value = Int(seconds)
        let seconds = String(format: "%02d", value % 60)
        if value >= 3600 { return String(value / 3600) + ":" + String(format: "%02d", (value / 60) % 60) + ":" + seconds }
        return String(value / 60) + ":" + seconds
    }
}

private struct AirPlayPicker: UIViewRepresentable {
    let presentationChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(presentationChanged) }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.tintColor = .white
        picker.activeTintColor = .systemBlue
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        let presentationChanged: (Bool) -> Void
        init(_ presentationChanged: @escaping (Bool) -> Void) { self.presentationChanged = presentationChanged }
        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) { presentationChanged(true) }
        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) { presentationChanged(false) }
    }
}

private extension View {
    @ViewBuilder func playbackGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, *) { self.glassEffect(.regular, in: shape) }
        else { self.background(.ultraThinMaterial, in: shape) }
    }
}
#endif
