import Foundation
import RawProcessingCore
import XCTest
@testable import LumaHarborApp

@MainActor
final class MacSkyModelLifecycleTests: XCTestCase {
    func testStartingLifecycleTwiceInstallsOneMonitorWithoutLoading() {
        let releases = LockedValue(0)
        let lifecycle = MacSkyModelLifecycle(release: { releases.withLock { $0 += 1 } })
        lifecycle.start()
        lifecycle.start()
        XCTAssertEqual(lifecycle.monitorStartCount, 1)
        XCTAssertFalse(lifecycle.isUnderPressure)
        XCTAssertEqual(releases.value, 0)
        lifecycle.stop()
    }

    func testCompletedReleaseAllowsASecondPressureRelease() async {
        let releases = LockedValue(0)
        let lifecycle = MacSkyModelLifecycle(release: { releases.withLock { $0 += 1 } })
        lifecycle.start()
        lifecycle.handle(.warning)
        lifecycle.handle(.critical)
        await waitUntil { releases.value == 1 }
        lifecycle.handle(.warning)
        lifecycle.handle(.critical)
        await waitUntil { releases.value == 2 }
        XCTAssertTrue(lifecycle.isUnderPressure)
        lifecycle.stop()
    }

    func testNormalPressureDoesNotStartAnotherLoad() async {
        let releases = LockedValue(0)
        let lifecycle = MacSkyModelLifecycle(release: { releases.withLock { $0 += 1 } })
        lifecycle.start()
        lifecycle.handle(.warning)
        await waitUntil { releases.value == 1 }
        lifecycle.handle(.normal)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(releases.value, 1)
        XCTAssertFalse(lifecycle.isUnderPressure)
        lifecycle.stop()
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for lifecycle state")
    }
}

private final class LockedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    @discardableResult
    func withLock<Result>(_ update: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return update(&stored)
    }
}
