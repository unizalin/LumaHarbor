import EditorCore
import UIKit

@MainActor
enum PadNightSkyActivity {
    static func make() -> NightSkyBackgroundWork {
        let app = UIApplication.shared
        var previousIdleTimer = false
        return NightSkyBackgroundWork(
            begin: { expire in
                let id = app.beginBackgroundTask(withName: "Night sky") {
                    MainActor.assumeIsolated { expire() }
                }
                guard id != .invalid else { return nil }
                return { app.endBackgroundTask(id) }
            },
            keepAwake: { isWorking in
                if isWorking { previousIdleTimer = app.isIdleTimerDisabled }
                app.isIdleTimerDisabled = isWorking || previousIdleTimer
            }
        )
    }
}
