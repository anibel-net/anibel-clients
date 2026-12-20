import XCTest
import AVFoundation
import CAnibelCore
@testable import Anibel

final class CoreTests: XCTestCase, @unchecked Sendable {
    func testPostBadges() {
        var card = MediaCard(mediaId: "a", mediaType: "anime", slug: "test", language: ["dub", "sub", "SUB"])
        XCTAssertEqual(card.badge, "Субцітры · Агучка")
        card.updateType = "DUB"
        XCTAssertEqual(card.badge, "Агучка")
        card.updateType = "SUB"
        XCTAssertEqual(card.badge, "Субцітры")
        for (kind, label) in [("manga", "Манга"), ("books", "Кніга"), ("games", "Гульня")] {
            XCTAssertEqual(MediaCard(mediaId: "a", mediaType: kind, slug: "t", language: ["sub"]).badge, label)
        }
    }

    func testReleaseLabelsUseMinskDaysAndDoNotRepeatTheSection() throws {
        let now = try Date("2026-12-20T09:00:00Z", strategy: .iso8601)
        var card = MediaCard(mediaId: "1", mediaType: "anime", slug: "film", updateType: "SUB")
        let badge = PosterBadge.updated(now)
        XCTAssertNil(badge.label(for: card))
        card.released = 0
        XCTAssertNil(badge.label(for: card))
        for (age, label) in [(0, "Толькі што"), (59, "Толькі што"), (60, "1 хвіліну таму"),
                             (3_599, "59 хвілін таму"), (3_600, "Сёння"), (43_200, "Сёння"),
                             (43_201, "Учора"), (172_800, "2 дні таму"), (518_400, "6 дзён таму"),
                             (604_800, "13.12.2026"), (-86_400, "21.12.2026")] {
            card.released = (Int64(now.timeIntervalSince1970) - Int64(age)) * 1_000
            XCTAssertEqual(badge.label(for: card), label)
            XCTAssertEqual(PosterBadge.format.label(for: card), "Субцітры")
        }
        let midnight = try Date("2026-12-19T21:05:00Z", strategy: .iso8601)
        card.released = Int64(midnight.timeIntervalSince1970 - 600) * 1_000
        XCTAssertEqual(card.releaseLabel(at: midnight), "10 хвілін таму")
    }

    func testTopShelfLinksOnlyOpenTitles() throws {
        let link = try XCTUnwrap(TVTitleLink(kind: "manga", slug: "Новы-твор_2"))
        XCTAssertEqual(TVTitleLink(url: link.url), link)
        for invalid in ["https://title/anime/book", "anibel-net://other/anime/x", "anibel-net://title/unknown/x",
                        "anibel-net://title/anime/..", "anibel-net://title/anime/a%2Fb",
                        "anibel-net://title/manga/title?extra=1", "anibel-net://title/anime/x/y"] {
            XCTAssertNil(TVTitleLink(url: try XCTUnwrap(URL(string: invalid))))
        }
        XCTAssertNil(TVTitleLink(kind: "anime", slug: String(repeating: "a", count: 513)))
    }

    func testDrivePreviewKeepsOnlyThePublicFileAndResourceKey() {
        for input in ["file/d/ID-test_1/view?usp=sharing", "uc?id=ID-test_1", "open?id=ID-test_1",
                      "file/d/ID-test_1/preview"] {
            XCTAssertEqual(DrivePreview.url(for: "https://drive.google.com/" + input)?.absoluteString,
                           "https://drive.google.com/file/d/ID-test_1/preview")
        }
        XCTAssertEqual(DrivePreview.url(for: "https://drive.google.com/open?id=abc&foo=1&resourcekey=fixture")?.query,
                       "resourcekey=fixture")
        for invalid in ["http://drive.google.com/open?id=abc", "https://drive.google.com.example.org/open?id=abc",
                        "https://example.org@drive.google.com/open?id=abc", "https://drive.google.com:123/open?id=abc",
                        "https://drive.google.com/file/d/../preview", "https://drive.google.com/open?id=abc%2F123",
                        "https://drive.google.com/file/d/ID/preview?resourcekey=%26"] {
            XCTAssertNil(DrivePreview.url(for: invalid))
        }
    }

    @MainActor func testDrivePreviewReleasesEachCorePlayer() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = "http://127.0.0.1:8774"
        let core = try await CoreClient.open(directory: directory, baseURL: server + "/graphql", videoBaseURL: server)
        do {
            let value: ContinueEpisode = try await core.call(.continueEpisode, ["mediaId": .string("media-3")])
            let episode = try XCTUnwrap(value.episode)
            // Opening more previews than the concurrent player limit must still work.
            for _ in 0..<10 {
                let target = try await PlayerSession.open(core: core, episode: episode, mediaId: "media-3", title: "Fixture")
                guard case .drive(let preview) = target else {
                    XCTFail("Expected Drive preview")
                    break
                }
                XCTAssertEqual(preview.url.path, "/file/d/fixture-id/preview")
            }
        } catch {
            await core.close()
            throw error
        }
        await core.close()
    }

    func testQualityVariantsWithDuplicateOrUnknownSizes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory: directory)
        let hd = CGSize(width: 1280, height: 720)
        let full = CGSize(width: 1920, height: 1080)
        let options = await PlaybackQuality.choices(for: [
            (hd, 1500000), (full, 3000000), (hd, 2000000), (CGSize(width: -1, height: 300), 10),
            (CGSize(width: CGFloat.infinity, height: 10), 1)
        ], core: core)
        XCTAssertEqual(options.map(\.label), ["Аўтаматычна", "Да 1080p", "Да 720p"])
        let single = await PlaybackQuality.choices(for: [(hd, 1), (hd, 2)], core: core)
        XCTAssertTrue(single.isEmpty)
        let invalid = await PlaybackQuality.choices(for: [(hd, 1), (.zero, .greatestFiniteMagnitude),
                                                         (.zero, 0.01), (.zero, .infinity), (.zero, .nan)], core: core)
        XCTAssertTrue(invalid.isEmpty)
        let rates = await PlaybackQuality.choices(for: [(.zero, 1000000), (.zero, 2000000)], core: core)
        XCTAssertEqual(rates.last, .maximum("1.0 Mbit/s", resolution: .zero, bitRate: 1000000))
        await core.close()
    }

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

    @MainActor func testCatalogKeepsGenreAndReloadsTheSelectedType() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory: directory, baseURL: "http://127.0.0.1:8774/graphql")
        let model = AppModel()
        model.startup = .ready(core)
        let browser = BrowseModel(mode: .genre("drama"))
        browser.filters[.year] = ["2025"]
        await browser.load(model)
        guard case .ready(let empty) = browser.state, empty.docs.isEmpty else {
            await core.close()
            return XCTFail("The year filter should exclude the fixture titles")
        }
        browser.kind = .manga
        XCTAssertEqual(browser.filters, [.genre: ["drama"]])
        await browser.load(model)
        guard case .ready(let page) = browser.state, let card = page.docs.first else {
            await core.close()
            return XCTFail("Missing filtered titles")
        }
        XCTAssertEqual(card.mediaType, "manga")
        let detail = DetailModel(card: card, model: model)
        await detail.load()
        XCTAssertTrue(detail.marks.contains(.read))
        await detail.open()
        XCTAssertEqual(detail.reader?.number, 1)
        XCTAssertEqual(detail.reader?.chapters, [1, 2])
        XCTAssertNil(detail.failure)
        await core.close()
    }

    @MainActor func testSignInRequiresAUsernameAndPassword() {
        let form = SettingsModel()
        form.username = "  "
        form.password = "fixture"
        XCTAssertFalse(form.canSignIn)
        form.username = "viewer"
        XCTAssertTrue(form.canSignIn)
        form.password = ""
        XCTAssertFalse(form.canSignIn)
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
            // A new Top Shelf link arrives while the first request is suspended.
            let changeTitle = Task { @MainActor in model.stopPlaybackForNavigation() }
            try await model.openPlayer(for: title, episode: nil)
            await changeTitle.value
            XCTAssertNil(model.destination, "The earlier title must not present its player after navigation")
            if let target = model.destination { await model.dismissPlayer(target) }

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
            let destination = try await PlayerSession.open(core: core, episode: episode, mediaId: "media-0", title: "Fixture")
            guard case .video(let session) = destination else { return XCTFail("Expected native video") }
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
            let track = session.subtitle
            XCTAssertEqual(track, .external(0))
            XCTAssertEqual(session.subtitleLabel(track), "Anibel.Net")
            session.player.pause()
            let item = try XCTUnwrap(session.player.currentItem)
            let position = session.player.currentTime().seconds
            XCTAssertEqual(session.qualities.map(\.label), ["Аўтаматычна", "Да 360p", "Да 180p"])
            let lower = try XCTUnwrap(session.qualities.last)
            session.selectQuality(lower)
            XCTAssertEqual(item.preferredMaximumResolution, CGSize(width: 320, height: 180))
            XCTAssertEqual(session.quality, lower)
            session.selectQuality(.automatic)
            XCTAssertEqual(item.preferredMaximumResolution, .zero)
            XCTAssertTrue(item === session.player.currentItem)
            XCTAssertEqual(session.player.currentTime().seconds, position, accuracy: 0.1)
            let legible = try await item.asset.loadMediaSelectionGroup(for: .legible)
            let group = try XCTUnwrap(legible)
            XCTAssertTrue(session.subtitleOptions.contains(.embedded(0)))
            session.selectSubtitle(.embedded(0))
            XCTAssertNil(session.subtitleImage)
            XCTAssertEqual(item.currentMediaSelection.selectedMediaOption(in: group), group.options.first)
            session.selectSubtitle(.off)
            XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: group))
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
