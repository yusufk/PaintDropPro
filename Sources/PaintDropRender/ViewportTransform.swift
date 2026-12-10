import Foundation
import PaintDropCore
import simd

/// Tracks pan and zoom transform between document pixel coordinates and Metal drawable backing pixels.
public struct ViewportTransform: Equatable, Sendable {
    public var pan: SIMD2<Float>
    public var zoom: Float
    public var documentSize: PixelSize
    public var viewportSize: SIMD2<Float>

    public static let minZoom: Float = 0.05
    public static let maxZoom: Float = 32.0

    public init(
        pan: SIMD2<Float> = .zero,
        zoom: Float = 1.0,
        documentSize: PixelSize,
        viewportSize: SIMD2<Float> = SIMD2<Float>(1280, 800)
    ) {
        self.pan = pan
        self.zoom = max(Self.minZoom, min(Self.maxZoom, zoom))
        self.documentSize = documentSize
        self.viewportSize = viewportSize
    }

    public func documentToView(_ docPoint: SIMD2<Float>) -> SIMD2<Float> {
        docPoint * zoom + pan
    }

    public func viewToDocument(_ viewPoint: SIMD2<Float>) -> SIMD2<Float> {
        (viewPoint - pan) / max(zoom, 1e-5)
    }

    public mutating func fitToViewport(padding: Float = 32) {
        let availW = max(1, viewportSize.x - padding * 2)
        let availH = max(1, viewportSize.y - padding * 2)
        let scaleX = availW / Float(documentSize.width)
        let scaleY = availH / Float(documentSize.height)
        zoom = max(Self.minZoom, min(Self.maxZoom, min(scaleX, scaleY)))
        centerDocument()
    }

    public mutating func setActualPixels() {
        zoom = 1.0
        centerDocument()
    }

    public mutating func centerDocument() {
        let docW = Float(documentSize.width) * zoom
        let docH = Float(documentSize.height) * zoom
        pan = SIMD2<Float>(
            (viewportSize.x - docW) * 0.5,
            (viewportSize.y - docH) * 0.5
        )
    }

    public mutating func zoom(by factor: Float, around viewPoint: SIMD2<Float>) {
        let docBefore = viewToDocument(viewPoint)
        zoom = max(Self.minZoom, min(Self.maxZoom, zoom * factor))
        pan = viewPoint - docBefore * zoom
    }

    public mutating func translate(by deltaView: SIMD2<Float>) {
        pan += deltaView
    }

    /// Returns the inclusive range of tile coordinates visible in the current viewport.
    public func visibleTileRange() -> (minX: Int, maxX: Int, minY: Int, maxY: Int)? {
        let topLeft = viewToDocument(SIMD2<Float>(0, 0))
        let bottomRight = viewToDocument(viewportSize)
        let ts = Float(TileConstants.tileSize)

        let minX = max(0, Int(floor(topLeft.x / ts)))
        let minY = max(0, Int(floor(topLeft.y / ts)))
        let maxX = min(documentSize.tileColumns - 1, Int(floor(bottomRight.x / ts)))
        let maxY = min(documentSize.tileRows - 1, Int(floor(bottomRight.y / ts)))

        guard minX <= maxX && minY <= maxY else { return nil }
        return (minX, maxX, minY, maxY)
    }
}
