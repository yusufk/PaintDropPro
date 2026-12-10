import Foundation

/// Undo/redo command stack capped by estimated memory usage rather than entry count.
public final class History: @unchecked Sendable {
    public var memoryCapBytes: Int

    private var undoStack: [any Command] = []
    private var redoStack: [any Command] = []

    public init(memoryCapBytes: Int = 256 * 1024 * 1024) {
        self.memoryCapBytes = max(0, memoryCapBytes)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }

    public var undoEntries: [any Command] { undoStack }
    public var redoEntries: [any Command] { redoStack }

    public var totalMemoryBytes: Int {
        undoStack.reduce(0) { $0 + $1.estimatedMemoryBytes }
            + redoStack.reduce(0) { $0 + $1.estimatedMemoryBytes }
    }

    public func execute(
        _ command: any Command,
        on doc: inout Document,
        store: TileStorage
    ) throws {
        try command.apply(&doc, store)
        recordApplied(command, store: store)
    }

    /// Records a command whose effects were already applied interactively (such as a live brush stroke).
    public func recordApplied(_ command: any Command, store: TileStorage) {
        clearRedo(store: store)
        undoStack.append(command)
        enforceMemoryCap(store: store)
    }

    @discardableResult
    public func undo(on doc: inout Document, store: TileStorage) throws -> Bool {
        guard let command = undoStack.popLast() else {
            return false
        }
        try command.undo(&doc, store)
        redoStack.append(command)
        return true
    }

    @discardableResult
    public func redo(on doc: inout Document, store: TileStorage) throws -> Bool {
        guard let command = redoStack.popLast() else {
            return false
        }
        try command.apply(&doc, store)
        undoStack.append(command)
        return true
    }

    public func clear(store: TileStorage) {
        for cmd in undoStack {
            cmd.discardRetainedTiles(isApplied: true, store)
        }
        undoStack.removeAll()
        clearRedo(store: store)
    }

    private func clearRedo(store: TileStorage) {
        for cmd in redoStack {
            cmd.discardRetainedTiles(isApplied: false, store)
        }
        redoStack.removeAll()
    }

    private func enforceMemoryCap(store: TileStorage) {
        guard memoryCapBytes > 0 else { return }
        // Always retain at least the most recent command so the user can undo their last action.
        while undoStack.count > 1 && totalMemoryBytes > memoryCapBytes {
            let evicted = undoStack.removeFirst()
            evicted.discardRetainedTiles(isApplied: true, store)
        }
    }
}
