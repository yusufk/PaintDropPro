import Foundation
import Metal
import Testing
@testable import PaintDropCore
@testable import PaintDropRender

@Suite("Metal TileTexturePool")
struct TileTexturePoolTests {
    @Test func sparseAllocationUsesOnlyTouchedTilesFor4KLayer() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let pool = try TileTexturePool()
        let size = PixelSize(width: 3840, height: 2160)

        // Creating an empty 4K layer allocates zero GPU tiles.
        var sparseStore = pool.makeLayerTileStore(size: size, fillColor: nil)
        #expect(sparseStore.isEmpty)
        #expect(pool.allocatedTileCount == 0)

        // Touching 2 tiles allocates only 2 tiles out of 135 possible 4K tiles.
        let t1 = pool.allocateFilledTile(color: ColorRGBA(r: 0.25, g: 0.5, b: 0.75, a: 1.0))
        let t2 = pool.allocateEmptyTile()
        sparseStore[TileCoord(x: 0, y: 0)] = t1
        sparseStore[TileCoord(x: 14, y: 8)] = t2

        #expect(sparseStore.count == 2)
        #expect(pool.allocatedTileCount == 2)

        // Verify texture format and dimensions
        let tex = try #require(pool.texture(for: t1))
        #expect(tex.pixelFormat == .rgba16Float)
        #expect(tex.width == 256)
        #expect(tex.height == 256)

        // Verify clone copies pixel contents accurately
        let cloned = try #require(pool.cloneTile(t1))
        #expect(pool.allocatedTileCount == 3)
        let origBytes = try #require(pool.readTileData(t1))
        let cloneBytes = try #require(pool.readTileData(cloned))
        #expect(origBytes == cloneBytes)

        // Release returns texture to free pool for reuse
        pool.releaseTile(cloned)
        #expect(pool.allocatedTileCount == 2)
        #expect(pool.pooledFreeCount == 1)

        let reused = pool.allocateEmptyTile()
        #expect(pool.allocatedTileCount == 3)
        #expect(pool.pooledFreeCount == 0)
        pool.releaseTile(reused)
    }
}
