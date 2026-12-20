import Foundation
import RawProcessingCore

/// Owns the one macOS sky-model lifecycle for the whole application.
///
/// The lifecycle is app-scoped and only owns memory-pressure release.
@MainActor
final class MacSkyModelLifecycle {
    enum Pressure: Equatable {
        case normal
        case warning
        case critical
    }

    private let releaseOperation: @Sendable () async -> Void
    private var releaseTask: Task<Void, Never>?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var monitorGeneration: UInt64 = 0
    private var releaseGeneration: UInt64 = 0
    private(set) var isUnderPressure = false
    private(set) var monitorStartCount = 0
    var onPressure: ((Pressure) -> Void)?

    init(
        release: @escaping @Sendable () async -> Void = {
            await SkyMaskStore.shared.releaseModelCaches()
        }
    ) {
        self.releaseOperation = release
    }

    func start() {
        guard pressureSource == nil else { return }
        monitorGeneration &+= 1
        let monitorToken = monitorGeneration
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let data = self.pressureSource?.data ?? []
                let pressure: Pressure
                if data.contains(.critical) {
                    pressure = .critical
                } else if data.contains(.warning) {
                    pressure = .warning
                } else {
                    pressure = .normal
                }
                self.handle(pressure, monitorToken: monitorToken)
            }
        }
        source.resume()
        pressureSource = source
        monitorStartCount += 1
    }

    func stop() {
        monitorGeneration &+= 1
        pressureSource?.cancel()
        pressureSource = nil
        releaseGeneration &+= 1
        releaseTask?.cancel()
        releaseTask = nil
    }

    func handle(_ pressure: Pressure) {
        handle(pressure, monitorToken: monitorGeneration)
    }

    private func handle(_ pressure: Pressure, monitorToken: UInt64) {
        guard monitorToken == monitorGeneration else { return }
        switch pressure {
        case .warning, .critical:
            onPressure?(pressure)
            isUnderPressure = true
            if releaseTask == nil {
                releaseGeneration &+= 1
                let releaseToken = releaseGeneration
                releaseTask = Task { [weak self, releaseOperation] in
                    await releaseOperation()
                    self?.finishRelease(token: releaseToken)
                }
            }
        case .normal:
            isUnderPressure = false
        }
    }

    private func finishRelease(token: UInt64) {
        guard token == releaseGeneration else { return }
        releaseTask = nil
    }

    deinit {
        pressureSource?.cancel()
    }
}
