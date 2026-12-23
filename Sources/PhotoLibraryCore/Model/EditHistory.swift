import Foundation
import RawProcessingCore

/// Bounded undo/redo over immutable snapshots.
///
/// Snapshots rather than commands: `PhotoAdjustments` is ten `Double`s, so the
/// memory cost is nil and every transition is trivially correct — which matters
/// because spec §13.4 requires undo, redo and reset to be covered by tests.
public struct EditHistory<Value: Equatable>: Equatable {
    private struct Entry: Equatable {
        var value: Value
        var id: UInt64
    }

    private var entry: Entry
    private var nextID: UInt64 = 1
    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []
    public var current: Value { entry.value }
    public var currentEditID: UInt64 { entry.id }
    public var previousEditID: UInt64? { undoStack.last?.id }
    public let limit: Int

    public init(initial: Value, limit: Int = 100) {
        self.entry = Entry(value: initial, id: 0)
        self.limit = max(1, limit)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }

    public func containsEdit(_ id: UInt64) -> Bool {
        entry.id == id || undoStack.contains { $0.id == id } || redoStack.contains { $0.id == id }
    }

    /// Pushes a new value. A no-op when nothing changed, so holding a slider
    /// still at its current value doesn't fill the stack with duplicates.
    @discardableResult
    public mutating func record(_ newValue: Value) -> Bool {
        guard newValue != current else { return false }
        undoStack.append(entry)
        if undoStack.count > limit {
            undoStack.removeFirst(undoStack.count - limit)
        }
        // Any new edit invalidates the redo branch.
        redoStack.removeAll()
        entry = Entry(value: newValue, id: nextID)
        nextID += 1
        return true
    }

    /// Changes the current step instead of adding one, so the ticks of one drag
    /// stay one step. Going back to the value before the step removes it.
    @discardableResult
    public mutating func replaceCurrent(with newValue: Value) -> Bool {
        guard newValue != current else { return false }
        redoStack.removeAll()
        if newValue == undoStack.last?.value {
            entry = undoStack.removeLast()
        } else {
            entry.value = newValue
        }
        return true
    }

    /// Changes steps where they are, by their edit ID. Nothing is added, and
    /// undo and redo stay as they were. Returns `true` when the current step
    /// changed.
    public mutating func rewriteSteps(_ transform: (UInt64, inout Value) -> Void) -> Bool {
        let before = current
        for index in undoStack.indices { transform(undoStack[index].id, &undoStack[index].value) }
        for index in redoStack.indices { transform(redoStack[index].id, &redoStack[index].value) }
        transform(entry.id, &entry.value)
        return current != before
    }

    @discardableResult
    public mutating func undo() -> Value? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(entry)
        entry = previous
        return current
    }

    @discardableResult
    public mutating func redo() -> Value? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(entry)
        entry = next
        return current
    }

    /// Replaces the value without clearing history — used when a save round-trip
    /// or an external change brings in a value the user didn't type.
    public mutating func reset(to value: Value) {
        undoStack.removeAll()
        redoStack.removeAll()
        entry = Entry(value: value, id: nextID)
        nextID += 1
    }
}

extension EditHistory where Value == PhotoAdjustments {
    /// "Reset this photo" — an undoable step back to neutral (spec §6.2).
    @discardableResult
    public mutating func resetToNeutral() -> Bool {
        record(.neutral(using: current.rawRenderingCompatibility))
    }

    @discardableResult
    public mutating func resetAdjustment(_ kind: AdjustmentKind) -> Bool {
        record(current.resetting(kind))
    }

    @discardableResult
    public mutating func setAdjustment(_ kind: AdjustmentKind, to value: Double) -> Bool {
        record(current.setting(kind, to: value))
    }
}
