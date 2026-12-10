import Foundation
import Testing
@testable import PaintDropCore

private final class HeavyDummyCommand: Command, @unchecked Sendable {
    let name: String
    let origin: Origin = .user
    let estimatedMemoryBytes: Int
    let record: CommandRecord

    init(name: String, bytes: Int) {
        self.name = name
        self.estimatedMemoryBytes = bytes
        self.record = CommandRecord(payload: .removeLayer(layerID: UUID()))
    }

    func apply(_ doc: inout Document, _ store: TileStorage) throws {}
    func undo(_ doc: inout Document, _ store: TileStorage) throws {}
}

@Suite("Command Stack and History")
struct CommandHistoryTests {
    @Test func addRemoveReorderAndPropertyRoundTrip() throws {
        let store = InMemoryTileStorage()
        let bg = Layer(name: "Background")
        var doc = Document(
            size: PixelSize(width: 512, height: 512),
            layers: LayerTree(nodes: [.layer(bg)])
        )
        let original = doc
        let history = History()

        // 1. Add layer
        let fg = Layer(name: "Foreground")
        try history.execute(AddLayerCommand(node: .layer(fg)), on: &doc, store: store)
        #expect(doc.layers.count == 2)

        // 2. Reorder layer
        try history.execute(ReorderLayerCommand(layerID: fg.id, to: 0), on: &doc, store: store)
        #expect(doc.layers.nodes.map(\.id) == [fg.id, bg.id])

        // 3. Set properties
        try history.execute(
            SetLayerPropertyCommand(layerID: fg.id, property: .opacity(0.4)),
            on: &doc,
            store: store
        )
        try history.execute(
            SetLayerPropertyCommand(layerID: fg.id, property: .blendMode(.multiply)),
            on: &doc,
            store: store
        )
        try history.execute(
            SetLayerPropertyCommand(layerID: fg.id, property: .visible(false)),
            on: &doc,
            store: store
        )
        try history.execute(
            SetLayerPropertyCommand(layerID: fg.id, property: .name("Renamed")),
            on: &doc,
            store: store
        )

        let updatedFG = doc.layers.layer(withID: fg.id)
        #expect(updatedFG?.opacity == 0.4)
        #expect(updatedFG?.blendMode == .multiply)
        #expect(updatedFG?.visible == false)
        #expect(updatedFG?.name == "Renamed")

        // 4. Remove layer
        try history.execute(RemoveLayerCommand(layerID: fg.id), on: &doc, store: store)
        #expect(doc.layers.count == 1)
        let afterAllCommands = doc

        // Undo everything back to original
        while history.canUndo {
            try history.undo(on: &doc, store: store)
        }
        #expect(doc == original)
        #expect(history.undoCount == 0)
        #expect(history.redoCount == 7)

        // Redo everything back to final state
        while history.canRedo {
            try history.redo(on: &doc, store: store)
        }
        #expect(doc == afterAllCommands)
        #expect(history.undoCount == 7)
        #expect(history.redoCount == 0)
    }

    @Test func historyCapByMemoryEvictsOldest() throws {
        let store = InMemoryTileStorage()
        var doc = Document(size: PixelSize(width: 256, height: 256))
        let history = History(memoryCapBytes: 1_000)

        try history.execute(HeavyDummyCommand(name: "A", bytes: 400), on: &doc, store: store)
        try history.execute(HeavyDummyCommand(name: "B", bytes: 400), on: &doc, store: store)
        #expect(history.undoCount == 2)
        #expect(history.totalMemoryBytes == 800)

        // Adding C pushes total to 1200 > 1000, so A must be evicted.
        try history.execute(HeavyDummyCommand(name: "C", bytes: 400), on: &doc, store: store)
        #expect(history.undoCount == 2)
        #expect(history.undoEntries.map(\.name) == ["B", "C"])
        #expect(history.totalMemoryBytes == 800)

        // Even a single command larger than the cap is kept as the latest undoable action.
        try history.execute(HeavyDummyCommand(name: "Huge", bytes: 5_000), on: &doc, store: store)
        #expect(history.undoCount == 1)
        #expect(history.undoEntries.map(\.name) == ["Huge"])
    }

    @Test func commandRecordEncodesVersionAndOrigin() throws {
        let layerID = UUID()
        let cmd = SetLayerPropertyCommand(
            layerID: layerID,
            property: .blendMode(.overlay),
            origin: .ai(agent: "companion")
        )
        let record = cmd.record
        #expect(record.version == CommandRecord.currentVersion)
        #expect(record.origin == .ai(agent: "companion"))

        let encoded = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(CommandRecord.self, from: encoded)
        #expect(decoded == record)
    }
}
