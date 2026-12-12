import Testing
@testable import PaintDropCore

@Suite("SelectionMask")
struct SelectionMaskTests {
    @Test func rectEllipsePolygonInvertAndFeather() {
        var mask = SelectionMask(size: PixelSize(width: 64, height: 64))
        #expect(mask.isEmpty)

        mask.selectRect(IntRect(x: 10, y: 10, width: 20, height: 20), mode: .replace)
        #expect(!mask.isEmpty)
        #expect(mask.value(x: 15, y: 15) == 255)
        #expect(mask.value(x: 5, y: 5) == 0)
        #expect(mask.boundingBox() == IntRect(x: 10, y: 10, width: 20, height: 20))

        // Subtract an inner rect
        mask.selectRect(IntRect(x: 15, y: 15, width: 10, height: 10), mode: .subtract)
        #expect(mask.value(x: 16, y: 16) == 0)
        #expect(mask.value(x: 11, y: 11) == 255)

        // Add an ellipse
        mask.selectEllipse(IntRect(x: 30, y: 30, width: 20, height: 20), mode: .add)
        #expect(mask.value(x: 40, y: 40) == 255)

        // Invert
        mask.invert()
        #expect(mask.value(x: 0, y: 0) == 255)
        #expect(mask.value(x: 40, y: 40) == 0)

        // Polygon triangle
        mask.selectPolygon([(10, 10), (30, 10), (20, 30)], mode: .replace)
        #expect(mask.value(x: 20, y: 15) == 255)
        #expect(mask.value(x: 5, y: 5) == 0)

        // Feather softens edges
        mask.feather(radius: 2)
        #expect(mask.value(x: 20, y: 15) > 0)

        // Contour segments produce merged boundary edges for a rect
        var rectMask = SelectionMask(size: PixelSize(width: 64, height: 64))
        rectMask.selectRect(IntRect(x: 10, y: 10, width: 20, height: 20), mode: .replace)
        let segs = rectMask.contourSegments()
        #expect(segs.count == 4) // 2 horizontal + 2 vertical merged edges
    }
}
