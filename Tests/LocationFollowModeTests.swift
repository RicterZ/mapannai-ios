import XCTest
import Combine
@testable import MapAnNai
final class LocationFollowModeTests: XCTestCase {
    @MainActor func testThreeClicksAndMapInteractionReset() {
        let store = AppStore(settings: Settings(), demo: true)
        XCTAssertEqual(store.locationMode.symbol, "location")
        store.cycleLocationMode(); XCTAssertEqual(store.locationMode, .centered)
        store.cycleLocationMode(); XCTAssertEqual(store.locationMode, .heading)
        XCTAssertEqual(store.locationMode.symbol, "location.fill")
        store.cycleLocationMode(); XCTAssertEqual(store.locationMode, .centered)
        XCTAssertEqual(store.locationMode.symbol, "location")
        store.noteMapInteraction(); XCTAssertEqual(store.locationMode, .idle)
    }
    @MainActor func testRepeatedMapInteractionDoesNotEmitSpuriousObjectWillChange() {
        let store = AppStore(settings: Settings(), demo: true)
        if let trip = store.trips.first, let day = trip.days.first {
            store.select(trip: trip, day: day, focus: false)
            store.beginDayMapBrowsing(focus: false)
        }
        store.cycleLocationMode()
        var changeCount = 0
        let cancellable = store.objectWillChange.sink { changeCount += 1 }
        defer { cancellable.cancel() }

        store.noteMapInteraction()
        XCTAssertGreaterThan(changeCount, 0)
        XCTAssertEqual(store.locationMode, .idle)
        XCTAssertFalse(store.dayMapCameraFollowing)

        let baseline = changeCount
        for _ in 0..<100 {
            store.noteMapInteraction()
            store.stopLocationFollowing()
            store.noteDayMapTransform()
        }
        XCTAssertEqual(changeCount, baseline, "Repeated map pan/touch interactions must not trigger SwiftUI invalidations when state is unchanged")
    }
    @MainActor func testDayMapNumbersMatchesSingleLookup() {
        let store = AppStore(settings: Settings(), demo: true)
        guard let trip = store.trips.first, let day = trip.days.first else {
            XCTFail("Expected demo trip and day")
            return
        }
        store.select(trip: trip, day: day, focus: false)
        store.beginDayMapBrowsing(focus: false)
        let batch = store.dayMapNumbers
        XCTAssertFalse(batch.isEmpty)
        for marker in store.markers {
            XCTAssertEqual(batch[marker.id], store.dayMapNumber(for: marker.id))
        }
    }
    @MainActor func testUserDirectionRefreshSkipsWorkWhenHeadingUnavailable() {
        let indicator = UserDirectionIndicator()
        var lookupCount = 0
        indicator.attach(toAnnotation: {
            lookupCount += 1
            return nil
        }, bearing: { 0 })
        for _ in 0..<60 { indicator.refresh() }
        XCTAssertEqual(lookupCount, 0, "refresh() should short-circuit before querying annotation views when heading is unavailable")
        indicator.stop()
    }
    func testPinchAndRotationDoNotBecomePanWhenOneFingerLifts() {
        do {
            var policy = LocationGesturePolicy()
            XCTAssertEqual(policy.update(active: true, transform: false, singlePanDistance: 0), .none)
            XCTAssertEqual(policy.update(active: true, transform: true, singlePanDistance: 20), .none)
            XCTAssertEqual(policy.update(active: true, transform: false, singlePanDistance: 40), .none)
            XCTAssertEqual(policy.update(active: false, transform: false, singlePanDistance: nil), .transformEnded)
            XCTAssertEqual(policy.update(active: true, transform: false, singlePanDistance: 12), .pan)
            XCTAssertEqual(policy.update(active: true, transform: false, singlePanDistance: 20), .none)
        }
    }
    func testSmallFingerMovementDoesNotStopTracking() {
        var policy = LocationGesturePolicy()
        XCTAssertEqual(policy.update(active: true, transform: false, singlePanDistance: 4), .none)
        XCTAssertEqual(policy.update(active: true, transform: false, singlePanDistance: 8), .pan)
    }
}
