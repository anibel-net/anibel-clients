import SwiftUI
import AVKit

enum PlayerDestination: Identifiable {
    case video(PlayerSession)
    case drive(DrivePreview)

    var id: UInt64 {
        switch self {
        case .video(let session): session.id
        case .drive(let preview): preview.id
        }
    }
}

@MainActor @Observable
final class PlayerSession: Identifiable {
    enum Phase { case opening, playing, ended, closed }
    private enum Report: String { case ready, position, ended, close }
    // The window and AVPlayer remain stable while each episode gets a
    // separate core session, asset, track selection and report sequence.
    nonisolated let id: UInt64
    let title: String
    private let mediaId: String
    let player: AVPlayer
    private var current: Source
    var opened: PlaybackOpen { current.opened }
    var episodeTitle: String { current.episode.title ?? current.episode.name }
    private(set) var phase = Phase.opening
    private(set) var failure: String?
    private(set) var subtitleImage: CGImage?
    enum Subtitle: Hashable { case off, external(Int), embedded(Int) }
    private(set) var subtitle = Subtitle.off
    private var embeddedGroup: AVMediaSelectionGroup?
    private(set) var qualities: [PlaybackQuality] = []
    private(set) var quality = PlaybackQuality.automatic
    private(set) var upscale = Upscale.off
    var subtitleOptions: [Subtitle] {
        [.off] + opened.subtitlePaths.indices.map(Subtitle.external)
            + (embeddedGroup?.options.indices.map(Subtitle.embedded) ?? [])
    }
    private(set) var audioGroup: AVMediaSelectionGroup?
    var outputSize = CGSize(width: 1280, height: 720)
    private(set) var presentationSize = CGSize(width: 16, height: 9)
    private let core: CoreClient
    private var advanceTask: Task<Void, Never>?
    // The resource loader holds its delegate weakly.
    private var playlist: FixedQualityPlaylist?
    private var qualityTask: Task<Void, Never>?
    private let subtitles = ASSRenderer()
    private var sequence: UInt64 = 0
    private var timeObserver: Any?
    private var positionObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var selectionObserver: NSObjectProtocol?
    private var renderTask: Task<Void, Never>?
    private var reportTask: Task<Void, Never>?
    private var subtitleTask: Task<Void, Never>?

    private struct Source {
        let episode: Episode
        let opened: PlaybackOpen
        let asset: AVURLAsset

        init(_ episode: Episode, _ opened: PlaybackOpen) throws {
            guard opened.intent.kind == .native, let address = opened.intent.videoSrc,
                  let url = address.hasPrefix("/") ? URL(fileURLWithPath: address) : URL(string: address),
                  ["https", "http", "file"].contains(url.scheme ?? ""), opened.intent.audioSrc == nil else {
                throw CoreFailure(code: "unsupported", message: "This source is not supported by the Apple player")
            }
            self.episode = episode
            self.opened = opened
            asset = AVURLAsset(url: url)
        }
    }

    private init(core: CoreClient, source: Source, mediaId: String, title: String) {
        self.core = core
        self.id = source.opened.sessionId
        self.mediaId = mediaId
        self.current = source
        self.title = title
        self.player = AVPlayer()
        #if !os(iOS)
        self.player.allowsExternalPlayback = false
        #endif
    }

    private static func resolve(_ episode: Episode, core: CoreClient) async throws -> PlaybackOpen {
        guard let address = episode.url else { throw CoreFailure(code: "not_found", message: "No source") }
        return try await core.call(.playbackOpen, ["url": .string(address), "episodeId": .string(episode.id), "episodeType": .string(episode.type ?? "sub"), "preferDash": .bool(false)])
    }

    static func open(core: CoreClient, episode: Episode, mediaId: String, title: String, preferredHeight: CGFloat? = nil) async throws -> PlayerDestination {
        let opened = try await resolve(episode, core: core)
        if opened.intent.kind == .embed, let url = DrivePreview.url(for: opened.intent.pageUrl) {
            await release(opened, core: core)
            try Task.checkCancellation()
            return .drive(DrivePreview(id: opened.sessionId, title: title + " · " + episode.name, url: url))
        }
        var allocated: PlayerSession?
        do {
            try Task.checkCancellation()
            let session = try PlayerSession(core: core, source: Source(episode, opened), mediaId: mediaId, title: title)
            allocated = session
            #if os(iOS) || os(tvOS)
            try await PlaybackAudioSession.activate(true)
            #endif
            try await session.prepare(preferredHeight: preferredHeight)
            session.observeTime()
            session.player.play()
            return .video(session)
        } catch {
            if let allocated { await allocated.close() }
            else { await release(opened, core: core) }
            throw error
        }
    }

    private static func release(_ opened: PlaybackOpen, core: CoreClient) async {
        // The release must reach the core even when navigation cancelled the opener.
        await Task {
            let _: PlaybackAction? = try? await core.call(.playbackReport, [
                "sessionId": .unsigned(opened.sessionId), "sequence": .unsigned(1), "event": .string("close"),
                "position": .number(0), "duration": .number(0)
            ])
        }.value
    }

    private func prepare(preferredHeight: CGFloat?) async throws {
        qualities = await PlaybackQuality.choices(for: current.asset, core: core)
        try Task.checkCancellation()
        if let preferredHeight, !usesAirPlay, let choice = qualities.first(where: { $0.height == preferredHeight }) {
            do { try await install(choice) }
            catch {
                try Task.checkCancellation()
                try await install(.automatic)
            }
        } else {
            try await install(.automatic)
        }
        guard let item = player.currentItem else { throw CancellationError() }
        let audible = audioGroup
        let options = audible?.options ?? []
        let audio = options.enumerated().map { index, option in
            JSONValue.object(["id": .integer(Int64(index + 1)), "lang": .string(option.extendedLanguageTag ?? ""), "title": .string(option.displayName)])
        }
        let external = opened.subtitlePaths.enumerated().map { index, path in
            JSONValue.object(["id": .integer(Int64(index + 1)), "fileName": .string(URL(fileURLWithPath: path).lastPathComponent), "title": .string(opened.intent.subtitles.indices.contains(index) ? opened.intent.subtitles[index].label ?? "" : "")])
        }
        let selection: TrackSelection = try await core.call(.selectTracks, ["audio": .array(audio), "subtitles": .array(external), "preferDub": .bool(opened.preferDub)])
        if let id = selection.audio, id > 0, id <= options.count, let audible { item.select(options[id - 1], in: audible) }
        if let group = embeddedGroup {
            if !external.isEmpty {
                item.select(nil, in: group)
            } else if let current = item.currentMediaSelection.selectedMediaOption(in: group),
                      let index = group.options.firstIndex(of: current) {
                subtitle = .embedded(index)
            }
        }
        if let id = selection.subtitle, id > 0, id <= opened.subtitlePaths.count {
            subtitle = .external(id - 1)
            try await subtitles.load(path: opened.subtitlePaths[id - 1], fonts: opened.configDirectory + "/fonts")
        }
        try Task.checkCancellation()
        let episode = current.episode
        let _: CoreStatus = try await core.call(.rememberEpisode, [
            "mediaId": .string(mediaId), "episodeId": .string(episode.id),
            "episodeType": .string(episode.type ?? "sub")
        ])
        try Task.checkCancellation()
    }

    private func observeTime() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1.0 / 24, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        positionObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .playing, self.reportTask == nil else { return }
                self.report(.position)
            }
        }
    }

    private func observeEnd(of item: AVPlayerItem) {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let selectionObserver { NotificationCenter.default.removeObserver(selectionObserver) }
        // The tvOS remote can also select an embedded track in AVKit.
        selectionObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item, self.phase != .closed,
                      let group = self.embeddedGroup else { return }
                if let option = item.currentMediaSelection.selectedMediaOption(in: group),
                   let index = group.options.firstIndex(of: option) {
                    self.selectSubtitle(.embedded(index))
                } else if case .embedded = self.subtitle {
                    self.selectSubtitle(.off)
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.phase == .playing, self.player.currentItem === item else { return }
                self.phase = .ended
                self.report(.ended)
                self.advanceTask = Task { [weak self] in await self?.advance() }
            }
        }
    }

    private func advance() async {
        do {
            let next: ContinueEpisode = try await core.call(.continueEpisode, [
                "mediaId": .string(mediaId), "afterEpisodeId": .string(current.episode.id)
            ])
            guard let episode = next.episode, phase == .ended, !Task.isCancelled else { return }
            let pending = try await Self.resolve(episode, core: core)
            let replacement: Source
            do {
                replacement = try Source(episode, pending)
                qualityTask?.cancel()
                subtitleTask?.cancel()
                await qualityTask?.value
                await subtitleTask?.value
                await renderTask?.value
                try Task.checkCancellation()
                guard phase == .ended, player.rate == 0 else { throw CancellationError() }
            } catch {
                await Self.release(pending, core: core)
                throw error
            }

            let height = quality.height
            report(.close)
            phase = .opening
            enhancedVideo?.detachItem()
            player.replaceCurrentItem(with: nil)
            current = replacement
            sequence = 0
            playlist = nil
            audioGroup = nil
            embeddedGroup = nil
            subtitleTask = nil
            subtitle = .off
            subtitleImage = nil
            try await prepare(preferredHeight: height)
            if !canUpscale { setUpscale(.off) }
            player.play()
        } catch {
            guard phase != .closed, !Task.isCancelled, !(error is CancellationError) else { return }
            failure = "Не ўдалося адкрыць наступную серыю."
        }
    }

    private func tick() {
        guard phase != .closed else { return }
        if player.currentItem?.status == .failed {
            failure = "Не ўдалося адкрыць відэа. Магчыма, фармат не падтрымліваецца."
            return
        }
        if let size = player.currentItem?.presentationSize, size != presentationSize,
           size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite {
            presentationSize = size
        }
        // AVKit can also replay directly from the tvOS transport controls.
        if phase == .ended, player.rate != 0 {
            advanceTask?.cancel()
            phase = .playing
        }
        if phase == .opening, player.currentItem?.status == .readyToPlay {
            phase = .playing
            report(.ready)
        }
        guard phase == .playing else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds >= 0 else { return }
        guard case .external = subtitle, renderTask == nil, subtitleTask == nil else { return }
        let size = outputSize
        renderTask = Task { [weak self] in
            guard let self else { return }
            let current = self.subtitle
            let frame = await subtitles.frame(time: seconds, size: size)
            if phase != .closed, subtitleTask == nil, subtitle == current, case .updated(let image) = frame { subtitleImage = image }
            renderTask = nil
        }
    }

    var usesAirPlay: Bool {
        #if os(iOS)
        player.isExternalPlaybackActive || AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
        #else
        false
        #endif
    }

    enum Upscale {
        case off, preparing(UpscaleMode, Task<Void, Never>), active(EnhancedVideo), unavailable
    }

    var enhancedVideo: EnhancedVideo? {
        if case .active(let video) = upscale { return video }
        return nil
    }

    var upscaleMode: UpscaleMode {
        switch upscale {
        case .preparing(let mode, _): mode
        case .active(let video): video.mode
        case .off, .unavailable: .off
        }
    }

    var upscaleEnabled: Bool { upscaleMode != .off }

    var canUpscale: Bool {
        guard !usesAirPlay, phase != .closed else { return false }
        // AVKit renders embedded subtitles in the original video layer.
        if case .embedded = subtitle { return false }
        return true
    }

    var upscaleLabel: String {
        if case .unavailable = upscale { return "Anime4K · Недаступна" }
        if usesAirPlay { return "Anime4K · Без AirPlay" }
        if case .embedded = subtitle { return "Anime4K · Без убудаваных субцітраў" }
        return "Anime4K"
    }

    func setUpscale(_ mode: UpscaleMode) {
        guard mode != upscaleMode, mode == .off || canUpscale else { return }
        if case .preparing(_, let task) = upscale { task.cancel() }
        enhancedVideo?.stop()
        guard mode != .off else { upscale = .off; return }
        upscale = .preparing(mode, Task { [weak self, core] in
            do {
                let filter = try await Anime4K.load(core: core, mode: mode)
                guard !Task.isCancelled, let self else { return }
                guard canUpscale else { upscale = .off; return }
                upscale = .active(try EnhancedVideo(filter, session: self))
            } catch {
                if !Task.isCancelled { self?.upscale = .unavailable }
            }
        })
    }

    func upscaleFailed(_ video: EnhancedVideo) {
        guard video === enhancedVideo else { return }
        if video.mode != .anime4k, canUpscale {
            setUpscale(.anime4k)
        } else {
            video.stop()
            upscale = .unavailable
        }
    }

    func selectQuality(_ option: PlaybackQuality) {
        guard phase != .closed, qualities.contains(option) else { return }
        qualityTask?.cancel()
        guard option != quality else { qualityTask = nil; return }
        qualityTask = Task {
            do { try await install(option) }
            catch {
                guard !Task.isCancelled else { return }
                failure = "Не ўдалося змяніць якасць відэа."
            }
            if !Task.isCancelled { qualityTask = nil }
        }
    }

    // Load the new tracks while the current item keeps playing. Switch only
    // when the replacement is usable, without opening a second core session.
    private func install(_ choice: PlaybackQuality) async throws {
        let loader: FixedQualityPlaylist?
        if case .fixed(_, let resolution) = choice {
            loader = try await FixedQualityPlaylist.load(from: current.asset.url, resolution: resolution)
        } else {
            loader = nil
        }
        let asset = loader?.makeAsset() ?? current.asset
        let audible = try await asset.loadMediaSelectionGroup(for: .audible)
        let legible = try await asset.loadMediaSelectionGroup(for: .legible)
        try Task.checkCancellation()
        guard phase != .closed, loader == nil || !usesAirPlay else { throw CancellationError() }
        let item = AVPlayerItem(asset: asset)
        if case .bitRateLimit(_, let limit) = choice { item.preferredPeakBitRate = limit }

        let rate = player.rate
        if let current = player.currentItem {
            for (old, new) in [(audioGroup, audible), (embeddedGroup, legible)] {
                guard let old, let new else { continue }
                let selected = current.currentMediaSelection.selectedMediaOption(in: old)
                let replacement = selected.flatMap { new.mediaSelectionOption(withPropertyList: $0.propertyList()) }
                if selected != nil && replacement == nil { throw URLError(.resourceUnavailable) }
                item.select(replacement, in: new)
            }
            #if os(tvOS)
            item.externalMetadata = current.externalMetadata
            #endif
            let position = current.currentTime()
            if position.isNumeric, position.seconds > 0 {
                item.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
            }
        }
        playlist = loader
        audioGroup = audible
        embeddedGroup = legible
        observeEnd(of: item)
        enhancedVideo?.detachItem()
        player.replaceCurrentItem(with: item)
        if rate != 0 { player.rate = rate }
        quality = choice
        failure = nil
    }

    func selectSubtitle(_ option: Subtitle) {
        guard phase != .closed, subtitle != option else { return }
        let path: String?
        let embedded: AVMediaSelectionOption?
        switch option {
        case .off:
            path = nil
            embedded = nil
        case .external(let index):
            guard opened.subtitlePaths.indices.contains(index) else { return }
            path = opened.subtitlePaths[index]
            embedded = nil
        case .embedded(let index):
            guard let embeddedGroup, embeddedGroup.options.indices.contains(index) else { return }
            path = nil
            embedded = embeddedGroup.options[index]
        }
        if let embeddedGroup { player.currentItem?.select(embedded, in: embeddedGroup) }
        let previous = subtitleTask
        previous?.cancel()
        subtitle = option
        if !canUpscale { setUpscale(.off) }
        subtitleImage = nil
        subtitleTask = Task {
            await previous?.value
            await renderTask?.value
            guard !Task.isCancelled else { return }
            do {
                try await subtitles.load(path: path, fonts: opened.configDirectory + "/fonts")
            } catch {
                guard !Task.isCancelled else { return }
                subtitle = .off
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
        if phase == .ended {
            advanceTask?.cancel()
            phase = .playing
        }
        player.seek(to: CMTime(seconds: min(duration, max(0, seconds)), preferredTimescale: 600))
    }

    func togglePlayback() {
        guard phase != .closed else { return }
        if player.timeControlStatus == .paused {
            if phase == .ended { seek(to: 0) }
            player.play()
        } else { player.pause() }
    }

    func subtitleLabel(_ option: Subtitle) -> String {
        switch option {
        case .off: return "Без субцітраў"
        case .external(let index):
            if opened.intent.subtitles.indices.contains(index), let label = opened.intent.subtitles[index].label,
               !label.isEmpty, !["sub", "subs", "subtitle", "subtitles"].contains(label.lowercased()),
               UUID(uuidString: label) == nil { return label }
            let name = AnibelApp.displayName
            guard opened.subtitlePaths.count > 1, opened.subtitlePaths.indices.contains(index) else { return name }
            return "\(name) \(index + 1)"
        case .embedded(let index):
            guard let embeddedGroup, embeddedGroup.options.indices.contains(index) else { return "Субцітры" }
            return embeddedGroup.options[index].displayName
        }
    }

    private func report(_ event: Report) {
        let (next, overflow) = sequence.addingReportingOverflow(1)
        guard !overflow else { failure = "Дасягнуты ліміт прагляду."; return }
        sequence = next
        let position = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds ?? 0
        let sessionId = opened.sessionId
        let args: [String: JSONValue] = ["sessionId": .unsigned(sessionId), "sequence": .unsigned(next), "event": .string(event.rawValue), "position": .number(position.isFinite ? max(0,position) : 0), "duration": .number(duration.isFinite ? max(0,duration) : 0)]
        let previous = reportTask
        reportTask = Task { [weak self, core] in
            await previous?.value
            do {
                let action: PlaybackAction = try await core.call(.playbackReport, args)
                if self?.opened.sessionId == sessionId, event == .ready, let target = action.seekTo, target.isFinite, self?.phase == .playing {
                    await self?.player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
                }
            } catch { self?.failure = "Не ўдалося захаваць пазіцыю прагляду." }
            if self?.opened.sessionId == sessionId, self?.sequence == next { self?.reportTask = nil }
        }
    }

    func close() async {
        guard phase != .closed else { return }
        phase = .closed
        advanceTask?.cancel()
        setUpscale(.off)
        player.pause()
        await advanceTask?.value
        advanceTask = nil
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        if let positionObserver { player.removeTimeObserver(positionObserver); self.positionObserver = nil }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        if let selectionObserver { NotificationCenter.default.removeObserver(selectionObserver); self.selectionObserver = nil }
        qualityTask?.cancel()
        subtitleTask?.cancel()
        await qualityTask?.value
        await subtitleTask?.value
        await renderTask?.value
        subtitleImage = nil
        report(.close)
        await reportTask?.value
        player.replaceCurrentItem(with: nil)
        playlist = nil
        #if os(iOS) || os(tvOS)
        try? await PlaybackAudioSession.activate(false)
        #endif
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "0:00" }
        let value = Int(seconds)
        let seconds = String(format: "%02d", value % 60)
        if value >= 3600 { return String(value / 3600) + ":" + String(format: "%02d", (value / 60) % 60) + ":" + seconds }
        return String(value / 60) + ":" + seconds
    }

    func updateOutputSize(_ size: CGSize, scale: CGFloat) {
        let source = presentationSize
        let aspect = source.height > 0 ? source.width / source.height : 16/9
        let width = min(size.width, size.height * aspect)
        let height = min(size.height, size.width / aspect)
        let multiplier = min(scale, 4096 / max(1,max(width,height)))
        outputSize = CGSize(width: width * multiplier, height: height * multiplier)
    }
}

#if !os(macOS)
struct PlayerScreen: View {
    let session: PlayerSession
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var scale
    var body: some View {
        ZStack {
            video.background(.black).ignoresSafeArea()
            #if os(iOS)
            PlayerControls(session: session, close: close)
                .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
                    if session.usesAirPlay {
                        session.setUpscale(.off)
                        session.selectQuality(.automatic)
                    }
                }
            #else
            errorMessage
            #endif
        }
        .preferredColorScheme(.dark)
        #if os(tvOS)
        .onExitCommand(perform: close)
        #endif
        .onDisappear(perform: close)
    }

    private var video: some View {
        GeometryReader { geometry in
            NativePlayer(session: session)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { session.updateOutputSize($0, scale: scale) }
                .onChange(of: session.presentationSize) { _, _ in session.updateOutputSize(geometry.size, scale: scale) }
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
}

private struct NativePlayer: UIViewControllerRepresentable {
    let session: PlayerSession

    @MainActor final class Coordinator {
        let subtitle = UIImageView()
        #if os(tvOS)
        let menus = TVPlayerMenus()
        #endif
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = session.player
        controller.allowsPictureInPicturePlayback = false
        #if os(iOS)
        controller.showsPlaybackControls = false
        #elseif os(tvOS)
        context.coordinator.menus.update(controller, session: session)
        #endif
        controller.view.accessibilityIdentifier = "native-player"
        if let overlay = controller.contentOverlayView {
            let image = context.coordinator.subtitle
            image.contentMode = .scaleAspectFit
            image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            image.frame = overlay.bounds
            overlay.addSubview(image)
        }
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== session.player { controller.player = session.player }
        #if os(tvOS)
        context.coordinator.menus.update(controller, session: session)
        #endif
        context.coordinator.subtitle.image = session.subtitleImage.map { UIImage(cgImage: $0) }
        if let overlay = controller.contentOverlayView { session.enhancedVideo?.attach(to: overlay) }
    }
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
