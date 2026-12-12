import AppKit
import MetalKit
import PaintDropCore
import PaintDropRender
import QuartzCore
import UniformTypeIdentifiers
import simd

@MainActor
final class CanvasView: MTKView, MTKViewDelegate {
    let session: DocumentSession
    var onTogglePalettes: (() -> Void)?
    var onOpenDroppedFiles: (([URL]) -> Void)?

    private var hasFittedInitialViewport = false
    private var isSpacePressed = false
    private var isPanning = false
    private var lastDragLocation: NSPoint = .zero
    private var trackingArea: NSTrackingArea?

    // Tool drag state
    private var activeStroke: BrushEngine.StrokeSession?
    private var pendingStrokePoints: [SIMD2<Float>] = []
    private var lastHUDUpdateTime: CFTimeInterval = 0
    private var dragStartDoc: SIMD2<Float>?
    private var dragCurrentDoc: SIMD2<Float>?
    private var lassoPoints: [(Float, Float)] = []
    private var polygonPoints: [(Float, Float)] = []

    // Marching ants selection overlay & live brush size ring
    private let antsLayer = CAShapeLayer()
    private let antsBackLayer = CAShapeLayer()
    private let brushRingBackLayer = CAShapeLayer()
    private let brushRingLayer = CAShapeLayer()
    private var lastMouseViewPoint: CGPoint?
    private var cachedContourSegments: [(Int, Int, Int, Int)] = []
    private var cachedSelectionForContour: SelectionMask?

    init(frame: NSRect, session: DocumentSession) {
        self.session = session
        super.init(frame: frame, device: session.tilePool.device)
        self.colorPixelFormat = .bgra8Unorm
        self.clearColor = MTLClearColor(red: 0.16, green: 0.16, blue: 0.17, alpha: 1.0)
        self.enableSetNeedsDisplay = true
        self.isPaused = true
        self.delegate = self

        self.wantsLayer = true
        setupMarchingAntsOverlay()
        registerForDraggedTypes([.fileURL, .png, .tiff])

        session.onCanvasNeedsDisplay = { [weak self] in
            self?.refreshSelectionOverlay()
            self?.needsDisplay = true
        }
        session.onToolChanged = { [weak self] in
            self?.window?.invalidateCursorRects(for: self!)
            self?.updateBrushCursorRing()
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: cursorForCurrentTool())
    }

    private func cursorForCurrentTool() -> NSCursor {
        if isSpacePressed || session.activeTool == .hand {
            return isPanning ? .closedHand : .openHand
        }
        switch session.activeTool {
        case .brush, .eraser, .selectRect, .selectEllipse, .lasso, .polygonLasso, .magicWand, .crop:
            return .crosshair
        case .move:
            return Self.symbolCursor("arrow.up.and.down.and.arrow.left.and.right", hotSpot: NSPoint(x: 11, y: 11)) ?? .openHand
        case .zoom:
            return Self.symbolCursor("magnifyingglass", hotSpot: NSPoint(x: 9, y: 9)) ?? .crosshair
        case .eyedropper:
            return Self.symbolCursor("eyedropper", hotSpot: NSPoint(x: 3, y: 19)) ?? .crosshair
        case .fill:
            return Self.symbolCursor("drop.fill", hotSpot: NSPoint(x: 11, y: 18)) ?? .crosshair
        case .hand:
            return .openHand
        }
    }

    private static func symbolCursor(_ name: String, hotSpot: NSPoint) -> NSCursor? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else {
            return nil
        }
        let size = NSSize(width: 22, height: 22)
        let img = NSImage(size: size, flipped: false) { rect in
            // Subtle white halo behind dark symbol so cursor is visible on both dark and light backgrounds
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.white.withAlphaComponent(0.9)
            shadow.shadowBlurRadius = 2.0
            shadow.shadowOffset = .zero
            shadow.set()
            NSColor.black.set()
            let drawRect = NSRect(
                x: (rect.width - sym.size.width) * 0.5,
                y: (rect.height - sym.size.height) * 0.5,
                width: sym.size.width,
                height: sym.size.height
            )
            sym.draw(in: drawRect)
            return true
        }
        return NSCursor(image: img, hotSpot: hotSpot)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func layout() {
        super.layout()
        antsBackLayer.frame = bounds
        antsLayer.frame = bounds
        brushRingBackLayer.frame = bounds
        brushRingLayer.frame = bounds
        refreshSelectionOverlay()
        updateBrushCursorRing()
    }

    // MARK: - Marching Ants & Brush Ring Overlays

    private func setupMarchingAntsOverlay() {
        antsBackLayer.fillColor = nil
        antsBackLayer.strokeColor = NSColor.black.withAlphaComponent(0.85).cgColor
        antsBackLayer.lineWidth = 1.0

        antsLayer.fillColor = nil
        antsLayer.strokeColor = NSColor.white.cgColor
        antsLayer.lineWidth = 1.0
        antsLayer.lineDashPattern = [5, 5]

        let anim = CABasicAnimation(keyPath: "lineDashPhase")
        anim.fromValue = 0
        anim.toValue = 10
        anim.duration = 0.45
        anim.repeatCount = .infinity
        antsLayer.add(anim, forKey: "marchingAnts")

        brushRingBackLayer.fillColor = nil
        brushRingBackLayer.strokeColor = NSColor.black.withAlphaComponent(0.75).cgColor
        brushRingBackLayer.lineWidth = 2.0

        brushRingLayer.fillColor = nil
        brushRingLayer.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
        brushRingLayer.lineWidth = 1.0

        layer?.addSublayer(antsBackLayer)
        layer?.addSublayer(antsLayer)
        layer?.addSublayer(brushRingBackLayer)
        layer?.addSublayer(brushRingLayer)
    }

    private func updateBrushCursorRing() {
        let isBrushTool = (session.activeTool == .brush || session.activeTool == .eraser) && !isSpacePressed
        guard isBrushTool, let pt = lastMouseViewPoint else {
            brushRingBackLayer.path = nil
            brushRingLayer.path = nil
            return
        }
        let scale = CGFloat(window?.backingScaleFactor ?? 1.0)
        let viewDiameter = max(4.0, CGFloat(session.brushDiameter * session.viewport.zoom) / scale)
        let rect = CGRect(
            x: pt.x - viewDiameter * 0.5,
            y: pt.y - viewDiameter * 0.5,
            width: viewDiameter,
            height: viewDiameter
        )
        let circle = CGPath(ellipseIn: rect, transform: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        brushRingBackLayer.path = circle
        brushRingLayer.path = circle
        CATransaction.commit()
    }

    func refreshSelectionOverlay() {
        let path = CGMutablePath()

        if let start = dragStartDoc, let cur = dragCurrentDoc,
           session.activeTool == .selectRect || session.activeTool == .selectEllipse || session.activeTool == .crop {
            let r = viewRect(fromDoc: start, toDoc: cur)
            if session.activeTool == .selectEllipse {
                path.addEllipse(in: r)
            } else {
                path.addRect(r)
            }
        } else if !lassoPoints.isEmpty {
            addPolygon(lassoPoints, closed: false, to: path)
        } else if !polygonPoints.isEmpty {
            addPolygon(polygonPoints, closed: false, to: path)
        } else if let mask = session.selectionMask {
            if cachedSelectionForContour != mask {
                cachedSelectionForContour = mask
                cachedContourSegments = mask.contourSegments(maxGridDimension: 512)
            }
            for (x0, y0, x1, y1) in cachedContourSegments {
                let p0 = viewPoint(fromDoc: SIMD2<Float>(Float(x0), Float(y0)))
                let p1 = viewPoint(fromDoc: SIMD2<Float>(Float(x1), Float(y1)))
                path.move(to: p0)
                path.addLine(to: p1)
            }
        } else {
            cachedSelectionForContour = nil
            cachedContourSegments = []
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        antsBackLayer.path = path
        antsLayer.path = path
        CATransaction.commit()
    }

    private func addPolygon(_ pts: [(Float, Float)], closed: Bool, to path: CGMutablePath) {
        guard let first = pts.first else { return }
        path.move(to: viewPoint(fromDoc: SIMD2<Float>(first.0, first.1)))
        for p in pts.dropFirst() {
            path.addLine(to: viewPoint(fromDoc: SIMD2<Float>(p.0, p.1)))
        }
        if closed { path.closeSubpath() }
    }

    // MARK: - View actions

    @objc func fitToWindow(_ sender: Any?) {
        session.viewport.fitToViewport(padding: 48)
        notifyViewportChanged()
    }

    @objc func actualPixels(_ sender: Any?) {
        session.viewport.setActualPixels()
        notifyViewportChanged()
    }

    @objc func zoomIn(_ sender: Any?) {
        let center = session.viewport.viewportSize * 0.5
        session.viewport.zoom(by: 1.25, around: center)
        notifyViewportChanged()
    }

    @objc func zoomOut(_ sender: Any?) {
        let center = session.viewport.viewportSize * 0.5
        session.viewport.zoom(by: 1.0 / 1.25, around: center)
        notifyViewportChanged()
    }

    func setZoom(_ newZoom: Float) {
        let center = session.viewport.viewportSize * 0.5
        let factor = newZoom / max(session.viewport.zoom, 1e-4)
        session.viewport.zoom(by: factor, around: center)
        notifyViewportChanged()
    }

    // MARK: - Keyboard shortcuts

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { // Space -> temporary Hand
            if !isSpacePressed {
                isSpacePressed = true
                NSCursor.openHand.push()
            }
            return
        }
        if event.keyCode == 48 { // Tab -> toggle palettes
            onTogglePalettes?()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Delete -> clear selection
            session.clearSelectionPixels()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter -> finish polygon lasso
            finishPolygonLasso()
            return
        }
        if event.keyCode == 53 { // Escape -> cancel polygon lasso or deselect
            if !polygonPoints.isEmpty {
                polygonPoints.removeAll()
                refreshSelectionOverlay()
            } else {
                session.deselect()
            }
            return
        }

        // Single-key shortcuts (only without Cmd/Ctrl/Option)
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
            switch chars.uppercased() {
            case "X":
                session.swapColors()
                return
            case "D":
                session.resetColors()
                return
            case "[":
                session.adjustBrushSize(delta: -5)
                return
            case "]":
                session.adjustBrushSize(delta: 5)
                return
            default:
                if let tool = EditorTool.fromKey(chars) {
                    polygonPoints.removeAll()
                    session.activeTool = tool
                    refreshSelectionOverlay()
                    return
                }
            }
        }

        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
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

    // MARK: - Mouse & Trackpad Input

    override func mouseMoved(with event: NSEvent) {
        lastMouseViewPoint = convert(event.locationInWindow, from: nil)
        updateBrushCursorRing()
        updateCursorHUD(documentPoint(from: event), force: false)
    }

    override func mouseExited(with event: NSEvent) {
        lastMouseViewPoint = nil
        updateBrushCursorRing()
        session.hud.cursorDocPoint = nil
    }

    private func updateCursorHUD(_ pt: SIMD2<Float>, force: Bool) {
        let now = CACurrentMediaTime()
        if force || (now - lastHUDUpdateTime) >= (1.0 / 30.0) {
            lastHUDUpdateTime = now
            session.hud.cursorDocPoint = pt
        }
    }

    private func setInteractiveDisplayLoop(_ active: Bool) {
        if active {
            preferredFramesPerSecond = 60
            enableSetNeedsDisplay = false
            isPaused = false
        } else {
            isPaused = true
            enableSetNeedsDisplay = true
            needsDisplay = true
        }
    }

    override func magnify(with event: NSEvent) {
        let point = backingPoint(from: event)
        let factor = Float(max(0.1, 1.0 + event.magnification))
        session.viewport.zoom(by: factor, around: point)
        notifyViewportChanged()
    }

    override func scrollWheel(with event: NSEvent) {
        let scale = Float(window?.backingScaleFactor ?? 1.0)
        if event.modifierFlags.contains(.option) {
            let point = backingPoint(from: event)
            let delta = Float(event.scrollingDeltaY)
            session.viewport.zoom(by: exp(delta * 0.01), around: point)
        } else {
            let multiplier: Float = event.hasPreciseScrollingDeltas ? scale : (scale * 12.0)
            session.viewport.translate(by: SIMD2<Float>(Float(event.scrollingDeltaX) * multiplier, Float(event.scrollingDeltaY) * multiplier))
        }
        notifyViewportChanged()
    }

    override func mouseDown(with event: NSEvent) {
        handlePointerDown(event: event, isRightClick: false)
    }

    override func rightMouseDown(with event: NSEvent) {
        handlePointerDown(event: event, isRightClick: true)
    }

    override func mouseDragged(with event: NSEvent) {
        handlePointerDragged(event: event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        handlePointerDragged(event: event)
    }

    override func mouseUp(with event: NSEvent) {
        handlePointerUp(event: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        handlePointerUp(event: event)
    }

    private func handlePointerDown(event: NSEvent, isRightClick: Bool) {
        window?.makeFirstResponder(self)
        let docPt = documentPoint(from: event)
        updateCursorHUD(docPt, force: true)

        if isSpacePressed || session.activeTool == .hand {
            isPanning = true
            lastDragLocation = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.push()
            return
        }

        switch session.activeTool {
        case .zoom:
            let point = backingPoint(from: event)
            let zoomOutFlag = event.modifierFlags.contains(.option) || isRightClick
            session.viewport.zoom(by: zoomOutFlag ? (1.0 / 1.35) : 1.35, around: point)
            notifyViewportChanged()

        case .brush, .eraser:
            let settings = session.currentBrushSettings(useBackground: isRightClick)
            do {
                let (strokeSession, dirty) = try session.brushEngine.beginStroke(
                    at: docPt,
                    layerID: session.activeLayerID,
                    settings: settings,
                    document: &session.document,
                    pool: session.tilePool
                )
                activeStroke = strokeSession
                pendingStrokePoints.removeAll(keepingCapacity: true)
                if !dirty.isEmpty {
                    session.compositor.invalidate(coords: dirty)
                }
                setInteractiveDisplayLoop(true)
            } catch {
                NSLog("Brush beginStroke failed: \(error)")
            }

        case .eyedropper:
            let sampled = RasterOperations.sampleColor(
                x: Int(floor(docPt.x)),
                y: Int(floor(docPt.y)),
                document: session.document,
                compositor: session.compositor,
                pool: session.tilePool
            )
            if isRightClick || event.modifierFlags.contains(.option) {
                session.backgroundColor = sampled
            } else {
                session.foregroundColor = sampled
            }

        case .fill:
            let fillColor = isRightClick ? session.backgroundColor : session.foregroundColor
            if let cmd = RasterOperations.floodFill(
                seedX: Int(floor(docPt.x)),
                seedY: Int(floor(docPt.y)),
                fillColor: fillColor,
                tolerance: session.fillTolerance,
                layerID: session.activeLayerID,
                selection: session.selectionMask,
                document: session.document,
                pool: session.tilePool,
                compositor: session.compositor,
                sampleAllLayers: session.sampleAllLayers
            ) {
                session.execute(cmd)
            }

        case .magicWand:
            let mask = RasterOperations.magicWand(
                seedX: Int(floor(docPt.x)),
                seedY: Int(floor(docPt.y)),
                tolerance: session.fillTolerance,
                layerID: session.activeLayerID,
                mode: session.selectionMode,
                existing: session.selectionMask,
                document: session.document,
                pool: session.tilePool,
                compositor: session.compositor,
                sampleAllLayers: session.sampleAllLayers
            )
            session.selectionMask = mask.isEmpty ? nil : mask
            refreshSelectionOverlay()

        case .selectRect, .selectEllipse, .crop, .move:
            dragStartDoc = docPt
            dragCurrentDoc = docPt
            refreshSelectionOverlay()

        case .lasso:
            lassoPoints = [(docPt.x, docPt.y)]
            refreshSelectionOverlay()

        case .polygonLasso:
            if event.clickCount >= 2 && polygonPoints.count >= 3 {
                finishPolygonLasso()
            } else {
                polygonPoints.append((docPt.x, docPt.y))
                refreshSelectionOverlay()
            }

        case .hand:
            break
        }
    }

    private func handlePointerDragged(event: NSEvent) {
        lastMouseViewPoint = convert(event.locationInWindow, from: nil)
        updateBrushCursorRing()
        let docPt = documentPoint(from: event)
        updateCursorHUD(docPt, force: false)

        if isPanning {
            let current = convert(event.locationInWindow, from: nil)
            let scale = Float(window?.backingScaleFactor ?? 1.0)
            let dx = Float(current.x - lastDragLocation.x) * scale
            let dy = Float(-(current.y - lastDragLocation.y)) * scale
            lastDragLocation = current
            session.viewport.translate(by: SIMD2<Float>(dx, dy))
            notifyViewportChanged()
            return
        }

        if activeStroke != nil {
            pendingStrokePoints.append(docPt)
            return
        }

        switch session.activeTool {
        case .selectRect, .selectEllipse, .crop, .move:
            dragCurrentDoc = docPt
            refreshSelectionOverlay()
        case .lasso:
            lassoPoints.append((docPt.x, docPt.y))
            refreshSelectionOverlay()
        default:
            break
        }
    }

    private func handlePointerUp(event: NSEvent) {
        if isPanning {
            isPanning = false
            NSCursor.pop()
            return
        }

        if let stroke = activeStroke {
            if !pendingStrokePoints.isEmpty {
                let pts = pendingStrokePoints
                pendingStrokePoints.removeAll(keepingCapacity: true)
                if let dirty = try? session.brushEngine.continueStroke(
                    session: stroke,
                    points: pts,
                    document: &session.document,
                    pool: session.tilePool
                ), !dirty.isEmpty {
                    session.compositor.invalidate(coords: dirty)
                }
            }
            activeStroke = nil
            setInteractiveDisplayLoop(false)
            let cmd = session.brushEngine.endStroke(session: stroke)
            session.recordInteractiveCommand(cmd, dirtyCoords: cmd.touchedCoords)
            return
        }

        if let start = dragStartDoc, let end = dragCurrentDoc {
            dragStartDoc = nil
            dragCurrentDoc = nil

            switch session.activeTool {
            case .selectRect, .selectEllipse:
                let rect = makeIntRect(from: start, to: end)
                if !rect.isEmpty {
                    var mask = session.selectionMask ?? SelectionMask(size: session.document.size)
                    if session.activeTool == .selectRect {
                        mask.selectRect(rect, mode: session.selectionMode)
                    } else {
                        mask.selectEllipse(rect, mode: session.selectionMode)
                    }
                    if session.selectionFeather > 0 {
                        mask.feather(radius: session.selectionFeather)
                    }
                    session.selectionMask = mask.isEmpty ? nil : mask
                }
            case .crop:
                let rect = makeIntRect(from: start, to: end)
                if rect.width >= 4 && rect.height >= 4 {
                    session.applyTransform(.crop(rect))
                }
            case .move:
                let dx = Int(round(end.x - start.x))
                let dy = Int(round(end.y - start.y))
                if let cmd = RasterOperations.translateLayer(
                    layerID: session.activeLayerID,
                    dx: dx,
                    dy: dy,
                    document: session.document,
                    pool: session.tilePool
                ) {
                    session.execute(cmd)
                }
            default:
                break
            }
            refreshSelectionOverlay()
        }

        if !lassoPoints.isEmpty {
            let pts = lassoPoints
            lassoPoints.removeAll()
            if pts.count >= 3 {
                var mask = session.selectionMask ?? SelectionMask(size: session.document.size)
                mask.selectPolygon(pts, mode: session.selectionMode)
                if session.selectionFeather > 0 {
                    mask.feather(radius: session.selectionFeather)
                }
                session.selectionMask = mask.isEmpty ? nil : mask
            }
            refreshSelectionOverlay()
        }
    }

    private func finishPolygonLasso() {
        guard polygonPoints.count >= 3 else {
            polygonPoints.removeAll()
            refreshSelectionOverlay()
            return
        }
        let pts = polygonPoints
        polygonPoints.removeAll()
        var mask = session.selectionMask ?? SelectionMask(size: session.document.size)
        mask.selectPolygon(pts, mode: session.selectionMode)
        if session.selectionFeather > 0 {
            mask.feather(radius: session.selectionFeather)
        }
        session.selectionMask = mask.isEmpty ? nil : mask
        refreshSelectionOverlay()
    }

    // MARK: - Drag and Drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            onOpenDroppedFiles?(urls)
            return true
        }
        return false
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard size.width > 0 && size.height > 0 else { return }
        session.viewport.viewportSize = SIMD2<Float>(Float(size.width), Float(size.height))
        if !hasFittedInitialViewport {
            session.viewport.fitToViewport(padding: 48)
            hasFittedInitialViewport = true
            session.onTitleNeedsUpdate?()
        }
        refreshSelectionOverlay()
        needsDisplay = true
    }

    func draw(in view: MTKView) {
        guard let drawable = currentDrawable,
              let passDescriptor = currentRenderPassDescriptor,
              let commandBuffer = session.tilePool.commandQueue.makeCommandBuffer() else {
            return
        }

        if !hasFittedInitialViewport && drawableSize.width > 0 && drawableSize.height > 0 {
            session.viewport.viewportSize = SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height))
            session.viewport.fitToViewport(padding: 48)
            hasFittedInitialViewport = true
            session.onTitleNeedsUpdate?()
        }

        // Flush any queued brush points into the same GPU command buffer as compositing + present
        if let stroke = activeStroke, !pendingStrokePoints.isEmpty {
            let pts = pendingStrokePoints
            pendingStrokePoints.removeAll(keepingCapacity: true)
            if let dirty = try? session.brushEngine.continueStroke(
                session: stroke,
                points: pts,
                document: &session.document,
                pool: session.tilePool,
                commandBuffer: commandBuffer
            ), !dirty.isEmpty {
                session.compositor.invalidate(coords: dirty)
            }
        }

        session.compositor.render(
            document: session.document,
            pool: session.tilePool,
            viewport: session.viewport,
            renderPassDescriptor: passDescriptor,
            commandBuffer: commandBuffer
        )

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: - Coordinate Conversion

    func backingPoint(from event: NSEvent) -> SIMD2<Float> {
        let local = convert(event.locationInWindow, from: nil)
        let scale = Float(window?.backingScaleFactor ?? 1.0)
        return SIMD2<Float>(Float(local.x) * scale, Float(bounds.height - local.y) * scale)
    }

    func documentPoint(from event: NSEvent) -> SIMD2<Float> {
        session.viewport.viewToDocument(backingPoint(from: event))
    }

    private func viewPoint(fromDoc docPt: SIMD2<Float>) -> CGPoint {
        let backing = session.viewport.documentToView(docPt)
        let scale = CGFloat(window?.backingScaleFactor ?? 1.0)
        let x = CGFloat(backing.x) / scale
        let y = bounds.height - (CGFloat(backing.y) / scale)
        return CGPoint(x: x, y: y)
    }

    private func viewRect(fromDoc p0: SIMD2<Float>, toDoc p1: SIMD2<Float>) -> CGRect {
        let a = viewPoint(fromDoc: p0)
        let b = viewPoint(fromDoc: p1)
        return CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    private func makeIntRect(from a: SIMD2<Float>, to b: SIMD2<Float>) -> IntRect {
        let x0 = max(0, Int(floor(min(a.x, b.x))))
        let y0 = max(0, Int(floor(min(a.y, b.y))))
        let x1 = min(session.document.size.width, Int(ceil(max(a.x, b.x))))
        let y1 = min(session.document.size.height, Int(ceil(max(a.y, b.y))))
        return IntRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    private func notifyViewportChanged() {
        refreshSelectionOverlay()
        updateBrushCursorRing()
        needsDisplay = true
        session.onTitleNeedsUpdate?()
    }
}
