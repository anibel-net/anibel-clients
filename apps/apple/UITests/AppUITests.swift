import XCTest

@MainActor final class AppUITests: XCTestCase {
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func launchFixture() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let directory = URL(fileURLWithPath: "/tmp/anibel-ui-" + UUID().uuidString)
        addTeardownBlock { @MainActor in
            app.terminate()
            #if os(iOS)
            XCUIDevice.shared.orientation = .portrait
            #endif
            try? FileManager.default.removeItem(at: directory)
        }
        app.launchEnvironment["ANIBEL_TEST_DATA_DIR"] = directory.path
        app.launch()
        XCTAssertTrue(app.buttons["featured-open"].firstMatch.waitForExistence(timeout: 20))
        return app
    }

    #if os(tvOS)
    private enum TVPage: Int { case home, catalog, search, library, settings }

    private func openTVPage(_ page: TVPage) -> XCUIApplication {
        let app = launchFixture()
        let remote = XCUIRemote.shared
        if #available(tvOS 18, *) {
            if app.buttons["featured-open"].firstMatch.hasFocus {
                if page == .home { return app }
                remote.press(.menu)
            }
            for _ in 0..<page.rawValue { remote.press(.down) }
            remote.press(.select)
        } else {
            for _ in 0..<page.rawValue { remote.press(.right) }
            remote.press(.down)
        }
        return app
    }

    private func assertFocused(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.hasFocus, toEqual: true, timeout: 4), file: file, line: line)
    }

    func testTVCatalogAndFilters() {
        let app = openTVPage(.catalog)
        let remote = XCUIRemote.shared
        let first = app.buttons["poster-anime:media-0::0"].firstMatch
        assertFocused(first)
        let filters = app.buttons["catalog-filters"]
        XCTAssertLessThan(first.frame.minY, app.frame.height * 0.25)
        XCTAssertLessThan(filters.frame.maxY, first.frame.minY)
        capture("TV Catalog")

        remote.press(.right)
        let second = app.buttons["poster-anime:media-1::0"].firstMatch
        assertFocused(second)
        remote.press(.select)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        remote.press(.menu)
        assertFocused(second)
        remote.press(.up)
        remote.press(.right)
        assertFocused(filters)
        remote.press(.select)
        let elements = app.descendants(matching: .any)
        XCTAssertTrue(elements["filter-year"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(elements["filter-option-language-sub"].firstMatch.exists)
        XCTAssertFalse(elements["filter-language"].firstMatch.exists)
        capture("TV Filters")
        remote.press(.select)
        remote.press(.down)
        remote.press(.down)
        remote.press(.select)
        let field = app.textFields["filter-search"].firstMatch
        assertFocused(field)
        capture("TV Genre filter")
        remote.press(.menu)
        XCTAssertTrue(elements["filter-genres"].firstMatch.waitForExistence(timeout: 5))
        remote.press(.down)
        remote.press(.select)
        XCTAssertTrue(elements["filter-option-year-2025"].firstMatch.waitForExistence(timeout: 5))
        remote.press(.down)
        remote.press(.select)
        remote.press(.menu)
        XCTAssertTrue(elements["filter-year"].firstMatch.waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(app.staticTexts["Пакуль нічога няма"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(filters.label, "Фільтры (2)")
    }

    func testTVCatalogAutomaticPaging() {
        let app = openTVPage(.catalog)
        let remote = XCUIRemote.shared
        assertFocused(app.buttons["poster-anime:media-0::0"].firstMatch)
        let second = app.buttons["poster-anime:media-1::0"].firstMatch
        let third = app.buttons["poster-anime:media-2::0"].firstMatch
        capture("TV Poster sizes")
        XCTAssertEqual(app.buttons["poster-anime:media-0::0"].firstMatch.frame.width, second.frame.width, accuracy: 1)
        XCTAssertEqual(second.frame.width, third.frame.width, accuracy: 1)
        XCTAssertEqual(second.frame.height, third.frame.height, accuracy: 1)
        XCTAssertEqual(second.frame.width / second.frame.height, 2.0 / 3.0, accuracy: 0.02)
        for index in 1...6 {
            remote.press(.down)
            assertFocused(app.buttons["poster-anime:media-\(index * 5)::0"].firstMatch)
        }
        XCTAssertFalse(app.buttons["Паказаць яшчэ"].exists)
        capture("TV Auto page")
    }

    func testTVLongInformationAndCredit() {
        let app = openTVPage(.catalog)
        let remote = XCUIRemote.shared
        assertFocused(app.buttons["poster-anime:media-0::0"].firstMatch)
        remote.press(.right)
        remote.press(.select)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        remote.press(.right)
        remote.press(.right)
        assertFocused(app.buttons["detail-information"])
        remote.press(.select)
        let role = app.buttons["credit-dubbers:Актор"].firstMatch
        XCTAssertTrue(role.waitForExistence(timeout: 6))
        capture("TV Long information")
        for _ in 0..<26 {
            if role.hasFocus { break }
            remote.press(.down)
        }
        assertFocused(role)
        capture("TV Credits")
        remote.press(.select)
        assertFocused(app.buttons["poster-anime:media-1::0"].firstMatch)
        XCTAssertFalse(app.buttons["poster-anime:media-0::0"].firstMatch.exists)
        capture("TV Dubber catalog")
    }

    func testTVCommentsAndGuestRating() {
        let app = openTVPage(.catalog)
        let remote = XCUIRemote.shared
        assertFocused(app.buttons["poster-anime:media-0::0"].firstMatch)
        remote.press(.select)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        capture("TV Social actions")
        for _ in 0..<3 { remote.press(.right) }
        assertFocused(app.buttons["title-comments"])
        remote.press(.select)
        assertFocused(app.buttons["comment-login"].firstMatch)
        XCTAssertTrue(app.staticTexts["Дзякуй за пераклад!"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Чакаем працяг."].firstMatch.waitForExistence(timeout: 5))
        capture("TV Comment thread")
        for _ in 0..<26 { remote.press(.down) }
        let last = app.staticTexts["Каментар 25"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertLessThan(last.frame.midY, app.frame.maxY)
        capture("TV Reading comments")
        remote.press(.menu)
        assertFocused(app.buttons["title-comments"])
        remote.press(.right)
        assertFocused(app.buttons["title-rating"])
        remote.press(.select)
        assertFocused(app.textFields["login-username"])
    }

    func testTVAccountRatingAndReply() {
        let app = openTVPage(.catalog)
        let remote = XCUIRemote.shared
        let keyboard = app.keyboards.firstMatch
        func enterOneLetter() {
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            remote.press(.select)
            for _ in 0..<3 { remote.press(.down) }
            remote.press(.select)
        }
        assertFocused(app.buttons["poster-anime:media-0::0"].firstMatch)
        remote.press(.select)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        for _ in 0..<4 { remote.press(.right) }
        let rating = app.buttons["title-rating"].firstMatch
        assertFocused(rating)
        remote.press(.select)
        assertFocused(app.textFields["login-username"])
        remote.press(.select)
        enterOneLetter()
        if !keyboard.exists {
            if !app.secureTextFields["login-password"].hasFocus { remote.press(.down) }
            remote.press(.select)
        }
        enterOneLetter()
        let signIn = app.buttons["Увайсці"].firstMatch
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        for _ in 0..<2 where !signIn.hasFocus { remote.press(.down) }
        assertFocused(signIn)
        remote.press(.select)
        XCTAssertTrue(rating.waitForExistence(timeout: 6))
        capture("TV Signed in")
        let menu = rating.otherElements.firstMatch
        for _ in 0..<5 where !menu.hasFocus { remote.press(.right) }
        assertFocused(menu)
        remote.press(.select)
        capture("TV Rating menu")
        remote.press(.down)
        remote.press(.select)
        XCTAssertTrue(rating.staticTexts["9 / 10"].waitForExistence(timeout: 6))
        remote.press(.left)
        assertFocused(app.buttons["title-comments"])
        remote.press(.select)
        assertFocused(app.buttons["comment-new"])
        remote.press(.down)
        remote.press(.down)
        assertFocused(app.buttons["reply-1"].firstMatch)
        remote.press(.select)
        assertFocused(app.textFields["comment-input"].firstMatch)
        capture("TV Reply")
        remote.press(.select)
        enterOneLetter()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        remote.press(.down)
        let send = app.buttons["comment-send"]
        if !send.hasFocus { remote.press(.right) }
        assertFocused(send)
        remote.press(.select)
        XCTAssertTrue(send.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["comment-new"].waitForExistence(timeout: 5))
    }

    func testTVSettingsAndSignIn() {
        let app = openTVPage(.settings)
        let remote = XCUIRemote.shared
        let elements = app.descendants(matching: .any)
        let login = elements["settings-login"].firstMatch
        XCTAssertTrue(login.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(login.frame.minX, app.frame.midX)
        capture("TV Settings")
        remote.press(.down)
        remote.press(.select)
        XCTAssertTrue(elements["Цёмны"].firstMatch.waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(login.waitForExistence(timeout: 5))
        remote.press(.up)
        remote.press(.select)
        let username = app.textFields["login-username"]
        let password = app.secureTextFields["login-password"]
        assertFocused(username)
        XCTAssertLessThan(username.frame.maxX, app.frame.midX)
        XCTAssertLessThan(username.frame.maxY, password.frame.minY)
        capture("TV Sign in")
        remote.press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        remote.press(.menu)
        assertFocused(username)
        remote.press(.down)
        assertFocused(password)
        remote.press(.menu)
        XCTAssertTrue(login.waitForExistence(timeout: 5))
    }

    func testTVSearchAndGuestLibrary() {
        let app = openTVPage(.search)
        let remote = XCUIRemote.shared
        let genre = app.buttons["search-genre-drama"].firstMatch
        XCTAssertTrue(genre.waitForExistence(timeout: 5))
        let search = app.textFields["title-search"].firstMatch
        assertFocused(search)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        remote.press(.down)
        if !genre.hasFocus { remote.press(.left) }
        assertFocused(genre)
        XCTAssertGreaterThan(genre.frame.width, genre.frame.height)
        capture("TV Genres")
        remote.press(.select)
        assertFocused(app.buttons["poster-anime:media-0::0"].firstMatch)
        remote.press(.menu)
        XCTAssertTrue(genre.waitForExistence(timeout: 5))
        if genre.hasFocus { remote.press(.up) }
        assertFocused(search)
        remote.press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        remote.press(.select)
        remote.press(.right)
        remote.press(.select)
        for _ in 0..<3 { remote.press(.down) }
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Пакуль нічога няма"].firstMatch.waitForExistence(timeout: 5))
        if #available(tvOS 18, *) {
            remote.press(.menu)
            remote.press(.down)
            remote.press(.select)
            assertFocused(app.buttons["Увайсці"].firstMatch)
            remote.press(.select)
            assertFocused(app.textFields["login-username"])
        }
    }

    func testTVReaderRemote() {
        let app = openTVPage(.catalog)
        let remote = XCUIRemote.shared
        assertFocused(app.buttons["poster-anime:media-0::0"].firstMatch)
        remote.press(.up)
        remote.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["Манга"].firstMatch.waitForExistence(timeout: 4))
        remote.press(.down)
        remote.press(.down)
        remote.press(.select)
        assertFocused(app.buttons["poster-manga:media-0::0"].firstMatch)
        remote.press(.select)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        remote.press(.select)
        let pages = app.descendants(matching: .any)
        assertFocused(pages["reader-page-0"].firstMatch)
        remote.press(.down)
        assertFocused(pages["reader-page-1"].firstMatch)
        remote.press(.down)
        assertFocused(app.buttons["Наступны раздзел"])
        remote.press(.select)
        assertFocused(pages["reader-page-0"].firstMatch)
        XCTAssertTrue(pages["Раздзел 2"].firstMatch.waitForExistence(timeout: 5))
    }

    func testTVTopShelfSelectsAnotherTitle() throws {
        let app = launchFixture()
        app.open(try XCTUnwrap(URL(string: "anibel-net://title/manga/fixture-1")))
        let manga = app.staticTexts["Далёкі бераг"].firstMatch
        XCTAssertTrue(manga.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Раздзел 1"].firstMatch.exists)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        capture("TV Top Shelf manga")
        app.open(try XCTUnwrap(URL(string: "anibel-net://title/cinema/fixture-3")))
        let movie = app.staticTexts["На краі лесу"].firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["episode-drive"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Раздзел 1"].firstMatch.exists)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        capture("TV Top Shelf movie")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["featured-open"].firstMatch.waitForExistence(timeout: 5))
    }

    func testTVDrivePreviewAndDismissal() {
        let app = openTVPage(.catalog)
        let remote = XCUIRemote.shared
        assertFocused(app.buttons["poster-anime:media-0::0"].firstMatch)
        for _ in 0..<3 { remote.press(.right) }
        remote.press(.select)
        let play = app.buttons["Працягнуць"].firstMatch
        assertFocused(play)
        let episode = app.buttons["episode-drive"].firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        XCTAssertTrue((episode.value as? String)?.contains("Google Drive") == true)
        capture("TV Drive title")
        remote.press(.select)
        let back = app.buttons["Назад"].firstMatch
        assertFocused(back)
        XCTAssertTrue(app.staticTexts["Google Drive"].exists)
        XCTAssertFalse(app.otherElements["native-player"].exists)
        capture("TV Drive preview")
        remote.press(.menu)
        XCTAssertTrue(back.waitForNonExistence(timeout: 5))
        assertFocused(play)
        remote.press(.down)
        remote.press(.select)
        assertFocused(back)
        remote.press(.select)
        XCTAssertTrue(back.waitForNonExistence(timeout: 5))
    }

    func testTVEpisodeSelection() {
        let app = openTVPage(.catalog)
        let remote = XCUIRemote.shared
        assertFocused(app.buttons["poster-anime:media-0::0"].firstMatch)
        remote.press(.select)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        XCTAssertTrue(app.buttons["episode-episode-1"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.segmentedControls["episode-version"].firstMatch.exists)
        XCTAssertFalse(app.buttons["all-episodes"].firstMatch.exists)
        remote.press(.down)
        assertFocused(app.buttons["episode-episode-1"].firstMatch)
        remote.press(.right)
        let second = app.buttons["episode-episode-2"].firstMatch
        assertFocused(second)
        capture("TV Episode selection")
        remote.press(.select)
        let player = app.otherElements["native-player"]
        XCTAssertTrue(player.waitForExistence(timeout: 15))
        remote.press(.menu)
        XCTAssertTrue(player.waitForNonExistence(timeout: 5))
        // After AVKit closes, the accessibility focus flag can lag behind the remote.
        // Moving one place from episode 2 must reach episode 3.
        remote.press(.right)
        assertFocused(app.buttons["episode-episode-3"].firstMatch)
        remote.press(.left)
        remote.press(.left)
        assertFocused(app.buttons["episode-episode-1"].firstMatch)
    }

    func testTVEpisodeVersionSwitch() {
        let app = openTVPage(.home)
        let remote = XCUIRemote.shared
        assertFocused(app.buttons["featured-open"].firstMatch)
        remote.press(.down)
        remote.press(.right)
        assertFocused(app.buttons["poster-anime:media-1:SUB:2"].firstMatch)
        remote.press(.select)
        assertFocused(app.buttons["Працягнуць"].firstMatch)
        let sub = app.buttons["episode-episode-2"].firstMatch
        let dub = app.buttons["episode-dub-1"].firstMatch
        XCTAssertTrue(sub.waitForExistence(timeout: 5))
        capture("TV Both episode versions")
        remote.press(.down)
        capture("TV Version focus")
        remote.press(.left)
        XCTAssertTrue(dub.waitForExistence(timeout: 5))
        XCTAssertFalse(sub.exists)
        capture("TV Dub selected")
        remote.press(.right)
        XCTAssertTrue(sub.waitForExistence(timeout: 5))
        XCTAssertFalse(dub.exists)
        remote.press(.down)
        assertFocused(app.buttons["episode-episode-1"].firstMatch)
    }

    func testTVUpdateRows() {
        let app = openTVPage(.home)
        let remote = XCUIRemote.shared
        assertFocused(app.buttons["featured-open"].firstMatch)
        XCTAssertTrue(app.staticTexts["home-section-SUB"].firstMatch.waitForExistence(timeout: 5))
        remote.press(.down)
        let first = app.buttons["poster-anime:media-0:SUB:1"].firstMatch
        assertFocused(first)
        let label = first.value as? String ?? ""
        XCTAssertTrue(label.contains("таму"), label)
        XCTAssertTrue(label.contains("Серыя 1"), label)
        XCTAssertFalse(label.contains("Субцітры"), label)
        capture("TV Update times")
        for _ in 0..<12 { remote.press(.right) }
        assertFocused(app.buttons["poster-anime:media-0:SUB:13"].firstMatch)
        capture("TV Scrolled updates")
        remote.press(.down)
        let next = app.buttons.matching(NSPredicate(format: "identifier CONTAINS ':DUB:' AND hasFocus == YES"))
        XCTAssertTrue(next.firstMatch.waitForExistence(timeout: 5))
    }

    func testTVRemotePlayback() {
        let app = openTVPage(.home)
        let remote = XCUIRemote.shared
        let featured = app.buttons["featured-open"].firstMatch
        assertFocused(featured)
        let focused = app.buttons.matching(NSPredicate(format: "identifier == 'featured-open' AND hasFocus == YES")).firstMatch
        remote.press(.right)
        XCTAssertEqual(focused.value as? String, "Далёкі бераг")
        remote.press(.left)
        XCTAssertEqual(focused.value as? String, "Горад пасля дажджу")
        capture("TV Featured")
        remote.press(.select)
        let play = app.buttons["Працягнуць"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(play.hasFocus)
        remote.press(.select)
        let player = app.otherElements["native-player"]
        XCTAssertTrue(player.waitForExistence(timeout: 15))
        XCTAssertEqual(player.frame, app.windows.firstMatch.frame)
        XCTAssertTrue(player.staticTexts["Горад пасля дажджу"].waitForExistence(timeout: 5))
        capture("TV Playing")
        remote.press(.playPause)
        let subtitles = player.cells["Субцітры"]
        XCTAssertTrue(subtitles.waitForExistence(timeout: 5))
        XCTAssertFalse(player.cells["Subtitles"].exists)
        XCTAssertEqual(player.cells.matching(identifier: "Субцітры").count, 1)
        remote.press(.up)
        XCTAssertTrue(subtitles.hasFocus)
        remote.press(.select)
        let off = app.cells["Без субцітраў"].firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells.matching(NSPredicate(format: "label ENDSWITH 'Anibel.Net'")).firstMatch.exists)
        capture("TV Subtitles")
        remote.press(.menu)
        XCTAssertTrue(off.waitForNonExistence(timeout: 5))
        remote.press(.right)
        assertFocused(player.cells["Якасць"])
        remote.press(.select)
        let low = app.cells["180p"].firstMatch
        XCTAssertTrue(low.waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells["360p"].firstMatch.exists)
        remote.press(.down)
        remote.press(.down)
        remote.press(.select)
        XCTAssertTrue(low.waitForNonExistence(timeout: 5))
        remote.press(.select)
        let selected = app.cells.matching(NSPredicate(format: "label ENDSWITH '180p' AND hasFocus == YES")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        capture("TV Selected quality")
        remote.press(.menu)
        XCTAssertTrue(low.waitForNonExistence(timeout: 5))
        remote.press(.right)
        assertFocused(player.cells["Anime4K"])
        remote.press(.select)
        let enable = app.cells["Anime4K 2×"].firstMatch
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells["Anime4K 4×"].firstMatch.exists)
        remote.press(.down)
        remote.press(.select)
        XCTAssertTrue(enable.waitForNonExistence(timeout: 5))
        remote.press(.select)
        let active = app.cells.matching(NSPredicate(format: "label ENDSWITH 'Anime4K 2×' AND hasFocus == YES")).firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 5))
        capture("TV Anime4K")
        remote.press(.menu)
        XCTAssertTrue(enable.waitForNonExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(player.waitForNonExistence(timeout: 5))
        XCTAssertTrue(play.waitForExistence(timeout: 5))
    }
    #else
    func testPlayerControlsAfterRotation() {
        let app = launchFixture()
        app.buttons["featured-open"].firstMatch.tap()
        let play = app.buttons["Працягнуць"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        let window = app.windows.firstMatch
        let inset = app.navigationBars.firstMatch.frame.minY - window.frame.minY
        play.tap()
        let pause = app.buttons["player-play-pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 20))
        pause.tap()
        for (orientation, name) in [(UIDeviceOrientation.portrait, "portrait"), (.landscapeLeft, "landscape left"), (.landscapeRight, "landscape right")] {
            XCUIDevice.shared.orientation = orientation
            let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (window.frame.width > window.frame.height) == orientation.isLandscape
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 5), .completed)
            capture("Player " + name)
            let bounds = window.frame
            XCTAssertEqual(app.otherElements["native-player"].frame, bounds)
            let close = app.buttons["Закрыць"]
            let volume = app.sliders["Гучнасць"]
            let timeline = app.sliders["player-timeline"]
            let airPlay = app.buttons["AirPlay"]
            XCTAssertTrue(airPlay.isEnabled)
            let controls = [close, volume, airPlay, pause, timeline, app.buttons["player-subtitles"],
                            app.buttons["player-quality"], app.buttons["Хуткасць"]]
            XCTAssertFalse(app.buttons["Інфармацыя"].exists)
            for control in controls {
                XCTAssertTrue(control.isHittable)
                XCTAssertTrue(bounds.contains(control.frame))
            }
            XCTAssertEqual(pause.frame.midY, bounds.midY, accuracy: 24)
            XCTAssertLessThanOrEqual(airPlay.frame.maxX, volume.frame.minX)
            XCTAssertLessThanOrEqual(pause.frame.maxY, timeline.frame.minY)
            if orientation.isLandscape {
                // Phones with a sensor cutout reserve the portrait top inset on both sides.
                let side = inset > 20 ? inset : 0
                XCTAssertGreaterThanOrEqual(close.frame.minX, bounds.minX + side)
                XCTAssertLessThanOrEqual(volume.frame.maxX, bounds.maxX - side)
            } else {
                XCTAssertGreaterThanOrEqual(close.frame.minY, bounds.minY + inset)
                XCTAssertGreaterThanOrEqual(volume.frame.minY, bounds.minY + inset)
            }
        }
        let quality = app.buttons["player-quality"]
        quality.tap()
        let limit = app.buttons["180p"].firstMatch
        XCTAssertTrue(limit.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["360p"].firstMatch.exists)
        limit.tap()
        XCTAssertTrue(limit.waitForNonExistence(timeout: 5))
        quality.tap()
        XCTAssertTrue(limit.waitForExistence(timeout: 5))
        capture("Player selected quality")
        app.buttons["Anime4K"].firstMatch.tap()
        let enhance = app.buttons["Anime4K 4×"].firstMatch
        XCTAssertTrue(enhance.waitForExistence(timeout: 4))
        for label in ["Выключана", "Anime4K 2×", "2× · Дэталі", "2× · Рэзкасць", "Anime4K 4×"] {
            XCTAssertTrue(app.buttons[label].firstMatch.isHittable, label)
        }
        capture("Player Anime4K")
        enhance.tap()
        XCTAssertTrue(enhance.waitForNonExistence(timeout: 5))
        quality.tap()
        XCTAssertTrue(limit.waitForExistence(timeout: 5))
        app.buttons["Аўтаматычна"].firstMatch.tap()
        XCTAssertTrue(limit.waitForNonExistence(timeout: 5))
        app.buttons["Закрыць"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 5))
    }

    func testPhoneCommentsAndGuestRating() {
        let app = launchFixture()
        app.buttons["featured-open"].firstMatch.tap()
        let rating = app.buttons["title-rating"].firstMatch
        XCTAssertTrue(rating.waitForExistence(timeout: 8))
        capture("Phone Social actions")
        rating.tap()
        XCTAssertTrue(app.secureTextFields["Пароль"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Закрыць"].tap()
        let comments = app.buttons["title-comments"].firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 6))
        if !comments.isHittable { app.swipeUp() }
        comments.tap()
        XCTAssertTrue(app.buttons["comment-login"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Чакаем працяг."].firstMatch.waitForExistence(timeout: 5))
        capture("Phone Comment thread")
    }

    func testPhoneRatingAndComment() {
        let app = launchFixture()
        app.buttons["featured-open"].firstMatch.tap()
        let rating = app.buttons["title-rating"].firstMatch
        XCTAssertTrue(rating.waitForExistence(timeout: 8))
        rating.tap()
        let username = app.textFields["Імя карыстальніка"].firstMatch
        XCTAssertTrue(username.waitForExistence(timeout: 5))
        username.tap()
        username.typeText("viewer")
        let password = app.secureTextFields["Пароль"].firstMatch
        password.tap()
        password.typeText("fixture")
        app.buttons["Увайсці"].firstMatch.tap()
        if app.buttons["Закрыць"].firstMatch.waitForExistence(timeout: 2) {
            app.buttons["Закрыць"].firstMatch.tap()
        }
        XCTAssertTrue(rating.waitForExistence(timeout: 6))
        rating.tap()
        let score = app.buttons["rate-9"].firstMatch
        XCTAssertTrue(score.waitForExistence(timeout: 5))
        capture("Phone Rating menu")
        score.tap()
        XCTAssertTrue(rating.wait(for: \.label, toEqual: "9 / 10", timeout: 5))
        let comments = app.buttons["title-comments"].firstMatch
        if !comments.isHittable { app.swipeUp() }
        comments.tap()
        let reply = app.buttons["reply-1"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()
        let text = app.textFields["comment-input"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.tap()
        text.typeText("Thank you")
        capture("Phone Reply")
        app.buttons["comment-send"].firstMatch.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
    }

    func testPhoneCreditsAndAutomaticPaging() {
        let app = launchFixture()
        app.buttons["featured-open"].firstMatch.tap()
        let info = app.buttons["detail-summary"]
        XCTAssertTrue(info.waitForExistence(timeout: 8))
        info.tap()
        let credit = app.buttons["credit-translators:Перакладчык"].firstMatch
        XCTAssertTrue(credit.waitForExistence(timeout: 5))
        for _ in 0..<4 {
            if credit.isHittable { break }
            app.swipeUp()
        }
        capture("Phone translation credits")
        credit.tap()
        let filters = app.buttons["catalog-filters"]
        XCTAssertTrue(filters.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Горад пасля дажджу"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Далёкі бераг"].firstMatch.exists)
        capture("Phone translator catalog")
        back(app)
        back(app)
        app.buttons["Каталог"].tap()
        XCTAssertTrue(app.staticTexts["Горад пасля дажджу"].firstMatch.waitForExistence(timeout: 6))
        capture("Phone catalog page one")
        let last = app.staticTexts["Тайтл 32"].firstMatch
        for _ in 0..<16 {
            if last.exists && last.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(last.isHittable)
        XCTAssertFalse(app.buttons["Паказаць яшчэ"].exists)
        capture("Phone last page")
    }

    func testBrowseAndSearch() {
        let app = launchFixture()
        capture("iPhone home")
        app.buttons["featured-open"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Серыі"].waitForExistence(timeout: 10))
        capture("Title artwork and actions")
        app.buttons["detail-summary"].tap()
        XCTAssertTrue(app.staticTexts["Fixture Studio"].waitForExistence(timeout: 5))
        capture("Title information sheet")
        app.buttons["Закрыць"].tap()
        XCTAssertTrue(app.staticTexts["Серыі"].waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)))
        XCTAssertTrue(app.buttons["episode-episode-1"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["10 с"].firstMatch.waitForExistence(timeout: 5))
        capture("Player API episode artwork")
        back(app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.55)))
        let section = app.buttons["home-section-SUB"]
        for _ in 0..<3 {
            if section.isHittable { break }
            if section.exists, section.frame.midY < app.frame.midY { app.swipeDown() }
            else { app.swipeUp() }
        }
        XCTAssertTrue(section.isHittable)
        capture("Android style update rows")
        section.tap()
        XCTAssertTrue(app.staticTexts["Горад пасля дажджу"].firstMatch.waitForExistence(timeout: 10))
        back(app)
        app.buttons["Каталог"].tap()
        XCTAssertTrue(app.segmentedControls["catalog-types"].waitForExistence(timeout: 5))
        app.segmentedControls["catalog-types"].buttons["Кіно"].tap()
        XCTAssertTrue(app.segmentedControls["catalog-types"].buttons["Кіно"].isSelected)
        app.buttons["catalog-filters"].tap()
        XCTAssertTrue(app.buttons["filter-year"].waitForExistence(timeout: 5))
        capture("Catalog filter sheet")
        app.buttons["filter-year"].tap()
        app.buttons["filter-option-year-2025"].tap()
        back(app)
        app.buttons["filters-done"].tap()
        XCTAssertTrue(app.staticTexts["Пакуль нічога няма"].waitForExistence(timeout: 5))
        app.buttons["catalog-filters"].tap()
        app.buttons["filters-clear"].tap()
        app.buttons["filters-done"].tap()
        XCTAssertTrue(app.staticTexts["Горад пасля дажджу"].firstMatch.waitForExistence(timeout: 5))
        capture("Catalog poster bounds with mixed image sizes")
        app.segmentedControls["catalog-types"].buttons["Манга"].tap()
        app.staticTexts["Горад пасля дажджу"].firstMatch.tap()
        XCTAssertTrue(app.buttons["title-status"].waitForExistence(timeout: 10))
        app.buttons["Працягнуць"].tap()
        XCTAssertTrue(app.navigationBars["Раздзел 1"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Закрыць"].exists)
        capture("Full screen manga reader")
        app.swipeUp()
        app.buttons["Наступны раздзел"].tap()
        XCTAssertTrue(app.navigationBars["Раздзел 2"].waitForExistence(timeout: 5))
        back(app)
        back(app)
        app.buttons["Пошук"].tap()
        let genre = app.buttons["search-genre-drama"]
        XCTAssertTrue(genre.waitForExistence(timeout: 10))
        capture("Search genre grid")
        genre.tap()
        XCTAssertTrue(app.staticTexts["Горад пасля дажджу"].firstMatch.waitForExistence(timeout: 10))
        back(app)
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Горад\n")
        XCTAssertTrue(app.staticTexts["Горад пасля дажджу"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Мая калекцыя"].tap()
        XCTAssertTrue(app.staticTexts["Ваша калекцыя"].waitForExistence(timeout: 5))
        app.buttons["Уліковы запіс"].tap()
        app.buttons["Налады ўліковага запісу"].tap()
        XCTAssertTrue(app.secureTextFields["Пароль"].waitForExistence(timeout: 5))
        capture("Account settings sheet")
        app.buttons["Закрыць"].tap()
    }
    private func back(_ app: XCUIApplication) {
        let button = app.buttons["BackButton"].firstMatch
        if button.exists { button.tap() }
        else { app.navigationBars.buttons.element(boundBy: 0).tap() }
    }
    #endif
}
