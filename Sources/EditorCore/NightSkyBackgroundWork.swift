import Foundation

/// Holds one file operation through cancellation and its asynchronous cleanup.
@MainActor
public final class NightSkyBackgroundWork {
    public typealias End = @MainActor () -> Void
    public typealias Begin = @MainActor (_ expire: @escaping End) -> End?

    private let begin: Begin
    private let keepAwake: @MainActor (Bool) -> Void
    private var end: End?
    private var stop: End?
    private var keepsAwake = false
    private var operation: UUID?
    private var expired = false

    public var isRunning: Bool { stop != nil }

    public init(begin: @escaping Begin, keepAwake: @escaping @MainActor (Bool) -> Void) {
        self.begin = begin
        self.keepAwake = keepAwake
    }

    /// The caller starts work only after obtaining the slot. It calls finish
    /// after the writer and any cancellation cleanup have returned.
    @discardableResult
    public func start(keepingAwake: Bool, onExpiration: @escaping End) -> Bool {
        guard !isRunning else { return false }
        let operation = UUID()
        self.operation = operation
        expired = false
        stop = onExpiration
        keepsAwake = keepingAwake
        if keepsAwake { keepAwake(true) }
        let release = begin { [weak self] in self?.expire(operation) }
        if expired { release?() } else { end = release }
        return true
    }

    /// If UIKit could not grant time, stop as soon as the scene backgrounds.
    public func didEnterBackground() {
        guard end == nil, let operation else { return }
        expire(operation)
    }

    public func finish() {
        guard isRunning else { return }
        stop = nil
        operation = nil
        releaseTime()
        if keepsAwake { keepAwake(false) }
        keepsAwake = false
    }

    private func expire(_ operation: UUID) {
        guard self.operation == operation, !expired else { return }
        expired = true
        stop?()
        releaseTime()
    }

    private func releaseTime() {
        let release = end
        end = nil
        release?()
    }
}
