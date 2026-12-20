import AVFoundation
import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// AVKit stays connected and continues to handle transport and audio. Show the
/// enhanced layer only after we receive a frame for the current item.
@MainActor
final class EnhancedVideo {
    var mode: UpscaleMode { filter.mode }
    private let filter: Anime4K
    private let cache: CVMetalTextureCache
    private weak var session: PlayerSession?
    private let layer = CAMetalLayer()
    private var link: CADisplayLink?
    private weak var item: AVPlayerItem?
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true
    ])
    private var inFlight = 0
    private var lateFrames = 0
    private var lastTime: Double?
    private var missingSince: CFTimeInterval?

    init(_ filter: Anime4K, session: PlayerSession) throws {
        self.filter = filter
        self.session = session
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, filter.device, nil, &cache) == kCVReturnSuccess,
              let cache else { throw Anime4K.Failure.unavailable }
        self.cache = cache
        layer.device = filter.device
        layer.maximumDrawableCount = 2
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = false
        layer.isHidden = true
        layer.isOpaque = true
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "contents": NSNull()]
    }

    #if os(macOS)
    func attach(to view: NSView) {
        view.wantsLayer = true
        guard let parent = view.layer, layer.superlayer !== parent else { return }
        start(parent, view.displayLink(target: self, selector: #selector(update(_:))))
    }
    #else
    func attach(to view: UIView) {
        guard layer.superlayer !== view.layer else { return }
        start(view.layer, CADisplayLink(target: self, selector: #selector(update(_:))))
    }
    #endif

    private func start(_ parent: CALayer, _ displayLink: CADisplayLink) {
        link?.invalidate()
        parent.insertSublayer(layer, at: 0)
        link = displayLink
        displayLink.add(to: .main, forMode: .common)
    }

    func detachItem() {
        item?.remove(output)
        item = nil
        lastTime = nil
        lateFrames = 0
        missingSince = nil
        layer.isHidden = true
    }

    func stop() {
        link?.invalidate()
        link = nil
        detachItem()
        layer.removeFromSuperlayer()
    }

    @objc private func update(_ link: CADisplayLink) {
        guard let session, let parent = layer.superlayer else { stop(); return }
        guard !session.player.isExternalPlaybackActive else { session.setUpscale(.off); return }
        guard let current = session.player.currentItem else { detachItem(); return }
        if item !== current {
            detachItem()
            current.add(output)
            item = current
        }
        let rate: Float = session.player.rate == 0 ? 10 : 60
        if link.preferredFrameRateRange.preferred != rate {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, rate), maximum: rate, preferred: rate)
        }
        let bounds = AVMakeRect(aspectRatio: session.presentationSize, insideRect: parent.bounds)
        if layer.frame != bounds { layer.frame = bounds }
        guard current.status == .readyToPlay, !bounds.isEmpty else { return }
        let time = session.player.rate == 0 ? current.currentTime() : output.itemTime(forHostTime: link.targetTimestamp)
        guard time.isNumeric else { return }
        // Never hold an old picture over a seek or a missing output.
        if let lastTime, abs(time.seconds - lastTime) > 0.5 { layer.isHidden = true }
        // Avoid blocking the main thread on an occupied drawable. A sustained
        // backlog is more important than a single slow frame during warm-up.
        if inFlight >= 2 {
            if output.hasNewPixelBuffer(forItemTime: time) {
                lateFrames += 1
                if lateFrames >= 8 { session.upscaleFailed(self) }
            }
            return
        }
        guard output.hasNewPixelBuffer(forItemTime: time),
              let pixel = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else {
            guard session.player.timeControlStatus == .playing else { missingSince = nil; return }
            if let missingSince {
                if link.timestamp - missingSince > 2 { session.upscaleFailed(self) }
            } else { missingSince = link.timestamp }
            return
        }
        missingSince = nil
        do {
            try show(pixel)
            if inFlight == 1 { lateFrames = 0 }
            lastTime = time.seconds
        } catch {
            session.upscaleFailed(self)
        }
    }

    // Core Video requires the wrapper to live until Metal finishes reading.
    private final class Frame: @unchecked Sendable {
        let texture: CVMetalTexture
        init(_ texture: CVMetalTexture) { self.texture = texture }
    }

    private func show(_ pixel: CVPixelBuffer) throws {
        let width = CVPixelBufferGetWidth(pixel), height = CVPixelBufferGetHeight(pixel)
        let transfer = CVBufferCopyAttachment(pixel, kCVImageBufferTransferFunctionKey, nil) as? String
        guard filter.accepts(width: width, height: height),
              transfer != kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String,
              transfer != kCVImageBufferTransferFunction_ITU_R_2100_HLG as String else {
            throw Anime4K.Failure.frame
        }
        var wrapped: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixel, nil, .bgra8Unorm,
                                                        width, height, 0, &wrapped) == kCVReturnSuccess,
              let wrapped, let source = CVMetalTextureGetTexture(wrapped) else { throw Anime4K.Failure.frame }
        let size = CGSize(width: width * filter.scale, height: height * filter.scale)
        if layer.drawableSize != size { layer.drawableSize = size }
        guard let drawable = layer.nextDrawable() else { throw Anime4K.Failure.frame }
        let command = try filter.encode(source: source, target: drawable.texture)
        command.present(drawable)
        inFlight += 1
        command.addCompletedHandler { [weak self, frame = Frame(wrapped)] buffer in
            withExtendedLifetime(frame) {}
            let failed = buffer.status == .error
            Task { @MainActor in
                guard let self else { return }
                self.inFlight -= 1
                if failed { self.session?.upscaleFailed(self) }
            }
        }
        command.commit()
        layer.isHidden = false
    }
}
