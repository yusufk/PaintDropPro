import Foundation
import Metal
import Testing
@testable import PaintDropCore
@testable import PaintDropRender

@Suite("Metal TileCompositor")
struct TileCompositorTests {
    @Test func threeSolidLayersCompositeCorrectly() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let pool = try TileTexturePool(device: device)
        let compositor = try TileCompositor(device: device, commandQueue: pool.commandQueue)

        let size = PixelSize(width: 256, height: 256)
        // Layer 1 (bottom): opaque red (1, 0, 0, 1)
        let l1 = Layer(
            name: "Red",
            opacity: 1.0,
            kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 1, g: 0, b: 0, a: 1)))
        )
        // Layer 2 (middle): opaque green at 50% opacity -> premult result: (0.5, 0.5, 0, 1)
        let l2 = Layer(
            name: "Green",
            opacity: 0.5,
            kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 0, g: 1, b: 0, a: 1)))
        )
        // Layer 3 (top): opaque blue at 50% opacity -> premult result: (0.25, 0.25, 0.5, 1)
        let l3 = Layer(
            name: "Blue",
            opacity: 0.5,
            kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 0, g: 0, b: 1, a: 1)))
        )

        let doc = Document(
            size: size,
            layers: LayerTree(nodes: [.layer(l1), .layer(l2), .layer(l3)])
        )

        compositor.compositeAllTiles(for: doc, pool: pool)
        #expect(compositor.cachedTileCount == 1)

        let pixel = try #require(compositor.readCachedTilePixel(at: TileCoord(x: 0, y: 0), x: 10, y: 10))
        #expect(abs(pixel.r - 0.25) < 0.01)
        #expect(abs(pixel.g - 0.25) < 0.01)
        #expect(abs(pixel.b - 0.50) < 0.01)
        #expect(abs(pixel.a - 1.00) < 0.01)
    }
}
