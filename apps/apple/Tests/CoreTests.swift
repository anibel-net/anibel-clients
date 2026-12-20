import XCTest
import AVFoundation
import CAnibelCore
@testable import Anibel

final class CoreTests: XCTestCase, @unchecked Sendable {
    func testCommandsMatchSharedContract() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../crates/anibel-core/tests/fixtures/commands.json").standardizedFileURL
        let expected = try JSONDecoder().decode([String].self, from: Data(contentsOf: source))
        XCTAssertEqual(Set(expected), Set(CoreCommand.allCases.map(\.rawValue)))
    }

    func testCancelledReservationCanBeReused() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = String(decoding: try JSONEncoder().encode(["dataDir":directory.path]), as: UTF8.self)
        let handle = config.withCString { anibel_core_init($0) }
        XCTAssertGreaterThan(handle, 0)
        defer { anibel_core_shutdown(handle) }
        XCTAssertEqual(anibel_core_request_begin(handle, 123), 1)
        anibel_core_cancel(handle, 123)
        let request = "{\"id\":123,\"op\":\"health\",\"args\":{}}"
        let pointer = try XCTUnwrap(request.withCString { anibel_core_call(handle,$0) })
        defer { anibel_core_free(pointer) }
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes:pointer,count:strlen(pointer))) as? [String:Any])
        XCTAssertEqual(response["ok"] as? Bool, false)
        XCTAssertEqual((response["error"] as? [String:Any])?["code"] as? String, "cancelled")
        XCTAssertEqual(anibel_core_request_begin(handle,123),1)
        let next = try XCTUnwrap(request.withCString { anibel_core_call(handle,$0) })
        defer { anibel_core_free(next) }
        let succeeded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes:next,count:strlen(next))) as? [String:Any])
        XCTAssertEqual(succeeded["ok"] as? Bool,true)
    }

    func testClientRequestsAndConcurrentClose() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory: directory)
        let capabilities: CoreCapabilities = try await core.call(.capabilities)
        XCTAssertEqual(capabilities.protocolVersion,2)
        XCTAssertEqual(capabilities.downloadFormats, ["source", "mkv"])
        let tasks = (0..<32).map { _ in Task { try await core.call(.health, as: CoreStatus.self) } }
        for task in tasks { let result = try await task.value; XCTAssertEqual(result.status,"ok") }
        async let first: Void = core.close()
        async let second: Void = core.close()
        _ = await (first, second)
        do { let _: CoreStatus = try await core.call(.health); XCTFail("Closed core accepted work") }
        catch let error as CoreFailure { XCTAssertEqual(error.code,"closed") }
    }

    func testUnsignedWireNumbersRetainPrecision() throws {
        let bytes = try JSONEncoder().encode(JSONValue.unsigned(UInt64.max))
        XCTAssertEqual(String(decoding: bytes,as:UTF8.self),"18446744073709551615")
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self,from:bytes),.unsigned(UInt64.max))
    }

    func testCatalogFiltersAndTitleMarksUseCoreCommands() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory: directory, baseURL: "http://127.0.0.1:8774/graphql")
        do {
            let options: CatalogFilters = try await core.call(.filters, ["mediaType": .string("anime")])
            XCTAssertEqual(CatalogFilter.year.options(options, kind: .anime), ["2026", "2025"])
            XCTAssertEqual(CatalogFilter.studio.options(options, kind: .anime), ["Fixture Studio"])
            let arguments = CatalogFilter.arguments([.year: ["2026"], .genre: ["drama"], .country: ["china"], .status: ["finished"], .studio: ["Fixture Studio"], .language: ["sub"]])
            let page: MediaPage = try await core.call(.mediaList, ["mediaType": .string("anime"), "filters": .object(arguments)])
            XCTAssertEqual(page.docs.count, 4)
            let empty: MediaPage = try await core.call(.mediaList, ["mediaType": .string("anime"), "filters": .object(CatalogFilter.arguments([.year: ["2025"]]))])
            XCTAssertTrue(empty.docs.isEmpty)
            let kind: MediaKind = try await core.call(.mediaKind, ["mediaType": .string("manga")])
            XCTAssertTrue(kind.marks.contains(.read))
            struct Result: Decodable { let mark: TitleMark? }
            let marked: Result = try await core.call(.setMark, ["mediaId": .string("media-0"), "mediaType": .string("anime"), "status": .string("watched")])
            XCTAssertEqual(marked.mark?.status, .watched)
            let cleared: Result = try await core.call(.setMark, ["mediaId": .string("media-0"), "mediaType": .string("anime"), "status": .string("notselected"), "current": .string("watched")])
            XCTAssertNil(cleared.mark)
            XCTAssertEqual(metadataLabel("martial-arts"), "Баявыя мастацтвы")
            XCTAssertEqual(metadataLabel("psychological"), "Псіхалагічнае")
            await core.close()
        } catch { await core.close(); throw error }
    }

    func testImageCacheAvoidsASecondDownload() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8774/poster.png?cache-check=" + UUID().uuidString))
        let request = ImageLoading.request(url)
        defer { ImageLoading.session.configuration.urlCache?.removeCachedResponse(for: request) }
        let (first, response) = try await ImageLoading.session.data(for: request)
        let count = try XCTUnwrap((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Fixture-Image-Request"))
        let deadline = Date().addingTimeInterval(2)
        while ImageLoading.session.configuration.urlCache?.cachedResponse(for: request) == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let (second, reused) = try await ImageLoading.session.data(for: request)
        XCTAssertEqual(first, second)
        XCTAssertEqual((reused as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Fixture-Image-Request"), count, "The second image load reached the server")
    }

    @MainActor func testPlayerIgnoresDuplicateOpenAndStaleDismissal() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = "http://127.0.0.1:8774"
        let core = try await CoreClient.open(directory: directory, baseURL: server + "/graphql", videoBaseURL: server)
        let model = AppModel()
        model.startup = .ready(core)
        do {
            let title: MediaDetail = try await core.call(.media, ["slug": .string("fixture-0"), "mediaType": .string("anime")])
            async let first: Void = model.openPlayer(for: title, episode: nil)
            async let duplicate: Void = model.openPlayer(for: title, episode: nil)
            _ = try await (first, duplicate)
            let previous = try XCTUnwrap(model.player)
            await model.closePlayer(previous)
            XCTAssertNil(model.player)
            let _: CoreStatus = try await core.call(.clearPlaybackAssets)

            try await model.openPlayer(for: title, episode: nil)
            let current = try XCTUnwrap(model.player)
            await model.closePlayer(previous)
            XCTAssertTrue(model.player === current)
            await model.closePlayer(current)
            await core.close()
        } catch {
            if let session = model.player { await model.closePlayer(session) }
            await core.close()
            throw error
        }
    }

    @MainActor func testNativePlaybackDecodesLocalFixture() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start scripts/apple-fixtures.py for the local playback check") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory:directory,baseURL:"http://127.0.0.1:8774/graphql",videoBaseURL:"http://127.0.0.1:8774")
        do {
            let preview: VideoPreview = try await core.call(.videoInfo,["videoId":.string("8c52d132-955a-445c-8fa7-2f5739e141d8")])
            let imageURL = try XCTUnwrap(preview.image)
            XCTAssertEqual(imageURL.absoluteString,"http://127.0.0.1:8774/episode-preview.png")
            let (imageData, _) = try await URLSession.shared.data(from:imageURL)
            XCTAssertEqual(Array(imageData.prefix(8)),[137,80,78,71,13,10,26,10])
            XCTAssertEqual(preview.durationLabel,"10 с")
            let value: ContinueEpisode = try await core.call(.continueEpisode,["mediaId":.string("media-0")])
            let episode = try XCTUnwrap(value.episode)
            let session = try await PlayerSession.open(core:core,episode:episode,mediaId:"media-0",title:"Fixture")
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes:nil)
            session.player.currentItem?.add(output)
            let deadline = Date().addingTimeInterval(15)
            var decoded = false
            while Date() < deadline {
                let time = session.player.currentTime()
                if time.seconds > 0.1, output.copyPixelBuffer(forItemTime:time,itemTimeForDisplay:nil) != nil { decoded = true; break }
                try await Task.sleep(for:.milliseconds(30))
            }
            XCTAssertTrue(decoded,"AVPlayer did not produce a decoded frame")
            let track = try XCTUnwrap(session.subtitleIndex)
            session.player.pause()
            session.selectSubtitle(nil)
            XCTAssertNil(session.subtitleImage)
            session.selectSubtitle(track)
            let subtitleDeadline = Date().addingTimeInterval(2)
            while session.subtitleImage == nil, Date() < subtitleDeadline {
                try await Task.sleep(for: .milliseconds(30))
            }
            XCTAssertNotNil(session.subtitleImage, "Selecting a subtitle while paused must refresh the current frame")
            await session.close()
            XCTAssertNil(session.player.currentItem)
            let _: CoreStatus = try await core.call(.clearPlaybackAssets)
            await core.close()
        } catch { await core.close(); throw error }
    }

    func testStyledSubtitlePixelsAndBounds() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let path = directory.appendingPathComponent("fixture.ass")
        try """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 640
        PlayResY: 360
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,42,&H000000FF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,1,0,2,10,10,20,1
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:00.00,0:00:02.00,Default,,0,0,0,,Anibel
        """.write(to:path,atomically:true,encoding:.utf8)
        let renderer = ASSRenderer()
        try await renderer.load(path:path.path,fonts:directory.path)
        let frame = await renderer.frame(time:1,size:CGSize(width:640,height:360))
        guard case .updated(let result) = frame, let image = result else { XCTFail("No rendered subtitle"); return }
        XCTAssertEqual(image.width,640)
        XCTAssertEqual(image.height,360)
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertTrue(stride(from:0,to:data.count,by:4).contains { data[$0] > 80 && data[$0+1] < 30 && data[$0+3] > 80 })
        let empty = await renderer.frame(time:3,size:CGSize(width:640,height:360))
        guard case .updated(nil) = empty else { XCTFail("Expired subtitles were not cleared"); return }
        let invalid = await renderer.frame(time:1,size:CGSize(width:CGFloat.greatestFiniteMagnitude,height:360))
        guard case .updated(nil) = invalid else { XCTFail("Unbounded frame accepted"); return }
    }
}
