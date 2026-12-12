import Foundation
import Metal
import Testing
import simd
@testable import PaintDropCore
@testable import PaintDropRender

@Suite("BrushEngine and StrokeCommand")
struct BrushEngineTests {
    @Test func strokePaintsPixelsAndUndoesRedoesUnder50ms() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let pool = try TileTexturePool(device: device)
        let brush = try BrushEngine(device: device, commandQueue: pool.commandQueue)
        let compositor = try TileCompositor(device: device, commandQueue: pool.commandQueue)

        let size = PixelSize(width: 1024, height: 1024)
        let bg = Layer(
            name: "Background",
            kind: .raster(pool.makeLayerTileStore(size: size, fillColor: .white))
        )
        let paint = Layer(name: "Paint", kind: .raster(TileStore()))
        var doc = Document(
            size: size,
            layers: LayerTree(nodes: [.layer(bg), .layer(paint)])
        )
        let history = History()

        let settings = BrushSettings(
            diameter: 40,
            hardness: 0.9,
            spacing: 0.25,
            color: .red,
            opacity: 1.0
        )

        let (session, _) = try brush.beginStroke(
            at: SIMD2<Float>(100, 100),
            layerID: paint.id,
            settings: settings,
            document: &doc,
            pool: pool,
            waitForGPU: true
        )
        _ = try brush.continueStroke(
            session: session,
            to: SIMD2<Float>(400, 100),
            document: &doc,
            pool: pool,
            waitForGPU: true
        )
        let strokeCmd = brush.endStroke(session: session)
        history.recordApplied(strokeCmd, store: pool)

        // Verify sparse allocation: only tiles overlapping y=100, x=80..420 were touched (tiles (0,0) and (1,0))
        let paintStoreAfter = try #require(doc.layers.layer(withID: paint.id)?.kind.tileStore)
        #expect(paintStoreAfter.count == 2)

        // Verify painted pixel is red
        compositor.compositeAllTiles(for: doc, pool: pool)
        let paintedPixel = try #require(compositor.readCachedTilePixel(at: TileCoord(x: 0, y: 0), x: 100, y: 100))
        #expect(paintedPixel.r > 0.95)
        #expect(paintedPixel.g < 0.05)
        #expect(paintedPixel.b < 0.05)

        // Measure undo time
        let undoStart = CFAbsoluteTimeGetCurrent()
        try history.undo(on: &doc, store: pool)
        let undoMs = (CFAbsoluteTimeGetCurrent() - undoStart) * 1000.0
        #expect(undoMs < 50.0)

        let paintStoreUndone = try #require(doc.layers.layer(withID: paint.id)?.kind.tileStore)
        #expect(paintStoreUndone.isEmpty)

        // Measure redo time
        let redoStart = CFAbsoluteTimeGetCurrent()
        try history.redo(on: &doc, store: pool)
        let redoMs = (CFAbsoluteTimeGetCurrent() - redoStart) * 1000.0
        #expect(redoMs < 50.0)

        let paintStoreRedone = try #require(doc.layers.layer(withID: paint.id)?.kind.tileStore)
        #expect(paintStoreRedone.count == 2)
    }

    @Test func pressureAndSmoothingModulateDabsAndDecodeLegacyRecords() throws {
        // Legacy JSON without scale/opacity still decodes cleanly
        let legacyJSON = Data(#"{"x":12.5,"y":40.0}"#.utf8)
        let decoded = try JSONDecoder().decode(CommandRecord.BrushDabRecord.self, from: legacyJSON)
        #expect(decoded.x == 12.5)
        #expect(decoded.y == 40.0)
        #expect(decoded.scale == 1.0)
        #expect(decoded.opacity == 1.0)

        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let pool = try TileTexturePool(device: device)
        let brush = try BrushEngine(device: device, commandQueue: pool.commandQueue)

        let size = PixelSize(width: 256, height: 256)
        let paint = Layer(name: "Paint", kind: .raster(TileStore()))
        var doc = Document(size: size, layers: LayerTree(nodes: [.layer(paint)]))

        let settings = BrushSettings(
            diameter: 40,
            hardness: 0.9,
            spacing: 0.25,
            color: .blue,
            opacity: 1.0,
            smoothing: 0.6,
            pressureAffectsSize: true,
            pressureAffectsOpacity: true
        )

        let (session, _) = try brush.beginStroke(
            at: BrushEngine.StrokeSample(point: SIMD2<Float>(40, 128), pressure: 0.2),
            layerID: paint.id,
            settings: settings,
            document: &doc,
            pool: pool,
            waitForGPU: true
        )
        _ = try brush.continueStroke(
            session: session,
            samples: [
                BrushEngine.StrokeSample(point: SIMD2<Float>(120, 128), pressure: 0.9)
            ],
            document: &doc,
            pool: pool,
            waitForGPU: true
        )
        let cmd = brush.endStroke(session: session)
        #expect(cmd.dabs.count >= 3)
        #expect(cmd.dabs.first!.scale < cmd.dabs.last!.scale)
        #expect(cmd.dabs.first!.opacity < cmd.dabs.last!.opacity)
    }
}
