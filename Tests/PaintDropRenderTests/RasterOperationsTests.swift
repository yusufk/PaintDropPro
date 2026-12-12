import Foundation
import Metal
import Testing
@testable import PaintDropCore
@testable import PaintDropRender

@Suite("M1 ImageIO and RasterOperations")
struct RasterOperationsTests {
    @Test func pngRoundTripAndTransforms() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let pool = try TileTexturePool(device: device)
        let compositor = try TileCompositor(device: device, commandQueue: pool.commandQueue)
        let history = History()

        let size = PixelSize(width: 120, height: 80)
        let bg = Layer(
            name: "BG",
            kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 0.2, g: 0.6, b: 0.8, a: 1.0)))
        )
        var doc = Document(size: size, layers: LayerTree(nodes: [.layer(bg)]))

        // Export PNG and re-import
        let tempPNG = FileManager.default.temporaryDirectory
            .appendingPathComponent("m1-test-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tempPNG) }

        try ImageIOBridge.exportDocument(document: doc, pool: pool, compositor: compositor, to: tempPNG, format: .png)
        let imported = try ImageIOBridge.importDocument(from: tempPNG, pool: pool)
        #expect(imported.size == size)

        // Rotate 90 CW swaps width and height and undoes cleanly
        let rotCmd = try #require(RasterOperations.transformDocument(.rotate90CW, document: doc, pool: pool))
        try history.execute(rotCmd, on: &doc, store: pool)
        #expect(doc.size == PixelSize(width: 80, height: 120))

        try history.undo(on: &doc, store: pool)
        #expect(doc.size == size)

        // Flood fill changes pixel color and undoes cleanly
        let fillCmd = try #require(
            RasterOperations.floodFill(
                seedX: 10,
                seedY: 10,
                fillColor: .red,
                tolerance: 0.1,
                layerID: bg.id,
                selection: nil,
                document: doc,
                pool: pool
            )
        )
        try history.execute(fillCmd, on: &doc, store: pool)
        compositor.invalidateAll()
        let sampled = RasterOperations.sampleColor(x: 10, y: 10, document: doc, compositor: compositor, pool: pool)
        #expect(sampled.r > 0.9)
        #expect(sampled.b < 0.1)
    }

    @Test func freeTransformTranslatesAndUndoes() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let pool = try TileTexturePool(device: device)
        let compositor = try TileCompositor(device: device, commandQueue: pool.commandQueue)
        let brush = try BrushEngine(device: device, commandQueue: pool.commandQueue)
        let history = History()

        let size = PixelSize(width: 200, height: 200)
        let bg = Layer(name: "BG", kind: .raster(pool.makeLayerTileStore(size: size, fillColor: .white)))
        let fg = Layer(name: "FG", kind: .raster(TileStore()))
        var doc = Document(size: size, layers: LayerTree(nodes: [.layer(bg), .layer(fg)]))

        // Stamp a 20px solid green dot at (40, 40)
        let (session, _) = try brush.beginStroke(
            at: SIMD2<Float>(40, 40),
            layerID: fg.id,
            settings: BrushSettings(diameter: 20, hardness: 1.0, color: .green, opacity: 1.0),
            document: &doc,
            pool: pool,
            waitForGPU: true
        )
        history.recordApplied(brush.endStroke(session: session), store: pool)

        let preview = try #require(
            RasterOperations.extractLayerTransformPreview(layerID: fg.id, document: doc, pool: pool)
        )
        #expect(preview.bounds.width >= 18)

        let cmd = try #require(
            RasterOperations.freeTransformLayer(
                layerID: fg.id,
                sourceBounds: preview.bounds,
                sourceImage: preview.cgImage,
                translationX: 80,
                translationY: 60,
                scaleX: 1.0,
                scaleY: 1.0,
                rotationRadians: 0,
                document: doc,
                pool: pool
            )
        )
        try history.execute(cmd, on: &doc, store: pool)
        compositor.invalidateAll()

        // Dot moved from (40, 40) to (120, 100)
        let oldSpot = RasterOperations.sampleColor(x: 40, y: 40, document: doc, compositor: compositor, pool: pool)
        let newSpot = RasterOperations.sampleColor(x: 120, y: 100, document: doc, compositor: compositor, pool: pool)
        #expect(oldSpot.r > 0.9) // background white
        #expect(newSpot.g > 0.9 && newSpot.r < 0.1) // moved green dot

        try history.undo(on: &doc, store: pool)
        compositor.invalidateAll()
        let restoredSpot = RasterOperations.sampleColor(x: 40, y: 40, document: doc, compositor: compositor, pool: pool)
        #expect(restoredSpot.g > 0.9 && restoredSpot.r < 0.1)
    }
}
