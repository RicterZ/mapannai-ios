import XCTest

final class JourneyGuideUITests: XCTestCase {
    @MainActor func testGuideFooterHasOnlyThreeMatchingActions() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--archive-preview", "--journey-guide-entry-review", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let guide = app.buttons["journey-guide"].firstMatch
        for _ in 0..<12 {
            if guide.exists && guide.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(guide.isHittable)
        XCTAssertFalse(app.buttons["trip-add-place"].exists)
        XCTAssertFalse(app.buttons["journey-place-notes"].exists)
        let edit = app.buttons["journey-edit-trip"].firstMatch
        let addDay = app.buttons["journey-add-day"].firstMatch
        XCTAssertTrue(edit.exists); XCTAssertTrue(addDay.exists)
        let firstDay = app.buttons["journey-day-day-1"].firstMatch
        XCTAssertTrue(firstDay.exists)
        XCTAssertLessThanOrEqual(guide.frame.maxY, edit.frame.minY)
        XCTAssertLessThanOrEqual(edit.frame.maxY, firstDay.frame.minY)
        XCTAssertEqual(edit.frame.midY, addDay.frame.midY, accuracy: 2)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.lifetime = .keepAlways; attachment.name = "导览地图容器与操作行"; add(attachment)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/mapannai-guide-entry-verified.png"))
    }
    @MainActor func testGuideMarkerOpensTripDetailsAndReturnsToMap() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--archive-preview", "--journey-guide-review", "--trip-note-preview", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let marker = app.descendants(matching: .any)["guide-marker-demo-1"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 15))
        marker.tap()
        let close = app.buttons["close-marker-detail"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["今年的活动"].waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["guide-close"].waitForExistence(timeout: 5))
        marker.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        let start = marker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 40)))
        XCTAssertFalse(close.exists, "Dragging from a marker must not open details")
        XCTAssertTrue(app.buttons["guide-close"].exists)
    }
    @MainActor func testGuideUsesInteractiveMapInsteadOfImage() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--archive-preview", "--journey-guide-review", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let map = app.maps.firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        let day = app.buttons["guide-day-filter-day-2"]
        XCTAssertTrue(day.waitForExistence(timeout: 5)); day.tap()
        XCTAssertTrue(day.isSelected)
        XCTAssertTrue(app.maps.firstMatch.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "全程导览 · 原生地图缩放拖动"
        attachment.lifetime = .keepAlways
        add(attachment)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/mapannai-guide-day-verified.png"))
    }

    @MainActor func testGuideToDayDetailAndDayMapRoundTrip() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--archive-preview", "-AppleLanguages", "(zh-Hans)"]
        app.launch()

        let tripCard = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "archive-trip-")).firstMatch
        XCTAssertTrue(tripCard.waitForExistence(timeout: 10))
        tripCard.tap()

        let guide = app.buttons["journey-guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 8))
        guide.tap()

        let openDayDetail = app.buttons["guide-open-day-detail"].firstMatch
        XCTAssertTrue(openDayDetail.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["guide-day-menu"].exists)

        let day2Filter = app.buttons["guide-day-filter-day-2"].firstMatch
        XCTAssertTrue(day2Filter.waitForExistence(timeout: 5))
        day2Filter.tap()

        XCTAssertTrue(openDayDetail.isHittable)
        openDayDetail.tap()

        let mapButton = app.buttons["map-day-map"].firstMatch
        XCTAssertTrue(mapButton.waitForExistence(timeout: 8))
        XCTAssertTrue(mapButton.isHittable)
        let panel = app.otherElements["edge-attached-panel"].firstMatch
        if panel.exists {
            XCTAssertLessThan(panel.frame.height, app.frame.height * 0.65, "Entering from guide should open day detail at half height")
        }
        mapButton.tap()

        let expandButton = app.buttons["day-map-expand"].firstMatch
        XCTAssertTrue(expandButton.waitForExistence(timeout: 8))
        expandButton.tap()

        XCTAssertTrue(mapButton.waitForExistence(timeout: 8))

        // Returning from day detail entered via guide must return to guide (preserving D2 selection).
        let backButton = app.buttons["day-map-back"].firstMatch
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()

        XCTAssertTrue(openDayDetail.waitForExistence(timeout: 8))
        XCTAssertTrue(day2Filter.isSelected)

        let closeGuide = app.buttons["guide-close"].firstMatch
        XCTAssertTrue(closeGuide.waitForExistence(timeout: 5))
        closeGuide.tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 8))
    }

    @MainActor func testIPadGuideOpensAfterSwitchingTrips() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad guide verification")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--archive-preview", "--three-archive-preview", "-AppleLanguages", "(zh-Hans)"]
        app.launch()

        // 1. Landscape: open guide initially, then switch trips multiple times and open guide each time.
        let guide = app.buttons["journey-guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 8), "Initial guide card missing in landscape")
        guide.tap()
        let closeGuide = app.buttons["guide-close"].firstMatch
        XCTAssertTrue(closeGuide.waitForExistence(timeout: 5), "Guide did not open on initial tap")
        closeGuide.tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 5))

        let railTrips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "archive-trip-"))
        let count = min(3, railTrips.count)
        XCTAssertGreaterThanOrEqual(count, 2, "Need at least 2 trips to switch")
        for round in 0..<4 {
            let target = railTrips.element(boundBy: round % count)
            XCTAssertTrue(target.waitForExistence(timeout: 5))
            target.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            let currentGuide = app.buttons["journey-guide"].firstMatch
            XCTAssertTrue(currentGuide.waitForExistence(timeout: 5), "Guide card missing after switch \(round)")
            currentGuide.tap()
            XCTAssertTrue(closeGuide.waitForExistence(timeout: 5), "Guide did not open after landscape switch \(round)")
            closeGuide.tap()
        }

        // 2. Portrait: open a trip, tap guide, close, open another trip, tap guide.
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let portraitTrips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "archive-trip-"))
        for round in 0..<2 {
            let target = portraitTrips.element(boundBy: round % min(2, portraitTrips.count))
            XCTAssertTrue(target.waitForExistence(timeout: 5), "Portrait trip \(round) missing")
            target.tap()
            let detailClose = app.buttons["archive-detail-close"].firstMatch
            XCTAssertTrue(detailClose.waitForExistence(timeout: 5), "Portrait detail did not open on round \(round)")
            let currentGuide = app.buttons["journey-guide"].firstMatch
            XCTAssertTrue(currentGuide.waitForExistence(timeout: 5), "Portrait guide card missing on round \(round)")
            currentGuide.tap()
            XCTAssertTrue(closeGuide.waitForExistence(timeout: 5), "Portrait guide did not open on round \(round)")
            closeGuide.tap()
            XCTAssertTrue(detailClose.waitForExistence(timeout: 5))
            detailClose.tap()
        }
    }
}
