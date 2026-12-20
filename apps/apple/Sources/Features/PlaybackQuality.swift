import AVFoundation

enum PlaybackQuality: Hashable, Sendable {
    case automatic
    case maximum(String, resolution: CGSize, bitRate: Double)

    var label: String {
        switch self {
        case .automatic: "Аўтаматычна"
        case .maximum(let value, _, _): "Да " + value
        }
    }

    @MainActor
    func apply(to item: AVPlayerItem) {
        switch self {
        case .automatic:
            item.preferredMaximumResolution = .zero
            item.preferredPeakBitRate = 0
        case .maximum(_, let resolution, let bitRate):
            item.preferredMaximumResolution = resolution
            item.preferredPeakBitRate = bitRate
        }
    }

    // AVFoundation discovers the renditions. The core owns quality names and order.
    @MainActor
    static func choices(for asset: AVAsset, core: CoreClient) async -> [Self] {
        guard let asset = asset as? AVURLAsset,
              let variants = try? await asset.load(.variants) else { return [] }
        let tracks = variants.compactMap { variant -> (CGSize, Double)? in
            guard let video = variant.videoAttributes else { return nil }
            return (video.presentationSize, variant.peakBitRate ?? 0)
        }
        return await choices(for: tracks, core: core)
    }

    static func choices(for tracks: [(CGSize, Double)], core: CoreClient) async -> [Self] {
        struct Response: Decodable {
            struct Choice: Decodable { let id: Int; let label: String }
            let choices: [Choice]
        }
        guard (2...1024).contains(tracks.count) else { return [] }
        let values: [JSONValue] = tracks.enumerated().compactMap { index, track in
            let (size, rate) = track
            let bitRate = UInt64(exactly: rate.rounded()) ?? 0
            guard let width = UInt32(exactly: size.width.rounded()), width <= 32768,
                  let height = UInt32(exactly: size.height.rounded()), height <= 32768,
                  (width > 0 && height > 0) || (size == .zero && bitRate > 0) else { return nil }
            return .object(["id": .integer(Int64(index + 1)), "width": .integer(Int64(width)),
                            "height": .integer(Int64(height)), "bitrate": .unsigned(bitRate)])
        }
        guard values.count > 1, let response: Response = try? await core.call(.videoQualities, ["tracks": .array(values)]) else { return [] }
        var labels = Set<String>()
        let choices = response.choices.compactMap { choice -> Self? in
            guard choice.id > 0, choice.id <= tracks.count, labels.insert(choice.label).inserted else { return nil }
            let (resolution, rate) = tracks[choice.id - 1]
            // Leave bitrate adaptation enabled for variants sharing a resolution.
            return .maximum(choice.label, resolution: resolution, bitRate: resolution == .zero ? rate : 0)
        }
        return choices.count > 1 ? [.automatic] + choices : []
    }
}
