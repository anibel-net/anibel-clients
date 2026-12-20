import Foundation
import CoreGraphics
import Libass

// All libass access stays on one worker. Images own a copy of their pixels.
final class ASSRenderer: @unchecked Sendable {
    enum Frame: Sendable { case unchanged, updated(CGImage?) }
    private final class Storage: @unchecked Sendable {
        var library: OpaquePointer?
        var renderer: OpaquePointer?
        var track: UnsafeMutablePointer<ASS_Track>?
        deinit {
            if let track { ass_free_track(track) }
            if let renderer { ass_renderer_done(renderer) }
            if let library { ass_library_done(library) }
        }
    }
    private let storage = Storage()
    private let worker = DispatchQueue(label: "net.anibel.subtitles", qos: .userInitiated)

    func load(path: String?, fonts: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            worker.async { [storage] in
                if let track = storage.track { ass_free_track(track); storage.track = nil }
                guard let path else { continuation.resume(); return }
                if storage.library == nil { storage.library = ass_library_init() }
                guard let library = storage.library else { continuation.resume(throwing: Self.failure()); return }
                fonts.withCString { ass_set_fonts_dir(library, $0) }
                if storage.renderer == nil { storage.renderer = ass_renderer_init(library) }
                guard let renderer = storage.renderer else { continuation.resume(throwing: Self.failure()); return }
                "sans-serif".withCString { ass_set_fonts(renderer, nil, $0, Int32(ASS_FONTPROVIDER_AUTODETECT.rawValue), nil, 1) }
                ass_set_cache_limits(renderer, 1000, 32)
                storage.track = path.withCString { ass_read_file(library, $0, nil) }
                guard storage.track != nil else { continuation.resume(throwing: Self.failure()); return }
                continuation.resume()
            }
        }
    }

    func frame(time: Double, size: CGSize) async -> Frame {
        guard time.isFinite, time >= 0, time < Double(Int64.max) / 1000,
              size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1,
              size.width <= 4096, size.height <= 4096 else { return .updated(nil) }
        let width = Int(size.width), height = Int(size.height)
        guard width * height <= 8_388_608 else { return .updated(nil) }
        return await withCheckedContinuation { continuation in
            worker.async { [storage] in
                guard let renderer = storage.renderer, let track = storage.track else { continuation.resume(returning: .updated(nil)); return }
                ass_set_frame_size(renderer, Int32(width), Int32(height))
                ass_set_storage_size(renderer, Int32(width), Int32(height))
                var changed: Int32 = 0
                let first = ass_render_frame(renderer, track, Int64(time * 1000), &changed)
                guard changed != 0 else { continuation.resume(returning: .unchanged); return }
                guard first != nil else { continuation.resume(returning: .updated(nil)); return }
                var pixels = [UInt8](repeating: 0, count: width * height * 4)
                var current = first
                while let image = current {
                    let node = image.pointee
                    if let bitmap = node.bitmap, node.w > 0, node.h > 0, node.stride >= node.w {
                        let opacity = Int(255 - (node.color & 255))
                        let red = Int((node.color >> 24) & 255)
                        let green = Int((node.color >> 16) & 255)
                        let blue = Int((node.color >> 8) & 255)
                        let x0 = max(0, Int(node.dst_x)), y0 = max(0, Int(node.dst_y))
                        let x1 = min(width, Int(node.dst_x) + Int(node.w)), y1 = min(height, Int(node.dst_y) + Int(node.h))
                        if x0 < x1 && y0 < y1 {
                            for y in y0..<y1 {
                                for x in x0..<x1 {
                                    let mask = Int(bitmap[(y - Int(node.dst_y)) * Int(node.stride) + x - Int(node.dst_x)])
                                    let alpha = mask * opacity / 255
                                    let inverse = 255 - alpha
                                    let output = (y * width + x) * 4
                                    pixels[output] = UInt8((red * alpha + Int(pixels[output]) * inverse) / 255)
                                    pixels[output + 1] = UInt8((green * alpha + Int(pixels[output + 1]) * inverse) / 255)
                                    pixels[output + 2] = UInt8((blue * alpha + Int(pixels[output + 2]) * inverse) / 255)
                                    pixels[output + 3] = UInt8(alpha + Int(pixels[output + 3]) * inverse / 255)
                                }
                            }
                        }
                    }
                    current = node.next
                }
                let provider = CGDataProvider(data: Data(pixels) as CFData)
                let result = provider.flatMap { CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) }
                continuation.resume(returning: .updated(result))
            }
        }
    }
    private static func failure() -> CoreFailure { CoreFailure(code: "subtitles", message: "Subtitle renderer failed") }
}
