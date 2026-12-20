import XCTest
import AppKit
import AVFoundation
import Metal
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
        let badge = PosterBadge.updated(now, section: .sub)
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
        let movie = MediaCard(mediaId: "2", mediaType: "cinema", slug: "movie", updateType: "SUB", released: card.released)
        XCTAssertEqual(PosterBadge.updated(midnight, section: .sub).label(for: movie), "10 хвілін таму")
        XCTAssertEqual(PosterBadge.updated(midnight, section: .cinema).label(for: movie), "10 хвілін таму, Субцітры")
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

    @MainActor func testAnime4KMetalMatchesReferencePixels() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal is unavailable") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory: directory)
        struct Reference: Decodable {
            let input: [[UInt8]]
            let modes: [String: [[Int]]]
        }
        let reference: Reference = try fixture("anime4k.json")
        do {
            for mode in UpscaleMode.allCases where mode != .off {
                let filter = try await Anime4K.load(core: core, mode: mode)
                XCTAssertEqual(filter.scale, mode == .four ? 4 : 2)
                try await checkPixels(filter, rgb: reference.input, expected: XCTUnwrap(reference.modes[mode.rawValue]))
            }
        } catch { await core.close(); throw error }
        await core.close()
    }

    @MainActor private func checkPixels(_ filter: Anime4K, rgb: [[UInt8]], expected: [[Int]]) async throws {
        XCTAssertTrue(filter.accepts(width: 1920, height: 1080))
        XCTAssertFalse(filter.accepts(width: Int.max, height: 1))
        XCTAssertFalse(filter.accepts(width: 0, height: 1080))

        // Independent scalar reference. Signed half-float intermediates can round.
        let width = 3 * filter.scale, height = 2 * filter.scale
        guard rgb.count == 6, expected.count == width * height,
              rgb.allSatisfy({ $0.count == 3 }), expected.allSatisfy({ $0.count == 3 }) else {
            return XCTFail("Invalid reference pixels")
        }
        func texture(_ w: Int, _ h: Int) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]
            return try XCTUnwrap(filter.device.makeTexture(descriptor: d))
        }
        let source = try texture(3, 2), target = try texture(width, height)
        let input: [UInt8] = rgb.flatMap { [$0[2], $0[1], $0[0], 255] }
        source.replace(region: MTLRegionMake2D(0, 0, 3, 2), mipmapLevel: 0, withBytes: input, bytesPerRow: 12)
        let buffer = try filter.encode(source: source, target: target)
        if target.storageMode == .managed {
            let sync = try XCTUnwrap(buffer.makeBlitCommandEncoder())
            sync.synchronize(resource: target)
            sync.endEncoding()
        }
        await withCheckedContinuation { done in
            buffer.addCompletedHandler { _ in done.resume() }
            buffer.commit()
        }
        XCTAssertEqual(buffer.status, .completed)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        for (i, pixel) in expected.enumerated() {
            for c in 0..<3 {
                XCTAssertLessThanOrEqual(abs(Int(bytes[i * 4 + 2 - c]) - pixel[c]), 2, "\(filter.mode) pixel \(i), channel \(c)")
            }
            XCTAssertEqual(bytes[i * 4 + 3], 255)
        }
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
        XCTAssertEqual(options.map(\.label), ["Аўтаматычна", "1080p", "720p"])
        let single = await PlaybackQuality.choices(for: [(hd, 1), (hd, 2)], core: core)
        XCTAssertTrue(single.isEmpty)
        let invalid = await PlaybackQuality.choices(for: [(hd, 1), (.zero, .greatestFiniteMagnitude),
                                                         (.zero, 0.01), (.zero, .infinity), (.zero, .nan)], core: core)
        XCTAssertTrue(invalid.isEmpty)
        let rates = await PlaybackQuality.choices(for: [(.zero, 1000000), (.zero, 2000000)], core: core)
        XCTAssertEqual(rates.last, .bitRateLimit("1.0 Mbit/s", 1000000))
        await core.close()
    }

    func testFixedQualityKeepsMediaGroupsAndResolvesRelativeURLs() throws {
        let base = try XCTUnwrap(URL(string: "https://example.com/show/master.m3u8"))
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="sound",NAME="BEL",URI="audio/be.m3u8"
        #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="cc",NAME="BE",URI="/captions/be.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=9000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="sound"
        high.m3u8
        #EXT-X-STREAM-INF:RESOLUTION=640x360,BANDWIDTH=880000,AUDIO="sound"
        low.m3u8
        """
        let hd = CGSize(width: 1920, height: 1080)
        let data = try FixedQualityPlaylist.filter(master.replacingOccurrences(of: "\n", with: "\r\n"), base: base, resolution: hd)
        let result = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(result.contains("https://example.com/show/audio/be.m3u8"))
        XCTAssertTrue(result.contains("https://example.com/captions/be.m3u8"))
        XCTAssertTrue(result.contains("https://example.com/show/high.m3u8"))
        XCTAssertFalse(result.contains("low.m3u8"))
        XCTAssertThrowsError(try FixedQualityPlaylist.filter(master, base: base, resolution: CGSize(width: 420, height: 240)))
        XCTAssertThrowsError(try FixedQualityPlaylist.filter(master.replacingOccurrences(of: "high.m3u8", with: "file:///local"), base: base, resolution: hd))
        let expanded = master + String(repeating: "\n#EXT-X-MEDIA:TYPE=AUDIO,URI=\"a\"", count: 600)
        let longBase = base.appendingPathComponent(String(repeating: "a", count: 1024)).appendingPathComponent("master.m3u8")
        XCTAssertThrowsError(try FixedQualityPlaylist.filter(expanded, base: longBase, resolution: hd))
    }

    private func fixture<T: Decodable>(_ name: String) throws -> T {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../crates/anibel-core/tests/fixtures/").appendingPathComponent(name).standardizedFileURL
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: source))
    }

    func testCommandsMatchSharedContract() throws {
        let expected: [String] = try fixture("commands.json")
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

    @MainActor func testCatalogFilterChangeCancelsPaging() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory: directory, baseURL: "http://127.0.0.1:8774/graphql")
        let model = AppModel()
        model.startup = .ready(core)
        let browser = BrowseModel(mode: .catalog)
        await browser.load(model)
        guard case .ready(let page) = browser.state, let last = page.docs.last else {
            await core.close()
            return XCTFail("Missing catalog page")
        }
        browser.approachEnd(last.id, in: page, distance: 1, using: model)
        XCTAssertTrue(browser.loadingMore)
        browser.filters = [.dubbers: ["Актор"]]
        await browser.load(model)
        browser.approachEnd(last.id, in: page, distance: 1, using: model)
        XCTAssertFalse(browser.loadingMore)
        guard case .ready(let filtered) = browser.state else {
            await core.close()
            return XCTFail("Missing filtered titles")
        }
        XCTAssertEqual(filtered.docs.map(\.mediaId), ["media-1"])
        XCTAssertFalse(filtered.hasMore)
        await core.close()
    }

    @MainActor func testRatingsAndCommentsUseTheSignedInAccount() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory: directory, baseURL: "http://127.0.0.1:8774/graphql")
        let model = AppModel()
        model.startup = .ready(core)
        do {
            let card = MediaCard(mediaId: "media-0", mediaType: "anime", slug: "fixture-0")
            let feature = DetailModel(card: card, model: model)
            await model.refreshSession()
            await feature.load()
            guard case .ready(let guest) = feature.state else { throw URLError(.cannotDecodeContentData) }
            XCTAssertNil(guest.iRated)
            let discussion = CommentsModel(detail: guest, model: model)
            XCTAssertFalse(discussion.canPost)
            await discussion.load()
            guard case .ready(let page) = discussion.state else { throw URLError(.cannotDecodeContentData) }
            XCTAssertEqual(page.rows.prefix(3).map(\.depth), [0, 1, 2])
            XCTAssertEqual(page.rows.first?.comment.author, "Чытач")
            XCTAssertEqual(page.next, 20)
            await discussion.load(more: true)
            guard case .ready(let all) = discussion.state else { throw URLError(.cannotDecodeContentData) }
            XCTAssertEqual(all.rows.count, 25)
            XCTAssertNil(all.next)

            let _: LoginUser = try await core.call(.login, ["username": .string("viewer"), "password": .string("fixture")])
            await model.refreshSession()
            XCTAssertTrue(feature.authenticated)
            await feature.load()
            guard case .ready(let signedIn) = feature.state else { throw URLError(.cannotDecodeContentData) }
            XCTAssertEqual(signedIn.iRated, 6)
            await feature.setRating(9)
            XCTAssertNil(feature.failure)
            guard case .ready(let saved) = feature.state else { throw URLError(.cannotDecodeContentData) }
            XCTAssertEqual(saved.rating, 8.5)
            XCTAssertEqual(saved.iRated, 9)
            await feature.setRating(8)
            XCTAssertNotNil(feature.failure)
            guard case .ready(let rejected) = feature.state else { throw URLError(.cannotDecodeContentData) }
            XCTAssertEqual(rejected.iRated, 9)
            let blocked: MediaDetail = try await core.call(.media, ["slug": .string("fixture-2"), "mediaType": .string("anime")])
            XCTAssertFalse(CommentsModel(detail: blocked, model: model).canPost)
            let editor = CommentsModel(detail: signedIn, model: model)
            XCTAssertTrue(editor.canPost)
            editor.draft = "  "
            XCTAssertFalse(editor.canSend)
            editor.draft = String(repeating: "ё", count: 2001)
            XCTAssertFalse(editor.canSend)
            editor.draft = "reject"
            let failed = await editor.send(replyTo: nil)
            XCTAssertFalse(failed)
            XCTAssertNotNil(editor.sendError)
            XCTAssertEqual(editor.draft, "reject")
            for id in [nil, "1", "2"] {
                editor.draft = "Дзякуй!"
                let posted = await editor.send(replyTo: id)
                XCTAssertTrue(posted)
                XCTAssertNil(editor.sendError)
                XCTAssertTrue(editor.draft.isEmpty)
            }
            let _: CoreStatus = try await core.call(.logout)
            await model.refreshSession()
            await feature.load()
            XCTAssertFalse(editor.canPost)
            guard case .ready(let afterLogout) = feature.state else { throw URLError(.cannotDecodeContentData) }
            XCTAssertNil(afterLogout.iRated)
        } catch { await core.close(); throw error }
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

    @MainActor func testImageCacheAvoidsASecondDownload() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8774/poster.png?cache-check=" + UUID().uuidString))
        let request = ImageLoading.request(url)
        defer { ImageLoading.clear() }
        XCTAssertNil(ImageLoading.cached(url))
        async let one = ImageLoading.load(url)
        async let two = ImageLoading.load(url)
        let (a, b) = try await (one, two)
        XCTAssertTrue(a === b)
        XCTAssertTrue(ImageLoading.cached(url) === a, "The first layout must have decoded artwork")
        let (first, response) = try await ImageLoading.session.data(for: request)
        let count = try XCTUnwrap((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Fixture-Image-Request"))
        let deadline = Date().addingTimeInterval(2)
        while ImageLoading.session.configuration.urlCache?.cachedResponse(for: request) == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let (second, reused) = try await ImageLoading.session.data(for: request)
        XCTAssertEqual(count, "1")
        XCTAssertEqual(first, second)
        ImageLoading.clear()
        XCTAssertNil(ImageLoading.cached(url))
        let clearedBy = Date().addingTimeInterval(2)
        while ImageLoading.session.configuration.urlCache?.cachedResponse(for: request) != nil, Date() < clearedBy {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(ImageLoading.session.configuration.urlCache?.cachedResponse(for: request))
        let (_, fresh) = try await ImageLoading.session.data(for: request)
        XCTAssertEqual((fresh as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Fixture-Image-Request"), "2")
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

    @MainActor func testMacWindowReplacesAnEpisodeAndClosesItsSession() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start the local fixture server") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = "http://127.0.0.1:8774"
        let core = try await CoreClient.open(directory: directory, baseURL: server + "/graphql", videoBaseURL: server)
        let model = AppModel()
        model.startup = .ready(core)
        let controller = MacPlaybackWindow()
        defer { controller.window?.close() }
        let title: MediaDetail = try await core.call(.media, ["slug": .string("fixture-0"), "mediaType": .string("anime")])
        try await model.openPlayer(for: title, episode: nil)
        controller.showDestination(of: model)
        let first = try XCTUnwrap(model.player)
        let window = try XCTUnwrap(controller.window as? MacVideoWindow)
        XCTAssertTrue(window.session === first)
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenPrimary))
        func key(_ text: String, _ code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> Bool {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            return window.handlePlaybackKey(event)
        }
        XCTAssertFalse(try key("m", 46, flags: .command))
        XCTAssertTrue(try key("m", 46))
        XCTAssertTrue(first.player.isMuted)
        XCTAssertTrue(try key("\u{f701}", 125))
        XCTAssertFalse(first.player.isMuted)
        XCTAssertEqual(first.player.volume, 0.95, accuracy: 0.001)
        XCTAssertTrue(try key("\u{f700}", 126))
        XCTAssertEqual(first.player.volume, 1)
        XCTAssertTrue(try key(" ", 49))
        XCTAssertEqual(first.player.timeControlStatus, .paused)
        try await model.openPlayer(for: title, episode: nil)
        controller.showDestination(of: model)
        let second = try XCTUnwrap(model.player)
        XCTAssertTrue(first.phase == .closed)
        XCTAssertFalse(second === first)
        XCTAssertFalse(window.isVisible)
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        XCTAssertTrue(model.player === second)
        controller.window?.close()
        for _ in 0..<100 where model.player != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(model.player)
        XCTAssertNil(controller.window)
        await core.close()
    }

    @MainActor func testPlayerTimeLabels() {
        XCTAssertEqual(PlayerSession.time(.nan), "0:00")
        XCTAssertEqual(PlayerSession.time(.infinity), "0:00")
        XCTAssertEqual(PlayerSession.time(Double(Int.max)), "0:00")
        XCTAssertEqual(PlayerSession.time(-0.001), "0:00")
        XCTAssertEqual(PlayerSession.time(68.9), "1:08")
        XCTAssertEqual(PlayerSession.time(3661.7), "1:01:01")
    }

    @MainActor func testAutoplayKeepsThePlayerAndStopsAtTheLastEpisode() async throws {
        guard ProcessInfo.processInfo.environment["ANIBEL_FIXTURE_SERVER"] == "1" else { throw XCTSkip("Start scripts/apple-fixtures.py") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = try await CoreClient.open(directory: directory, baseURL: "http://127.0.0.1:8774/graphql", videoBaseURL: "http://127.0.0.1:8774")
        do {
            let value: ContinueEpisode = try await core.call(.continueEpisode, ["mediaId": .string("media-0")])
            let start = try XCTUnwrap(value.episode)
            let destination = try await PlayerSession.open(core: core, episode: start, mediaId: "media-0", title: "Fixture", preferredHeight: 180)
            guard case .video(let session) = destination else { return XCTFail("Expected native video") }
            let player = session.player
            // This fixture has no audio. Attach a video sink as AVKit does.
            let output = AVPlayerLayer(player: player)
            defer { output.player = nil }
            if MTLCreateSystemDefaultDevice() != nil { session.setUpscale(.anime4k) }
            var seen = Set<UInt64>()
            for name in ["Пачатак", "Новая сустрэча", "Далёкі шлях"] {
                let deadline = Date().addingTimeInterval(10)
                while Date() < deadline, session.failure == nil,
                      session.episodeTitle != name || session.phase != .playing || player.rate == 0 {
                    try await Task.sleep(for: .milliseconds(20))
                }
                XCTAssertNil(session.failure)
                XCTAssertTrue(player === session.player)
                XCTAssertEqual(destination.id, session.id)
                XCTAssertEqual(session.episodeTitle, name)
                guard session.phase == .playing else {
                    let status = player.currentItem?.status.rawValue ?? -1
                    let reason = player.reasonForWaitingToPlay?.rawValue ?? "none"
                    XCTFail("Unexpected phase \(session.phase) for \(name), status \(status), wait \(reason), time \(player.currentTime().seconds)")
                    await session.close()
                    await core.close()
                    return
                }
                XCTAssertGreaterThan(player.rate, 0)
                XCTAssertTrue(seen.insert(session.opened.sessionId).inserted)
                XCTAssertEqual(session.quality.height, 180)
                XCTAssertEqual(session.subtitle, .external(0))
                if MTLCreateSystemDefaultDevice() != nil { XCTAssertEqual(session.upscaleMode, .anime4k) }
                // Let AVPlayer emit a real end notification for this item.
                let item = try XCTUnwrap(player.currentItem)
                item.forwardPlaybackEndTime = CMTime(seconds: item.currentTime().seconds + 0.4, preferredTimescale: 600)
            }
            for _ in 0..<150 where session.phase != .ended { try await Task.sleep(for: .milliseconds(20)) }
            let saved: ContinueEpisode = try await core.call(.continueEpisode, ["mediaId": .string("media-0")])
            XCTAssertEqual(saved.episode?.id, "episode-3")
            XCTAssertEqual(session.phase, .ended)
            XCTAssertNil(session.failure)
            await session.close()
            XCTAssertNil(player.currentItem)
            let _: CoreStatus = try await core.call(.clearPlaybackAssets)
        } catch { await core.close(); throw error }
        await core.close()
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
            let position = session.player.currentTime().seconds
            XCTAssertEqual(session.qualities.map(\.label), ["Аўтаматычна", "360p", "180p"])
            for (choice, height) in zip(session.qualities.reversed(), [180, 360, 0]) {
                session.selectQuality(choice)
                let timeout = Date().addingTimeInterval(6)
                while session.quality != choice && Date() < timeout { try await Task.sleep(for: .milliseconds(20)) }
                XCTAssertEqual(session.quality, choice)
                let item = try XCTUnwrap(session.player.currentItem)
                let frames = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
                item.add(frames)
                var actual = 0
                while Date() < timeout {
                    if let buffer = frames.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) {
                        actual = CVPixelBufferGetHeight(buffer)
                        break
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
                XCTAssertGreaterThan(actual, 0)
                if height > 0 { XCTAssertEqual(actual, height) }
                XCTAssertEqual(session.player.rate, 0)
                XCTAssertEqual(item.currentTime().seconds, position, accuracy: 0.1)
                XCTAssertEqual(session.subtitle, track)
                XCTAssertTrue(session.subtitleOptions.contains(.embedded(0)))
            }
            let item = try XCTUnwrap(session.player.currentItem)
            let legible = try await item.asset.loadMediaSelectionGroup(for: .legible)
            let group = try XCTUnwrap(legible)
            XCTAssertTrue(session.subtitleOptions.contains(.embedded(0)))
            session.setUpscale(.anime4k)
            session.setUpscale(.off)
            XCTAssertFalse(session.upscaleEnabled)
            if MTLCreateSystemDefaultDevice() != nil {
                session.setUpscale(.four)
                session.setUpscale(.detail)
                if case .preparing(_, let task) = session.upscale { await task.value }
                XCTAssertEqual(session.enhancedVideo?.mode, .detail)
                XCTAssertTrue(session.player.currentItem === item)
                XCTAssertEqual(item.currentTime().seconds, position, accuracy: 0.1)
            }
            item.select(group.options.first, in: group)
            for _ in 0..<100 where session.subtitle != .embedded(0) { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(session.subtitle, .embedded(0))
            XCTAssertFalse(session.upscaleEnabled)
            XCTAssertFalse(session.canUpscale)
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
            session.setUpscale(.anime4k)
            await session.close()
            XCTAssertFalse(session.upscaleEnabled)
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
