import XCTest
@testable import EditorCore

@MainActor
final class NightSkyBackgroundWorkTests: XCTestCase {
    func testGrantedTimeKeepsTheSameJobThroughBackgroundAndReturn() {
        var ended = 0
        var stops = 0
        var idleTimer: [Bool] = []
        let activity = NightSkyBackgroundWork(
            begin: { _ in { ended += 1 } }, keepAwake: { idleTimer.append($0) }
        )

        XCTAssertTrue(activity.start(keepingAwake: true, onExpiration: { stops += 1 }))
        activity.didEnterBackground()
        XCTAssertTrue(activity.isRunning)
        XCTAssertFalse(activity.start(keepingAwake: false, onExpiration: { stops += 10 }))
        XCTAssertEqual(stops, 0)
        XCTAssertEqual(ended, 0)
        XCTAssertEqual(idleTimer, [true])

        // The original job is allowed to finish after the scene returns.
        activity.finish()
        XCTAssertFalse(activity.isRunning)
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(idleTimer, [true, false])
    }

    func testExpirationStopsOnceAndKeepsTheSlotUntilCancellationFinishes() throws {
        var expiration: NightSkyBackgroundWork.End?
        var ended = 0
        var stops = 0
        let activity = NightSkyBackgroundWork(
            begin: { expire in
                expiration = expire
                return { ended += 1 }
            },
            keepAwake: { _ in }
        )

        XCTAssertTrue(activity.start(keepingAwake: false, onExpiration: { stops += 1 }))
        let firstExpiration = try XCTUnwrap(expiration)
        firstExpiration()
        activity.didEnterBackground()
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(ended, 1)
        XCTAssertFalse(activity.start(keepingAwake: true, onExpiration: { stops += 10 }))

        activity.finish()
        XCTAssertTrue(activity.start(keepingAwake: false, onExpiration: { stops += 10 }))
        firstExpiration()
        XCTAssertEqual(stops, 1)
        activity.finish()
        XCTAssertEqual(ended, 2)
    }

    func testNoGrantedBackgroundTimeStopsTheWriterOnBackgrounding() {
        var stops = 0
        let activity = NightSkyBackgroundWork(begin: { _ in nil }, keepAwake: { _ in })
        XCTAssertTrue(activity.start(keepingAwake: false, onExpiration: { stops += 1 }))
        XCTAssertEqual(stops, 0)
        activity.didEnterBackground()
        XCTAssertEqual(stops, 1)
        XCTAssertTrue(activity.isRunning)
        activity.finish()
        XCTAssertFalse(activity.isRunning)
    }
}
