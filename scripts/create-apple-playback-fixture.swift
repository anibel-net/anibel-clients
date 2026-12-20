import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let directory = root.appendingPathComponent("artifacts/apple/fixtures", isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let output = directory.appendingPathComponent("video.mp4")
try? FileManager.default.removeItem(at: output)
let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:640, AVVideoHeightKey:360])
input.expectsMediaDataInRealTime = false
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String:640, kCVPixelBufferHeightKey as String:360])
writer.add(input)
guard writer.startWriting() else { throw writer.error! }
writer.startSession(atSourceTime: .zero)
let deadline = Date().addingTimeInterval(60)
for frame in 0..<240 {
    while !input.isReadyForMoreMediaData {
        guard Date() < deadline else { fatalError("Fixture encoder timed out") }
        Thread.sleep(forTimeInterval: 0.005)
    }
    var buffer: CVPixelBuffer?
    guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { fatalError("No pixel buffer") }
    CVPixelBufferLockBaseAddress(buffer, [])
    let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<360 {
        for x in 0..<640 {
            let p = y * stride + x * 4
            bytes[p] = UInt8((x + frame) % 256)
            bytes[p+1] = UInt8(y % 256)
            bytes[p+2] = 140
            bytes[p+3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    guard adaptor.append(buffer, withPresentationTime: CMTime(value:Int64(frame),timescale:24)) else { throw writer.error! }
}
input.markAsFinished()
await writer.finishWriting()
guard writer.status == .completed else { throw writer.error! }
let imageSource = AVAssetImageGenerator(asset: AVURLAsset(url: output))
let (image, _) = try await imageSource.image(at: CMTime(seconds: 2, preferredTimescale: 600))
let imageOutput = directory.appendingPathComponent("episode-preview.png")
guard let destination = CGImageDestinationCreateWithURL(imageOutput as CFURL, UTType.png.identifier as CFString, 1, nil) else { fatalError("No image destination") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Could not save preview") }
print(output.path)
