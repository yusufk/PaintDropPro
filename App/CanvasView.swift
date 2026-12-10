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
    let brushEngine: BrushEngine
    let history: History
    var activeLayerID: UUID
    var brushSettings = BrushSettings(
        diameter: 48,
        hardness: 0.75,
        spacing: 0.2,
        color: ColorRGBA(r: 0.88, g: 0.18, b: 0.22, a: 1.0),
        opacity: 0.9
    )

    var viewport: ViewportTransform
    private var hasFittedInitialViewport = false

    private var isSpacePressed = false
    private var isPanning = false
    private var lastDragLocation: NSPoint = .zero
    private var activeStroke: BrushEngine.StrokeSession?

    var onViewportChanged: ((ViewportTransform) -> Void)?

    init(
        frame: NSRect,
        document: Document,
        activeLayerID: UUID,
        tilePool: TileTexturePool,
        history: History
    ) throws {
        self.document = document
        self.activeLayerID = activeLayerID
        self.tilePool = tilePool
        self.history = history
        self.compositor = try TileCompositor(
            device: tilePool.device,
            commandQueue: tilePool.commandQueue,
            colorPixelFormat: .bgra8Unorm
        )
        self.brushEngine = try BrushEngine(
            device: tilePool.device,
            commandQueue: tilePool.commandQueue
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

    override var acceptsFirstResponder: Bool { true }

    // MARK: - Actions

    @objc func performUndo(_ sender: Any?) {
        do {
            if try history.undo(on: &document, store: tilePool) {
                compositor.invalidateAll()
                needsDisplay = true
            }
        } catch {
            NSLog("Undo failed: \(error)")
        }
    }

    @objc func performRedo(_ sender: Any?) {
        do {
            if try history.redo(on: &document, store: tilePool) {
                compositor.invalidateAll()
                needsDisplay = true
            }
        } catch {
            NSLog("Redo failed: \(error)")
        }
    }

    @objc func fitToWindow(_ sender: Any?) {
        viewport.fitToViewport(padding: 48)
        notifyViewportChanged()
    }

    @objc func actualPixels(_ sender: Any?) {
        viewport.setActualPixels()
        notifyViewportChanged()
    }

    @objc func zoomIn(_ sender: Any?) {
        let center = viewport.viewportSize * 0.5
        viewport.zoom(by: 1.25, around: center)
        notifyViewportChanged()
    }

    @objc func zoomOut(_ sender: Any?) {
        let center = viewport.viewportSize * 0.5
        viewport.zoom(by: 1.0 / 1.25, around: center)
        notifyViewportChanged()
    }

    // MARK: - Input handling

    override func magnify(with event: NSEvent) {
        let point = backingPoint(from: event)
        let factor = Float(max(0.1, 1.0 + event.magnification))
        viewport.zoom(by: factor, around: point)
        notifyViewportChanged()
    }

    override func scrollWheel(with event: NSEvent) {
        let scale = Float(window?.backingScaleFactor ?? 1.0)
        if event.modifierFlags.contains(.option) {
            let point = backingPoint(from: event)
            let delta = Float(event.scrollingDeltaY)
            let factor = exp(delta * 0.01)
            viewport.zoom(by: factor, around: point)
        } else {
            let multiplier: Float = event.hasPreciseScrollingDeltas ? scale : (scale * 12.0)
            let dx = Float(event.scrollingDeltaX) * multiplier
            let dy = Float(event.scrollingDeltaY) * multiplier
            viewport.translate(by: SIMD2<Float>(dx, dy))
        }
        notifyViewportChanged()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { // Space
            if !isSpacePressed {
                isSpacePressed = true
                NSCursor.openHand.push()
            }
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { // Space
            if isSpacePressed {
                isSpacePressed = false
                if isPanning {
                    isPanning = false
                    NSCursor.pop()
                }
                NSCursor.pop()
            }
            return
        }
        super.keyUp(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if isSpacePressed {
            isPanning = true
            lastDragLocation = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.push()
            return
        }

        let docPt = documentPoint(from: event)
        do {
            let (session, dirty) = try brushEngine.beginStroke(
                at: docPt,
                layerID: activeLayerID,
                settings: brushSettings,
                document: &document,
                pool: tilePool
            )
            activeStroke = session
            if !dirty.isEmpty {
                compositor.invalidate(coords: dirty)
                needsDisplay = true
            }
        } catch {
            NSLog("Brush beginStroke failed: \(error)")
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if isPanning {
            let current = convert(event.locationInWindow, from: nil)
            let scale = Float(window?.backingScaleFactor ?? 1.0)
            let dx = Float(current.x - lastDragLocation.x) * scale
            let dy = Float(-(current.y - lastDragLocation.y)) * scale
            lastDragLocation = current
            viewport.translate(by: SIMD2<Float>(dx, dy))
            notifyViewportChanged()
            return
        }

        if let session = activeStroke {
            let docPt = documentPoint(from: event)
            do {
                let dirty = try brushEngine.continueStroke(
                    session: session,
                    to: docPt,
                    document: &document,
                    pool: tilePool
                )
                if !dirty.isEmpty {
                    compositor.invalidate(coords: dirty)
                    needsDisplay = true
                }
            } catch {
                NSLog("Brush continueStroke failed: \(error)")
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isPanning {
            isPanning = false
            NSCursor.pop()
            return
        }

        if let session = activeStroke {
            activeStroke = nil
            let cmd = brushEngine.endStroke(session: session)
            history.recordApplied(cmd, store: tilePool)
        }
    }

    // MARK: - MTKViewDelegate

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

    // MARK: - Coordinate conversion

    func backingPoint(from event: NSEvent) -> SIMD2<Float> {
        let local = convert(event.locationInWindow, from: nil)
        let scale = Float(window?.backingScaleFactor ?? 1.0)
        let x = Float(local.x) * scale
        let y = Float(bounds.height - local.y) * scale
        return SIMD2<Float>(x, y)
    }

    func documentPoint(from event: NSEvent) -> SIMD2<Float> {
        viewport.viewToDocument(backingPoint(from: event))
    }

    private func notifyViewportChanged() {
        needsDisplay = true
        onViewportChanged?(viewport)
    }
}
