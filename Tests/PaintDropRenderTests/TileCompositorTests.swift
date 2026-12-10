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

    @Test func blendModesMatchStandardEquations() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let pool = try TileTexturePool(device: device)
        let compositor = try TileCompositor(device: device, commandQueue: pool.commandQueue)
        let size = PixelSize(width: 256, height: 256)

        // Base colour: (0.25, 0.75, 0.5, 1.0) — exercises both < 0.5 and >= 0.5 branches of overlay
        let baseColor = ColorRGBA(r: 0.25, g: 0.75, b: 0.50, a: 1.0)
        // Top colour: (0.8, 0.4, 0.6, 1.0)
        let topColor = ColorRGBA(r: 0.80, g: 0.40, b: 0.60, a: 1.0)

        let baseStore = pool.makeLayerTileStore(size: size, fillColor: baseColor)
        let topStore = pool.makeLayerTileStore(size: size, fillColor: topColor)

        func composite(mode: BlendMode, opacity: Float) throws -> ColorRGBA {
            let l1 = Layer(name: "Base", opacity: 1.0, blendMode: .normal, kind: .raster(baseStore))
            let l2 = Layer(name: "Top", opacity: opacity, blendMode: mode, kind: .raster(topStore))
            let doc = Document(size: size, layers: LayerTree(nodes: [.layer(l1), .layer(l2)]))
            compositor.invalidateAll()
            compositor.compositeAllTiles(for: doc, pool: pool)
            return try #require(compositor.readCachedTilePixel(at: TileCoord(x: 0, y: 0), x: 0, y: 0))
        }

        // Multiply: (0.25*0.8, 0.75*0.4, 0.5*0.6) = (0.20, 0.30, 0.30)
        let mult = try composite(mode: .multiply, opacity: 1.0)
        #expect(abs(mult.r - 0.20) < 0.01)
        #expect(abs(mult.g - 0.30) < 0.01)
        #expect(abs(mult.b - 0.30) < 0.01)

        // Screen: 1 - (1 - dst)*(1 - src) = (0.85, 0.85, 0.80)
        let scr = try composite(mode: .screen, opacity: 1.0)
        #expect(abs(scr.r - 0.85) < 0.01)
        #expect(abs(scr.g - 0.85) < 0.01)
        #expect(abs(scr.b - 0.80) < 0.01)

        // Overlay:
        // R: dst=0.25 < 0.5 -> 2 * 0.25 * 0.8 = 0.40
        // G: dst=0.75 >= 0.5 -> 1 - 2 * 0.25 * 0.6 = 0.70
        // B: dst=0.50 >= 0.5 -> 1 - 2 * 0.50 * 0.4 = 0.60
        let ovl = try composite(mode: .overlay, opacity: 1.0)
        #expect(abs(ovl.r - 0.40) < 0.01)
        #expect(abs(ovl.g - 0.70) < 0.01)
        #expect(abs(ovl.b - 0.60) < 0.01)

        // Multiply at 50% opacity: lerp(base, mult, 0.5) = (0.225, 0.525, 0.40)
        let multHalf = try composite(mode: .multiply, opacity: 0.5)
        #expect(abs(multHalf.r - 0.225) < 0.01)
        #expect(abs(multHalf.g - 0.525) < 0.01)
        #expect(abs(multHalf.b - 0.400) < 0.01)
    }
}
