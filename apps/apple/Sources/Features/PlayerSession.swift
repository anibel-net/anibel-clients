import SwiftUI
import AVKit

@MainActor @Observable
final class PlayerSession: Identifiable {
    enum Phase { case opening, playing, ended, closed }
    private enum Report: String { case ready, position, ended, close }
    nonisolated var id: UInt64 { opened.sessionId }
    let title: String
    let episodeTitle: String
    let player: AVPlayer
    let opened: PlaybackOpen
    private(set) var phase = Phase.opening
    private(set) var failure: String?
    private(set) var subtitleImage: CGImage?
    private(set) var subtitleIndex: Int?
    private(set) var audioGroup: AVMediaSelectionGroup?
    var outputSize = CGSize(width: 1280, height: 720)
    private(set) var presentationSize = CGSize(width: 16, height: 9)
    private let core: CoreClient
    private let subtitles = ASSRenderer()
    private var sequence: UInt64 = 0
    private var timeObserver: Any?
    private var positionObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var renderTask: Task<Void, Never>?
    private var reportTask: Task<Void, Never>?
    private var subtitleTask: Task<Void, Never>?

    private init(core: CoreClient, opened: PlaybackOpen, title: String, episode: Episode, url: URL) {
        self.core = core
        self.opened = opened
        self.title = title
        self.episodeTitle = episode.title ?? episode.name
        self.player = AVPlayer(url: url)
        #if !os(iOS)
        self.player.allowsExternalPlayback = false
        #endif
    }

    static func open(core: CoreClient, episode: Episode, mediaId: String, title: String) async throws -> PlayerSession {
        guard let address = episode.url else { throw CoreFailure(code: "not_found", message: "No source") }
        let opened: PlaybackOpen = try await core.call(.playbackOpen, ["url": .string(address), "episodeId": .string(episode.id), "episodeType": .string(episode.type ?? "sub"), "preferDash": .bool(false)])
        var allocated: PlayerSession?
        do {
            guard opened.intent.kind == .native, let source = opened.intent.videoSrc,
                  let url = source.hasPrefix("/") ? URL(fileURLWithPath: source) : URL(string: source),
                  ["https", "http", "file"].contains(url.scheme ?? ""), opened.intent.audioSrc == nil else {
                throw CoreFailure(code: "unsupported", message: "This source is not supported by the Apple player")
            }
            let session = PlayerSession(core: core, opened: opened, title: title, episode: episode, url: url)
            allocated = session
            try await session.prepare()
            let _: CoreStatus = try await core.call(.rememberEpisode, ["mediaId": .string(mediaId), "episodeId": .string(episode.id), "episodeType": .string(episode.type ?? "sub")])
            return session
        } catch {
            if let allocated { await allocated.close() }
            else {
                let _: PlaybackAction? = try? await core.call(.playbackReport, ["sessionId": .unsigned(opened.sessionId), "sequence": .unsigned(1), "event": .string("close"), "position": .number(0), "duration": .number(0)])
            }
            throw error
        }
    }

    private func prepare() async throws {
        #if os(iOS) || os(tvOS)
        try await PlaybackAudioSession.activate(true)
        #endif
        guard let item = player.currentItem else { throw CoreFailure(code: "playback", message: "No player item") }
        let audible = try await item.asset.loadMediaSelectionGroup(for: .audible)
        audioGroup = audible
        let options = audible?.options ?? []
        let audio = options.enumerated().map { index, option in
            JSONValue.object(["id": .integer(Int64(index + 1)), "lang": .string(option.extendedLanguageTag ?? ""), "title": .string(option.displayName)])
        }
        let external = opened.subtitlePaths.enumerated().map { index, path in
            JSONValue.object(["id": .integer(Int64(index + 1)), "fileName": .string(URL(fileURLWithPath: path).lastPathComponent), "title": .string(opened.intent.subtitles.indices.contains(index) ? opened.intent.subtitles[index].label ?? "" : "")])
        }
        let selection: TrackSelection = try await core.call(.selectTracks, ["audio": .array(audio), "subtitles": .array(external), "preferDub": .bool(opened.preferDub)])
        if let id = selection.audio, id > 0, id <= options.count, let audible { item.select(options[id - 1], in: audible) }
        if let id = selection.subtitle, id > 0, id <= opened.subtitlePaths.count {
            subtitleIndex = id - 1
            try await subtitles.load(path: opened.subtitlePaths[id - 1], fonts: opened.configDirectory + "/fonts")
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1.0 / 24, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        positionObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .playing, self.reportTask == nil else { return }
                self.report(.position)
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase != .closed else { return }
                self.phase = .ended
                self.report(.ended)
            }
        }
        player.play()
    }

    private func tick() {
        guard phase != .closed else { return }
        if player.currentItem?.status == .failed {
            failure = "Не ўдалося адкрыць відэа. Магчыма, фармат не падтрымліваецца."
            return
        }
        if phase == .opening, player.currentItem?.status == .readyToPlay {
            if let size = player.currentItem?.presentationSize, size.width > 0, size.height > 0 { presentationSize = size }
            phase = .playing
            report(.ready)
        }
        guard phase == .playing else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds >= 0 else { return }
        guard subtitleIndex != nil, renderTask == nil, subtitleTask == nil else { return }
        let size = outputSize
        renderTask = Task { [weak self] in
            guard let self else { return }
            let index = self.subtitleIndex
            let frame = await subtitles.frame(time: seconds, size: size)
            if phase != .closed, subtitleTask == nil, subtitleIndex == index, case .updated(let image) = frame { subtitleImage = image }
            renderTask = nil
        }
    }

    func selectSubtitle(_ index: Int?) {
        guard phase != .closed, subtitleIndex != index else { return }
        if let index, !opened.subtitlePaths.indices.contains(index) { return }
        let previous = subtitleTask
        previous?.cancel()
        subtitleIndex = index
        subtitleImage = nil
        subtitleTask = Task {
            await previous?.value
            await renderTask?.value
            guard !Task.isCancelled else { return }
            do {
                try await subtitles.load(path: index.map { opened.subtitlePaths[$0] }, fonts: opened.configDirectory + "/fonts")
            } catch {
                guard !Task.isCancelled else { return }
                subtitleIndex = nil
                failure = "Не ўдалося адкрыць субцітры."
            }
            guard !Task.isCancelled else { return }
            subtitleTask = nil
            // A paused player has no periodic callbacks to refresh the current cue.
            tick()
        }
    }

    func selectAudio(_ option: AVMediaSelectionOption) {
        guard phase != .closed, let audioGroup, audioGroup.options.contains(option) else { return }
        player.currentItem?.select(option, in: audioGroup)
    }

    func seek(to seconds: Double) {
        let duration = player.currentItem?.duration.seconds ?? 0
        guard phase != .closed, seconds.isFinite, duration.isFinite, duration > 0 else { return }
        if phase == .ended { phase = .playing }
        player.seek(to: CMTime(seconds: min(duration, max(0, seconds)), preferredTimescale: 600))
    }

    func togglePlayback() {
        guard phase != .closed else { return }
        if player.timeControlStatus == .paused {
            if phase == .ended { seek(to: 0) }
            player.play()
        } else { player.pause() }
    }

    func subtitleLabel(_ index: Int) -> String {
        if opened.intent.subtitles.indices.contains(index), let label = opened.intent.subtitles[index].label, !label.isEmpty { return label }
        return "Субцітры \(index + 1)"
    }

    private func report(_ event: Report) {
        let (next, overflow) = sequence.addingReportingOverflow(1)
        guard !overflow else { failure = "Дасягнуты ліміт прагляду."; return }
        sequence = next
        let position = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds ?? 0
        let args: [String: JSONValue] = ["sessionId": .unsigned(id), "sequence": .unsigned(next), "event": .string(event.rawValue), "position": .number(position.isFinite ? max(0,position) : 0), "duration": .number(duration.isFinite ? max(0,duration) : 0)]
        let previous = reportTask
        reportTask = Task { [weak self, core] in
            await previous?.value
            do {
                let action: PlaybackAction = try await core.call(.playbackReport, args)
                if event == .ready, let target = action.seekTo, target.isFinite, self?.phase == .playing {
                    await self?.player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
                }
            } catch { self?.failure = "Не ўдалося захаваць пазіцыю прагляду." }
            if self?.sequence == next { self?.reportTask = nil }
        }
    }

    func close() async {
        guard phase != .closed else { return }
        phase = .closed
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        if let positionObserver { player.removeTimeObserver(positionObserver); self.positionObserver = nil }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        subtitleTask?.cancel()
        await subtitleTask?.value
        await renderTask?.value
        subtitleImage = nil
        report(.close)
        await reportTask?.value
        player.replaceCurrentItem(with: nil)
        #if os(iOS) || os(tvOS)
        try? await PlaybackAudioSession.activate(false)
        #endif
    }
}

struct PlayerScreen: View {
    let session: PlayerSession
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var scale
    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack {
                Button("Закрыць", systemImage: "xmark", action: close).disabled(session.phase == .closed)
                Spacer()
                Text(session.title).font(.headline).lineLimit(1)
                Spacer()
                Menu {
                    Button("Без субцітраў") { session.selectSubtitle(nil) }
                    ForEach(session.opened.subtitlePaths.indices, id: \.self) { index in
                        Button {
                            session.selectSubtitle(index)
                        } label: {
                            Text(session.subtitleLabel(index))
                            if session.subtitleIndex == index { Image(systemName: "checkmark") }
                        }
                    }
                } label: { Label("Субцітры", systemImage: "captions.bubble") }
            }.padding()
            video
        }
        .overlay(alignment: .bottom) { errorMessage }
        .frame(minWidth: 300, minHeight: 350)
        .onDisappear(perform: close)
        #else
        ZStack {
            video.background(.black).ignoresSafeArea()
            #if os(iOS)
            PlayerControls(session: session, close: close)
            #else
            errorMessage
            #endif
        }
        .preferredColorScheme(.dark)
        #if os(tvOS)
        .onExitCommand(perform: close)
        #endif
        .onDisappear(perform: close)
        #endif
    }

    private var video: some View {
        GeometryReader { geometry in
            NativePlayer(session: session)
                #if os(macOS)
                .overlay {
                    if let image = session.subtitleImage {
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                #endif
                .onGeometryChange(for: CGSize.self) { $0.size } action: { updateSize($0) }
                .onChange(of: session.presentationSize) { _, _ in updateSize(geometry.size) }
        }
    }

    @ViewBuilder private var errorMessage: some View {
        if let failure = session.failure {
            Text(failure).font(.callout).foregroundStyle(.white).padding().background(.red.opacity(0.8))
        }
    }

    private func close() {
        Task { await model.closePlayer(session) }
    }
    private func updateSize(_ size: CGSize) {
        let source = session.presentationSize
        let aspect = source.height > 0 ? source.width / source.height : 16/9
        let width = min(size.width, size.height * aspect)
        let height = min(size.height, size.width / aspect)
        let multiplier = min(scale, 4096 / max(1,max(width,height)))
        session.outputSize = CGSize(width: width * multiplier, height: height * multiplier)
    }
}

#if os(macOS)
private struct NativePlayer: NSViewRepresentable {
    let session: PlayerSession
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = session.player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = false
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== session.player { view.player = session.player }
    }
}
#else
private struct NativePlayer: UIViewControllerRepresentable {
    let session: PlayerSession

    func makeCoordinator() -> UIImageView {
        let image = UIImageView()
        image.contentMode = .scaleAspectFit
        image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return image
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = session.player
        controller.allowsPictureInPicturePlayback = false
        #if os(iOS)
        controller.showsPlaybackControls = false
        #elseif os(tvOS)
        controller.transportBarCustomMenuItems = subtitleMenu
        controller.player?.currentItem?.externalMetadata = [
            metadata(.commonIdentifierTitle, session.title),
            metadata(.iTunesMetadataTrackSubTitle, session.episodeTitle)
        ]
        #endif
        controller.view.accessibilityIdentifier = "native-player"
        if let overlay = controller.contentOverlayView {
            context.coordinator.frame = overlay.bounds
            overlay.addSubview(context.coordinator)
        }
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== session.player { controller.player = session.player }
        context.coordinator.image = session.subtitleImage.map { UIImage(cgImage: $0) }
    }

    #if os(tvOS)
    private func metadata(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }

    private var subtitleMenu: [UIMenuElement] {
        guard !session.opened.subtitlePaths.isEmpty else { return [] }
        func action(_ index: Int?) -> UIAction {
            let label = index.map(session.subtitleLabel) ?? "Без субцітраў"
            return UIAction(title: label, state: session.subtitleIndex == index ? .on : .off) { [weak session] _ in
                session?.selectSubtitle(index)
            }
        }
        let choices = [action(nil)] + session.opened.subtitlePaths.indices.map { action($0) }
        return [UIMenu(title: "Субцітры", image: UIImage(systemName: "captions.bubble"),
                       options: .singleSelection, children: choices)]
    }
    #endif
}
#endif

#if os(iOS) || os(tvOS)
private enum PlaybackAudioSession {
    private static let worker = DispatchQueue(label: "net.anibel.audio-session")
    static func activate(_ active: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            worker.async {
                do {
                    let session = AVAudioSession.sharedInstance()
                    if active {
                        #if os(iOS)
                        try session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
                        #else
                        try session.setCategory(.playback, mode: .moviePlayback)
                        #endif
                    }
                    try session.setActive(active, options: active ? [] : .notifyOthersOnDeactivation)
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}
#endif
