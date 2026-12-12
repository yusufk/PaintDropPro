import AppKit
import Combine
import PaintDropCore
import PaintDropRender
import SwiftUI
import simd

/// Separate lightweight observable for high-frequency cursor and zoom updates
/// so mouse movement only refreshes the bottom status bar and never re-renders the palettes.
@MainActor
final class CursorHUDState: ObservableObject {
    @Published var cursorDocPoint: SIMD2<Float>?
    @Published var zoomPercent: Int = 100
}

@MainActor
final class DocumentSession: ObservableObject {
    @Published var document: Document
    let tilePool: TileTexturePool
    let compositor: TileCompositor
    let brushEngine: BrushEngine
    let history: History
    let hud = CursorHUDState()

    @Published var activeLayerID: UUID
    @Published var activeTool: EditorTool = .brush {
        didSet {
            if oldValue == .freeTransform && activeTool != .freeTransform {
                cancelFreeTransform()
            }
            if activeTool == .freeTransform {
                beginFreeTransform()
            }
            onToolChanged?()
        }
    }
    @Published var foregroundColor: ColorRGBA = ColorRGBA(r: 0.12, g: 0.42, b: 0.85, a: 1.0)
    @Published var backgroundColor: ColorRGBA = .white

    // Tool options
    @Published var brushDiameter: Float = 36 {
        didSet { onToolChanged?() }
    }
    @Published var brushHardness: Float = 0.8
    @Published var brushOpacity: Float = 1.0
    @Published var brushSpacing: Float = 0.2
    @Published var brushSmoothing: Float = 0.25
    @Published var pressureSensitivity: Bool = true
    @Published var fillTolerance: Float = 0.15
    @Published var sampleAllLayers: Bool = true
    @Published var selectionMode: SelectionCombineMode = .replace
    @Published var selectionFeather: Int = 0

    // Interactive Free Transform session
    struct FreeTransformSession {
        let layerID: UUID
        let sourceBounds: IntRect
        let sourceImage: CGImage
        var translationX: CGFloat = 0
        var translationY: CGFloat = 0
        var scaleX: CGFloat = 1
        var scaleY: CGFloat = 1
        var rotationRadians: CGFloat = 0
    }
    @Published var freeTransform: FreeTransformSession?

    // Selection & viewport state
    @Published var selectionMask: SelectionMask?
    var viewport: ViewportTransform {
        didSet {
            let pct = Int(round(viewport.zoom * 100))
            if hud.zoomPercent != pct {
                hud.zoomPercent = pct
            }
        }
    }

    // Document file state
    @Published var fileURL: URL?
    @Published var isDirty: Bool = false
    @Published var navigatorImage: NSImage?
    @Published var revision: Int = 0

    var onCanvasNeedsDisplay: (() -> Void)?
    var onTitleNeedsUpdate: (() -> Void)?
    var onToolChanged: (() -> Void)?

    init(document: Document, tilePool: TileTexturePool, fileURL: URL? = nil) throws {
        self.document = document
        self.tilePool = tilePool
        self.history = History()
        self.fileURL = fileURL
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
            viewportSize: SIMD2<Float>(1024, 720)
        )
        self.activeLayerID = document.layers.nodes.last?.id ?? UUID()
        refreshNavigatorThumbnail()
    }

    static func makeDefaultBlank(
        width: Int = 1920,
        height: Int = 1080,
        fillColor: ColorRGBA? = .white
    ) throws -> DocumentSession {
        let pool = try TileTexturePool()
        let size = PixelSize(width: width, height: height)
        let bg = Layer(
            name: "Background",
            opacity: 1.0,
            blendMode: .normal,
            kind: .raster(pool.makeLayerTileStore(size: size, fillColor: fillColor))
        )
        let paint = Layer(
            name: "Layer 1",
            opacity: 1.0,
            blendMode: .normal,
            kind: .raster(TileStore())
        )
        let doc = Document(size: size, layers: LayerTree(nodes: [.layer(bg), .layer(paint)]))
        let session = try DocumentSession(document: doc, tilePool: pool)
        session.activeLayerID = paint.id
        return session
    }

    var displayTitle: String {
        let base = fileURL?.lastPathComponent ?? "Untitled"
        let pct = Int(round(viewport.zoom * 100))
        return "\(base)\(isDirty ? " *" : "") — \(pct)%"
    }

    var activeLayer: Layer? {
        document.layers.layer(withID: activeLayerID)
    }

    func currentBrushSettings(useBackground: Bool = false) -> BrushSettings {
        BrushSettings(
            diameter: brushDiameter,
            hardness: brushHardness,
            spacing: brushSpacing,
            color: useBackground ? backgroundColor : foregroundColor,
            opacity: brushOpacity,
            isEraser: activeTool == .eraser,
            smoothing: brushSmoothing,
            pressureAffectsSize: pressureSensitivity,
            pressureAffectsOpacity: pressureSensitivity
        )
    }

    func swapColors() {
        let tmp = foregroundColor
        foregroundColor = backgroundColor
        backgroundColor = tmp
    }

    func resetColors() {
        foregroundColor = .black
        backgroundColor = .white
    }

    func adjustBrushSize(delta: Float) {
        brushDiameter = max(1, min(400, brushDiameter + delta))
    }

    // MARK: - Command execution

    func execute(_ command: any Command) {
        do {
            try history.execute(command, on: &document, store: tilePool)
            ensureValidActiveLayer()
            compositor.invalidateAll()
            markMutated()
        } catch {
            NSLog("Command \(command.name) failed: \(error)")
        }
    }

    func recordInteractiveCommand(_ command: any Command, dirtyCoords: [TileCoord]? = nil) {
        history.recordApplied(command, store: tilePool)
        if let coords = dirtyCoords {
            compositor.invalidate(coords: coords)
        } else {
            compositor.invalidateAll()
        }
        markMutated()
    }

    func undo() {
        do {
            if try history.undo(on: &document, store: tilePool) {
                ensureValidActiveLayer()
                viewport.documentSize = document.size
                compositor.invalidateAll()
                markMutated()
            }
        } catch {
            NSLog("Undo failed: \(error)")
        }
    }

    func redo() {
        do {
            if try history.redo(on: &document, store: tilePool) {
                ensureValidActiveLayer()
                viewport.documentSize = document.size
                compositor.invalidateAll()
                markMutated()
            }
        } catch {
            NSLog("Redo failed: \(error)")
        }
    }

    // MARK: - Layer actions

    func addNewLayer() {
        let num = document.layers.count + 1
        let layer = Layer(name: "Layer \(num)", kind: .raster(TileStore()))
        execute(AddLayerCommand(node: .layer(layer)))
        activeLayerID = layer.id
    }

    func duplicateActiveLayer() {
        guard let src = activeLayer else { return }
        var clonedTiles: [TileCoord: TileID] = [:]
        if case .raster(let store) = src.kind {
            for (coord, tileID) in store.tiles {
                if let copy = tilePool.cloneTile(tileID) {
                    clonedTiles[coord] = copy
                }
            }
        }
        let copy = Layer(
            name: "\(src.name) Copy",
            visible: src.visible,
            opacity: src.opacity,
            blendMode: src.blendMode,
            kind: .raster(TileStore(tiles: clonedTiles))
        )
        let insertIndex = (document.layers.index(of: src.id) ?? (document.layers.count - 1)) + 1
        execute(AddLayerCommand(node: .layer(copy), at: insertIndex))
        activeLayerID = copy.id
    }

    func removeLayer(id: UUID) {
        guard document.layers.count > 1 else { return }
        execute(RemoveLayerCommand(layerID: id))
    }

    func moveLayer(id: UUID, direction: Int) {
        guard let idx = document.layers.index(of: id) else { return }
        let target = idx + direction
        guard target >= 0 && target < document.layers.count else { return }
        execute(ReorderLayerCommand(layerID: id, to: target))
    }

    func setLayerVisible(id: UUID, visible: Bool) {
        execute(SetLayerPropertyCommand(layerID: id, property: .visible(visible)))
    }

    func setLayerOpacity(id: UUID, opacity: Float) {
        execute(SetLayerPropertyCommand(layerID: id, property: .opacity(opacity)))
    }

    func setLayerBlendMode(id: UUID, blendMode: PaintDropCore.BlendMode) {
        execute(SetLayerPropertyCommand(layerID: id, property: .blendMode(blendMode)))
    }

    // MARK: - Selection actions

    func selectAll() {
        selectionMask = SelectionMask(size: document.size, filled: 255)
        onCanvasNeedsDisplay?()
    }

    func deselect() {
        selectionMask = nil
        onCanvasNeedsDisplay?()
    }

    func invertSelection() {
        var mask = selectionMask ?? SelectionMask(size: document.size, filled: 0)
        mask.invert()
        selectionMask = mask.isEmpty ? nil : mask
        onCanvasNeedsDisplay?()
    }

    func applyFeatherToSelection() {
        guard var mask = selectionMask, selectionFeather > 0 else { return }
        mask.feather(radius: selectionFeather)
        selectionMask = mask
        onCanvasNeedsDisplay?()
    }

    func clearSelectionPixels() {
        guard let mask = selectionMask, !mask.isEmpty else { return }
        if let cmd = RasterOperations.clearSelection(
            layerID: activeLayerID,
            selection: mask,
            document: document,
            pool: tilePool
        ) {
            execute(cmd)
        }
    }

    // MARK: - Transforms

    func applyTransform(_ op: DocumentTransformOp) {
        guard let cmd = RasterOperations.transformDocument(op, document: document, pool: tilePool) else {
            return
        }
        execute(cmd)
        selectionMask = nil
        viewport.documentSize = document.size
        viewport.fitToViewport(padding: 48)
        onTitleNeedsUpdate?()
        onCanvasNeedsDisplay?()
    }

    func cropToSelection() {
        guard let rect = selectionMask?.boundingBox(), !rect.isEmpty else { return }
        applyTransform(.crop(rect))
    }

    // MARK: - Free Transform

    func beginFreeTransform() {
        guard let preview = RasterOperations.extractLayerTransformPreview(
            layerID: activeLayerID,
            document: document,
            pool: tilePool
        ) else {
            freeTransform = nil
            return
        }
        freeTransform = FreeTransformSession(
            layerID: activeLayerID,
            sourceBounds: preview.bounds,
            sourceImage: preview.cgImage
        )
        compositor.invalidateAll()
        onCanvasNeedsDisplay?()
    }

    func commitFreeTransform() {
        guard let ft = freeTransform else { return }
        freeTransform = nil
        if let cmd = RasterOperations.freeTransformLayer(
            layerID: ft.layerID,
            sourceBounds: ft.sourceBounds,
            sourceImage: ft.sourceImage,
            translationX: ft.translationX,
            translationY: ft.translationY,
            scaleX: ft.scaleX,
            scaleY: ft.scaleY,
            rotationRadians: ft.rotationRadians,
            document: document,
            pool: tilePool
        ) {
            execute(cmd)
        } else {
            compositor.invalidateAll()
            onCanvasNeedsDisplay?()
        }
        if activeTool == .freeTransform {
            activeTool = .move
        }
    }

    func cancelFreeTransform() {
        guard freeTransform != nil else { return }
        freeTransform = nil
        compositor.invalidateAll()
        onCanvasNeedsDisplay?()
        if activeTool == .freeTransform {
            activeTool = .move
        }
    }

    func renderDragOutPNGData() -> Data? {
        guard let cg = ImageIOBridge.renderFlattenedCGImage(
            document: document,
            pool: tilePool,
            compositor: compositor
        ) else { return nil }
        if let rect = selectionMask?.boundingBox(), !rect.isEmpty,
           let cropped = cg.cropping(to: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)) {
            return ImageIOBridge.encodePNGData(cropped)
        }
        return ImageIOBridge.encodePNGData(cg)
    }

    // MARK: - Clipboard

    func copyToClipboard() {
        guard let cg = ImageIOBridge.renderFlattenedCGImage(
            document: document,
            pool: tilePool,
            compositor: compositor
        ) else { return }

        let finalImage: CGImage
        if let rect = selectionMask?.boundingBox(), !rect.isEmpty,
           let cropped = cg.cropping(to: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)) {
            finalImage = cropped
        } else {
            finalImage = cg
        }

        let nsImage = NSImage(cgImage: finalImage, size: NSSize(width: finalImage.width, height: finalImage.height))
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([nsImage])
    }

    func cutToClipboard() {
        copyToClipboard()
        clearSelectionPixels()
    }

    func pasteFromClipboard() {
        let pb = NSPasteboard.general
        guard let nsImage = NSImage(pasteboard: pb),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }
        let (_, tileStore) = ImageIOBridge.importCGImage(cgImage, into: tilePool)
        let layer = Layer(name: "Pasted Layer", kind: .raster(tileStore))
        execute(AddLayerCommand(node: .layer(layer)))
        activeLayerID = layer.id
    }

    // MARK: - File I/O

    func save(to url: URL) throws {
        let ext = url.pathExtension.lowercased()
        if ext == "pdrop" {
            let thumb = ImageIOBridge.renderThumbnailPNGData(
                document: document,
                pool: tilePool,
                compositor: compositor,
                maxEdge: 512
            )
            try PdropDocumentCodec.save(document: document, store: tilePool, to: url, thumbnailPNG: thumb)
        } else if let fmt = ExportImageFormat(rawValue: ext == "jpg" ? "jpeg" : ext) {
            try ImageIOBridge.exportDocument(
                document: document,
                pool: tilePool,
                compositor: compositor,
                to: url,
                format: fmt
            )
        } else {
            let pdropURL = url.appendingPathExtension("pdrop")
            let thumb = ImageIOBridge.renderThumbnailPNGData(
                document: document,
                pool: tilePool,
                compositor: compositor,
                maxEdge: 512
            )
            try PdropDocumentCodec.save(document: document, store: tilePool, to: pdropURL, thumbnailPNG: thumb)
            fileURL = pdropURL
            isDirty = false
            NSDocumentController.shared.noteNewRecentDocumentURL(pdropURL)
            onTitleNeedsUpdate?()
            return
        }
        fileURL = url
        isDirty = false
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        onTitleNeedsUpdate?()
    }

    func export(to url: URL, format: ExportImageFormat) throws {
        try ImageIOBridge.exportDocument(
            document: document,
            pool: tilePool,
            compositor: compositor,
            to: url,
            format: format
        )
    }

    // MARK: - Navigator thumbnail & internal refresh

    func refreshNavigatorThumbnail() {
        if let cg = ImageIOBridge.renderFlattenedCGImage(
            document: document,
            pool: tilePool,
            compositor: compositor,
            maxEdge: 220
        ) {
            navigatorImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
    }

    private func ensureValidActiveLayer() {
        if document.layers.layer(withID: activeLayerID) == nil {
            activeLayerID = document.layers.nodes.last?.id ?? UUID()
        }
    }

    private func markMutated() {
        isDirty = true
        revision &+= 1
        refreshNavigatorThumbnail()
        onTitleNeedsUpdate?()
        onCanvasNeedsDisplay?()
    }
}

extension ColorRGBA {
    var swiftUIColor: Color {
        Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }

    static func fromSwiftUIColor(_ color: Color) -> ColorRGBA {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        return ColorRGBA(
            r: Float(ns.redComponent),
            g: Float(ns.greenComponent),
            b: Float(ns.blueComponent),
            a: Float(ns.alphaComponent)
        )
    }
}
