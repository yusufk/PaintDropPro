import AppKit
import MetalKit
import PaintDropCore
import PaintDropRender
import simd

@MainActor
final class CanvasView: MTKView, MTKViewDelegate {
    var document: Document
    let tilePool: TileTexturePool
    let compositor: TileCompositor
    var viewport: ViewportTransform
    private var hasFittedInitialViewport = false

    init(frame: NSRect, document: Document, tilePool: TileTexturePool) throws {
        self.document = document
        self.tilePool = tilePool
        self.compositor = try TileCompositor(
            device: tilePool.device,
            commandQueue: tilePool.commandQueue,
            colorPixelFormat: .bgra8Unorm
        )
        self.viewport = ViewportTransform(
            documentSize: document.size,
            viewportSize: SIMD2<Float>(Float(max(1, frame.width)), Float(max(1, frame.height)))
        )

        super.init(frame: frame, device: tilePool.device)
        self.colorPixelFormat = .bgra8Unorm
        self.clearColor = MTLClearColor(red: 0.16, green: 0.16, blue: 0.17, alpha: 1.0)
        self.enableSetNeedsDisplay = true
        self.isPaused = true
        self.delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard size.width > 0 && size.height > 0 else { return }
        viewport.viewportSize = SIMD2<Float>(Float(size.width), Float(size.height))
        if !hasFittedInitialViewport {
            viewport.fitToViewport(padding: 48)
            hasFittedInitialViewport = true
        }
        needsDisplay = true
    }

    func draw(in view: MTKView) {
        guard let drawable = currentDrawable,
              let passDescriptor = currentRenderPassDescriptor,
              let commandBuffer = tilePool.commandQueue.makeCommandBuffer() else {
            return
        }

        if !hasFittedInitialViewport && drawableSize.width > 0 && drawableSize.height > 0 {
            viewport.viewportSize = SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height))
            viewport.fitToViewport(padding: 48)
            hasFittedInitialViewport = true
        }

        compositor.render(
            document: document,
            pool: tilePool,
            viewport: viewport,
            renderPassDescriptor: passDescriptor,
            commandBuffer: commandBuffer
        )

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
