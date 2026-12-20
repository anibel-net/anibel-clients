import AVFoundation
import UniformTypeIdentifiers

/// AVPlayer's preferredMaximumResolution is only a ceiling. Supply a multivariant
/// playlist containing the requested size and the original audio and subtitle groups.
/// AVFoundation still streams all child playlists and segments directly from the CDN.
final class FixedQualityPlaylist: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    private static let byteLimit = 512 * 1024
    private let data: Data
    private let address = URL(string: "anibel-hls://quality/\(UUID().uuidString).m3u8")!

    static func load(from url: URL, resolution: CGSize) async throws -> FixedQualityPlaylist {
        let (bytes, response) = try await URLSession.shared.bytes(for: URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let base = http.url, http.expectedContentLength <= byteLimit else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return try FixedQualityPlaylist(text, base: base, resolution: resolution)
    }

    init(_ text: String, base: URL, resolution: CGSize) throws {
        data = try Self.filter(text, base: base, resolution: resolution)
    }

    static func filter(_ text: String, base: URL, resolution: CGSize) throws -> Data {
        guard let width = Int(exactly: resolution.width.rounded()), let height = Int(exactly: resolution.height.rounded()),
              width > 0, height > 0 else { throw URLError(.badURL) }
        func absolute(_ address: String) throws -> String {
            guard let url = URL(string: address, relativeTo: base)?.absoluteURL,
                  url.scheme == "https" || (base.scheme == "http" && url.scheme == "http"),
                  url.host != nil else { throw URLError(.badURL) }
            return url.absoluteString
        }

        let size = "RESOLUTION=\(width)x\(height)"
        var lines = text.split(whereSeparator: \.isNewline).makeIterator()
        guard lines.next() == "#EXTM3U" else { throw URLError(.cannotParseResponse) }
        var result = "#EXTM3U\n"
        var matched = false
        while let line = lines.next() {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                guard let path = lines.next(), !path.hasPrefix("#") else { throw URLError(.cannotParseResponse) }
                guard line.dropFirst("#EXT-X-STREAM-INF:".count).split(separator: ",").contains(Substring(size)) else { continue }
                result += "\(line)\n\(try absolute(String(path)))\n"
                matched = true
            } else if let marker = line.range(of: "URI=\"") {
                guard let end = line[marker.upperBound...].firstIndex(of: "\"") else { throw URLError(.cannotParseResponse) }
                let path = try absolute(String(line[marker.upperBound..<end]))
                result += line[..<marker.upperBound] + path + line[end...] + "\n"
            } else if line.hasPrefix("#") {
                result += line + "\n"
            } else {
                throw URLError(.cannotParseResponse)
            }
            // A long base path is repeated for each relative URL.
            guard result.utf8.count <= byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
        }
        guard matched else { throw URLError(.resourceUnavailable) }
        return Data(result.utf8)
    }

    func makeAsset() -> AVURLAsset {
        let asset = AVURLAsset(url: address)
        asset.resourceLoader.setDelegate(self, queue: .global(qos: .userInitiated))
        return asset
    }

    func resourceLoader(_ loader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard request.request.url == address else { return false }
        if let info = request.contentInformationRequest {
            info.contentType = UTType.m3uPlaylist.identifier
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = true
        }
        if let read = request.dataRequest {
            guard let start = Int(exactly: read.currentOffset), (0...data.count).contains(start),
                  read.requestedLength >= 0 else {
                request.finishLoading(with: URLError(.badServerResponse))
                return true
            }
            let remaining = data.count - start
            let size = read.requestsAllDataToEndOfResource ? remaining : min(remaining, read.requestedLength)
            read.respond(with: data.subdata(in: start..<(start + size)))
        }
        request.finishLoading()
        return true
    }
}
