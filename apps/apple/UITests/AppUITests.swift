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
    func testTVRemotePlayback() {
        let app = launchFixture()
        let remote = XCUIRemote.shared
        let featured = app.buttons["featured-open"].firstMatch
        if !featured.hasFocus { remote.press(.down) }
        XCTAssertTrue(featured.hasFocus)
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
        remote.press(.up)
        XCTAssertTrue(subtitles.hasFocus)
        remote.press(.select)
        let off = app.cells["Без субцітраў"].firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 5))
        capture("TV Subtitles")
        remote.press(.menu)
        XCTAssertTrue(off.waitForNonExistence(timeout: 5))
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
            let controls = [close, volume, airPlay, pause, timeline, app.buttons["Субцітры"],
                            app.buttons["Хуткасць"], app.buttons["Інфармацыя"]]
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
        app.buttons["Закрыць"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 5))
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
