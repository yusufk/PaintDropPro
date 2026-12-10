import Testing
import simd
@testable import PaintDropCore
@testable import PaintDropRender

@Suite("ViewportTransform")
struct ViewportTransformTests {
    @Test func zoomAroundPointPreservesFocalDocumentCoordinate() {
        var vp = ViewportTransform(
            documentSize: PixelSize(width: 3840, height: 2160),
            viewportSize: SIMD2<Float>(1280, 800)
        )
        vp.fitToViewport(padding: 40)

        let focusView = SIMD2<Float>(300, 220)
        let docBefore = vp.viewToDocument(focusView)

        vp.zoom(by: 2.5, around: focusView)
        let docAfter = vp.viewToDocument(focusView)

        #expect(abs(docBefore.x - docAfter.x) < 1e-3)
        #expect(abs(docBefore.y - docAfter.y) < 1e-3)
    }

    @Test func visibleTileRangeCullsOffscreenTiles() {
        var vp = ViewportTransform(
            documentSize: PixelSize(width: 3840, height: 2160),
            viewportSize: SIMD2<Float>(512, 512)
        )
        vp.zoom = 1.0
        vp.pan = SIMD2<Float>(0, 0)

        let range = vp.visibleTileRange()
        #expect(range != nil)
        #expect(range?.minX == 0)
        #expect(range?.maxX == 2)
        #expect(range?.minY == 0)
        #expect(range?.maxY == 2)

        // Pan completely offscreen
        vp.pan = SIMD2<Float>(10_000, 10_000)
        #expect(vp.visibleTileRange() == nil)
    }
}
