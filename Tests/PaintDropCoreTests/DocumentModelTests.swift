import Foundation
import Testing
@testable import PaintDropCore

@Suite("Document and LayerTree Model")
struct DocumentModelTests {
    @Test func pixelSizeComputesTileGrid() {
        let size = PixelSize(width: 3840, height: 2160)
        #expect(size.tileColumns == 15) // 3840 / 256 = 15
        #expect(size.tileRows == 9)     // ceil(2160 / 256) = 9
    }

    @Test func addRemoveAndReorderLayers() throws {
        var tree = LayerTree()
        let bg = Layer(name: "Background")
        let mid = Layer(name: "Mid")
        let top = Layer(name: "Top")

        try tree.add(.layer(bg))
        try tree.add(.layer(mid))
        try tree.add(.layer(top))

        #expect(tree.count == 3)
        #expect(tree.nodes.map(\.id) == [bg.id, mid.id, top.id])

        // Reorder bottom to top
        try tree.reorder(id: bg.id, to: 2)
        #expect(tree.nodes.map(\.id) == [mid.id, top.id, bg.id])

        // Remove middle
        let removed = try tree.remove(id: top.id)
        #expect(removed.node.id == top.id)
        #expect(removed.index == 1)
        #expect(tree.nodes.map(\.id) == [mid.id, bg.id])
    }

    @Test func layerVisibilityFiltersFlattenedList() throws {
        var tree = LayerTree()
        let l1 = Layer(name: "L1", visible: true, opacity: 1.0)
        let l2 = Layer(name: "L2", visible: true, opacity: 0.5)
        let l3 = Layer(name: "L3", visible: true, opacity: 1.0)
        let group = LayerGroup(name: "G1", visible: true, opacity: 0.5, children: [.layer(l3)])

        try tree.add(.layer(l1))
        try tree.add(.layer(l2))
        try tree.add(.group(group))

        #expect(tree.flattenedVisibleLayers().map(\.id) == [l1.id, l2.id, l3.id])
        #expect(tree.flattenedVisibleLayers().last?.opacity == 0.5)

        try tree.setVisibility(id: l2.id, visible: false)
        #expect(tree.flattenedVisibleLayers().map(\.id) == [l1.id, l3.id])

        try tree.setVisibility(id: group.id, visible: false)
        #expect(tree.flattenedVisibleLayers().map(\.id) == [l1.id])
    }

    @Test func duplicateIDAndInvalidIndexThrow() throws {
        var tree = LayerTree()
        let layer = Layer(name: "One")
        try tree.add(.layer(layer))

        #expect(throws: LayerTreeError.duplicateID(layer.id)) {
            try tree.add(.layer(layer))
        }
        #expect(throws: LayerTreeError.invalidIndex(5)) {
            try tree.add(.layer(Layer(name: "Bad")), at: 5)
        }
        let missingID = UUID()
        #expect(throws: LayerTreeError.nodeNotFound(missingID)) {
            try tree.remove(id: missingID)
        }
    }

    @Test func inMemoryTileStorageLifecycle() {
        let store = InMemoryTileStorage()
        #expect(store.allocatedTileCount == 0)

        let t1 = store.allocateFilledTile(color: .red)
        #expect(store.allocatedTileCount == 1)
        #expect(store.containsTile(t1))
        #expect(store.estimatedMemoryBytes(for: t1) == TileConstants.bytesPerTile)

        let clone = store.cloneTile(t1)
        #expect(clone != nil)
        #expect(store.allocatedTileCount == 2)
        #expect(store.readTileData(t1) == store.readTileData(clone!))

        store.releaseTile(t1)
        #expect(store.allocatedTileCount == 1)
        #expect(!store.containsTile(t1))
        #expect(store.containsTile(clone!))
    }

    @Test func halfFloatRoundTrip() {
        let samples: [Float] = [0.0, 1.0, -1.0, 0.5, 0.25, 0.125, 0.75]
        for v in samples {
            let h = HalfFloat.fromFloat(v)
            let back = HalfFloat.toFloat(h)
            #expect(abs(back - v) < 1e-3)
        }
        #expect(HalfFloat.fromFloat(1.0) == 0x3C00)
        #expect(HalfFloat.fromFloat(0.0) == 0x0000)
    }
}
