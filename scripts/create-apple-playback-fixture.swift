import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let directory = root.appendingPathComponent("artifacts/apple/fixtures", isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

final class Segments: NSObject, AVAssetWriterDelegate {
    let height: Int
    var count = 0

    init(height: Int) { self.height = height }

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType) {
        let name = segmentType == .initialization ? "\(height)-init.mp4" : "\(height)-\(count).m4s"
        if segmentType == .separable { count += 1 }
        do { try data.write(to: directory.appendingPathComponent(name)) }
        catch { fatalError("Cannot save \(name): \(error)") }
    }
}

func encode(width: Int, height: Int) async throws {
    let writer = AVAssetWriter(contentType: .mpeg4Movie)
    let segments = Segments(height: height)
    writer.delegate = segments
    writer.outputFileTypeProfile = .mpeg4AppleHLS
    writer.preferredOutputSegmentInterval = CMTime(value: 2, timescale: 1)
    writer.initialSegmentStartTime = .zero
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 48, AVVideoAllowFrameReorderingKey: false]
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error! }
    writer.startSession(atSourceTime: .zero)
    let deadline = Date().addingTimeInterval(60)
    for frame in 0..<240 {
        while !input.isReadyForMoreMediaData {
            guard Date() < deadline else { fatalError("Fixture encoder timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
        var buffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { fatalError("No pixel buffer") }
        CVPixelBufferLockBaseAddress(buffer, [])
        let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let p = y * stride + x * 4
                bytes[p] = UInt8((x + frame) % 256)
                bytes[p+1] = UInt8(y % 256)
                bytes[p+2] = 140
                bytes[p+3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        if frame == 48 && height == 360 {
            let output = directory.appendingPathComponent("episode-preview.png")
            try CIContext().writePNGRepresentation(of: CIImage(cvPixelBuffer: buffer), to: output,
                                                    format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 24)) else {
            throw writer.error!
        }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 10, timescale: 1))
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error! }
    guard segments.count == 5 else { fatalError("Expected five HLS segments") }
}

try await encode(width: 640, height: 360)
try await encode(width: 320, height: 180)
print(directory.path)
