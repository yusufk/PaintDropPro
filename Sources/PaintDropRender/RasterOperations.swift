import CoreGraphics
import Foundation
import PaintDropCore

public enum DocumentTransformOp: Sendable {
    case crop(IntRect)
    case resize(PixelSize)
    case canvasSize(PixelSize)
    case rotate90CW
    case rotate90CCW
    case rotate180
    case flipHorizontal
    case flipVertical

    public var displayName: String {
        switch self {
        case .crop: return "Crop"
        case .resize: return "Resize Image"
        case .canvasSize: return "Canvas Size"
        case .rotate90CW: return "Rotate 90° CW"
        case .rotate90CCW: return "Rotate 90° CCW"
        case .rotate180: return "Rotate 180°"
        case .flipHorizontal: return "Flip Horizontal"
        case .flipVertical: return "Flip Vertical"
        }
    }
}

public enum RasterOperations {
    // MARK: - Eyedropper

    /// Samples the composited pixel colour at `(x, y)` in document coordinates (unpremultiplied straight RGBA).
    public static func sampleColor(
        x: Int,
        y: Int,
        document: Document,
        compositor: TileCompositor,
        pool: TileTexturePool
    ) -> ColorRGBA {
        guard x >= 0, x < document.size.width, y >= 0, y < document.size.height else {
            return .clear
        }
        let ts = TileConstants.tileSize
        let coord = TileCoord(x: x / ts, y: y / ts)
        if compositor.hasDirtyTiles || compositor.readCachedTilePixel(at: coord, x: x % ts, y: y % ts) == nil {
            compositor.compositeAllTiles(for: document, pool: pool)
        }
        guard let premult = compositor.readCachedTilePixel(at: coord, x: x % ts, y: y % ts) else {
            return .clear
        }
        guard premult.a > 1e-5 else { return .clear }
        return ColorRGBA(
            r: max(0, min(1, premult.r / premult.a)),
            g: max(0, min(1, premult.g / premult.a)),
            b: max(0, min(1, premult.b / premult.a)),
            a: max(0, min(1, premult.a))
        )
    }

    // MARK: - Flood Fill & Magic Wand

    /// 4-connected scanline flood fill on a raster layer, returning a RasterPatchCommand.
    /// When `sampleAllLayers` is true and `compositor` is provided, tolerance is evaluated against
    /// the composited document pixels while the fill writes into `layerID`.
    public static func floodFill(
        seedX: Int,
        seedY: Int,
        fillColor: ColorRGBA,
        tolerance: Float,
        layerID: UUID,
        selection: SelectionMask?,
        document: Document,
        pool: TileTexturePool,
        compositor: TileCompositor? = nil,
        sampleAllLayers: Bool = false
    ) -> RasterPatchCommand? {
        let w = document.size.width
        let h = document.size.height
        guard seedX >= 0, seedX < w, seedY >= 0, seedY < h else { return nil }
        if let sel = selection, !sel.isEmpty, sel.value(x: seedX, y: seedY) == 0 {
            return nil
        }
        guard let layer = document.layers.layer(withID: layerID),
              case .raster(let tileStore) = layer.kind else {
            return nil
        }

        var buf = unpackLayerToRGBA8(tileStore: tileStore, size: document.size, pool: pool)
        let sampleBuf: [UInt8]
        if sampleAllLayers, let compositor {
            sampleBuf = unpackCompositedToRGBA8(document: document, compositor: compositor, pool: pool)
        } else {
            sampleBuf = buf
        }

        let seedIdx = (seedY * w + seedX) * 4
        let sr = Int(sampleBuf[seedIdx])
        let sg = Int(sampleBuf[seedIdx + 1])
        let sb = Int(sampleBuf[seedIdx + 2])
        let sa = Int(sampleBuf[seedIdx + 3])

        let fillA = max(0, min(1, fillColor.a))
        let fr = UInt8(max(0, min(255, Int(round(fillColor.r * fillA * 255.0)))))
        let fg = UInt8(max(0, min(255, Int(round(fillColor.g * fillA * 255.0)))))
        let fb = UInt8(max(0, min(255, Int(round(fillColor.b * fillA * 255.0)))))
        let fa = UInt8(max(0, min(255, Int(round(fillA * 255.0)))))

        let tolInt = Int(round(max(0, min(1, tolerance)) * 255.0))
        if !sampleAllLayers && abs(sr - Int(fr)) <= 1 && abs(sg - Int(fg)) <= 1 && abs(sb - Int(fb)) <= 1 && abs(sa - Int(fa)) <= 1 {
            return nil
        }

        let hasSelection = selection != nil && !(selection!.isEmpty)
        var visited = [UInt8](repeating: 0, count: w * h)
        var touchedTiles: Set<TileCoord> = []
        let ts = TileConstants.tileSize

        @inline(__always)
        func matches(_ x: Int, _ y: Int) -> Bool {
            let p = y * w + x
            if visited[p] != 0 { return false }
            if hasSelection && selection!.alpha[p] == 0 { return false }
            let idx = p * 4
            return abs(Int(sampleBuf[idx]) - sr) <= tolInt
                && abs(Int(sampleBuf[idx + 1]) - sg) <= tolInt
                && abs(Int(sampleBuf[idx + 2]) - sb) <= tolInt
                && abs(Int(sampleBuf[idx + 3]) - sa) <= tolInt
        }

        var stack: [(Int, Int)] = [(seedX, seedY)]
        stack.reserveCapacity(4096)

        while let (x, y) = stack.popLast() {
            var lx = x
            while lx > 0 && matches(lx - 1, y) { lx -= 1 }
            var rx = x
            while rx + 1 < w && matches(rx + 1, y) { rx += 1 }

            var aboveAdded = false
            var belowAdded = false

            for cx in lx...rx {
                let p = y * w + cx
                visited[p] = 1
                let idx = p * 4
                buf[idx] = fr
                buf[idx + 1] = fg
                buf[idx + 2] = fb
                buf[idx + 3] = fa
                touchedTiles.insert(TileCoord(x: cx / ts, y: y / ts))

                if y > 0 {
                    let m = matches(cx, y - 1)
                    if m && !aboveAdded {
                        stack.append((cx, y - 1))
                        aboveAdded = true
                    } else if !m {
                        aboveAdded = false
                    }
                }
                if y + 1 < h {
                    let m = matches(cx, y + 1)
                    if m && !belowAdded {
                        stack.append((cx, y + 1))
                        belowAdded = true
                    } else if !m {
                        belowAdded = false
                    }
                }
            }
        }

        guard !touchedTiles.isEmpty else { return nil }
        return buildPatchCommand(
            name: "Flood Fill",
            layerID: layerID,
            originalStore: tileStore,
            updatedRGBA8: buf,
            size: document.size,
            touchedCoords: touchedTiles,
            pool: pool
        )
    }

    /// Contiguous Magic Wand (fuzzy) selection based on colour tolerance.
    /// Defaults to sampling the composited image when `sampleAllLayers` is true.
    public static func magicWand(
        seedX: Int,
        seedY: Int,
        tolerance: Float,
        layerID: UUID,
        mode: SelectionCombineMode,
        existing: SelectionMask?,
        document: Document,
        pool: TileTexturePool,
        compositor: TileCompositor? = nil,
        sampleAllLayers: Bool = true
    ) -> SelectionMask {
        var mask = existing ?? SelectionMask(size: document.size)
        let w = document.size.width
        let h = document.size.height
        guard seedX >= 0, seedX < w, seedY >= 0, seedY < h else { return mask }

        let buf: [UInt8]
        if sampleAllLayers, let compositor {
            buf = unpackCompositedToRGBA8(document: document, compositor: compositor, pool: pool)
        } else {
            guard let layer = document.layers.layer(withID: layerID),
                  case .raster(let tileStore) = layer.kind else {
                return mask
            }
            buf = unpackLayerToRGBA8(tileStore: tileStore, size: document.size, pool: pool)
        }
        let seedIdx = (seedY * w + seedX) * 4
        let sr = Int(buf[seedIdx])
        let sg = Int(buf[seedIdx + 1])
        let sb = Int(buf[seedIdx + 2])
        let sa = Int(buf[seedIdx + 3])
        let tolInt = Int(round(max(0, min(1, tolerance)) * 255.0))

        var incoming = [UInt8](repeating: 0, count: w * h)

        @inline(__always)
        func matches(_ x: Int, _ y: Int) -> Bool {
            let p = y * w + x
            if incoming[p] != 0 { return false }
            let idx = p * 4
            return abs(Int(buf[idx]) - sr) <= tolInt
                && abs(Int(buf[idx + 1]) - sg) <= tolInt
                && abs(Int(buf[idx + 2]) - sb) <= tolInt
                && abs(Int(buf[idx + 3]) - sa) <= tolInt
        }

        var stack: [(Int, Int)] = [(seedX, seedY)]
        stack.reserveCapacity(4096)
        while let (x, y) = stack.popLast() {
            var lx = x
            while lx > 0 && matches(lx - 1, y) { lx -= 1 }
            var rx = x
            while rx + 1 < w && matches(rx + 1, y) { rx += 1 }
            var above = false
            var below = false
            for cx in lx...rx {
                incoming[y * w + cx] = 255
                if y > 0 {
                    let m = matches(cx, y - 1)
                    if m && !above { stack.append((cx, y - 1)); above = true } else if !m { above = false }
                }
                if y + 1 < h {
                    let m = matches(cx, y + 1)
                    if m && !below { stack.append((cx, y + 1)); below = true } else if !m { below = false }
                }
            }
        }

        mask.applyMask(incoming, mode: mode)
        return mask
    }

    // MARK: - Clear Selection & Translate Layer

    public static func clearSelection(
        layerID: UUID,
        selection: SelectionMask,
        document: Document,
        pool: TileTexturePool
    ) -> RasterPatchCommand? {
        guard !selection.isEmpty,
              let layer = document.layers.layer(withID: layerID),
              case .raster(let tileStore) = layer.kind else {
            return nil
        }

        let w = document.size.width
        let h = document.size.height
        var buf = unpackLayerToRGBA8(tileStore: tileStore, size: document.size, pool: pool)
        var touched: Set<TileCoord> = []
        let ts = TileConstants.tileSize

        for y in 0..<h {
            let row = y * w
            for x in 0..<w {
                let selA = selection.alpha[row + x]
                if selA == 0 { continue }
                let idx = (row + x) * 4
                if buf[idx + 3] == 0 { continue }
                let keep = 1.0 - Float(selA) / 255.0
                buf[idx] = UInt8(Float(buf[idx]) * keep)
                buf[idx + 1] = UInt8(Float(buf[idx + 1]) * keep)
                buf[idx + 2] = UInt8(Float(buf[idx + 2]) * keep)
                buf[idx + 3] = UInt8(Float(buf[idx + 3]) * keep)
                touched.insert(TileCoord(x: x / ts, y: y / ts))
            }
        }

        guard !touched.isEmpty else { return nil }
        return buildPatchCommand(
            name: "Clear Selection",
            layerID: layerID,
            originalStore: tileStore,
            updatedRGBA8: buf,
            size: document.size,
            touchedCoords: touched,
            pool: pool
        )
    }

    public static func translateLayer(
        layerID: UUID,
        dx: Int,
        dy: Int,
        document: Document,
        pool: TileTexturePool
    ) -> RasterPatchCommand? {
        guard dx != 0 || dy != 0,
              let layer = document.layers.layer(withID: layerID),
              case .raster(let tileStore) = layer.kind,
              !tileStore.isEmpty else {
            return nil
        }

        let w = document.size.width
        let h = document.size.height
        let src = unpackLayerToRGBA8(tileStore: tileStore, size: document.size, pool: pool)
        var dst = [UInt8](repeating: 0, count: w * h * 4)

        for y in 0..<h {
            let sy = y - dy
            if sy < 0 || sy >= h { continue }
            for x in 0..<w {
                let sx = x - dx
                if sx < 0 || sx >= w { continue }
                let sIdx = (sy * w + sx) * 4
                let dIdx = (y * w + x) * 4
                dst[dIdx] = src[sIdx]
                dst[dIdx + 1] = src[sIdx + 1]
                dst[dIdx + 2] = src[sIdx + 2]
                dst[dIdx + 3] = src[sIdx + 3]
            }
        }

        var allCoords: Set<TileCoord> = Set(tileStore.tiles.keys)
        for ty in 0..<document.size.tileRows {
            for tx in 0..<document.size.tileColumns {
                allCoords.insert(TileCoord(x: tx, y: ty))
            }
        }
        return buildPatchCommand(
            name: "Move Layer",
            layerID: layerID,
            originalStore: tileStore,
            updatedRGBA8: dst,
            size: document.size,
            touchedCoords: allCoords,
            pool: pool
        )
    }

    // MARK: - Free Transform

    public struct LayerTransformPreview {
        public let bounds: IntRect
        public let cgImage: CGImage
    }

    /// Extracts the tight opaque bounding box and CGImage for a raster layer (for interactive Free Transform).
    public static func extractLayerTransformPreview(
        layerID: UUID,
        document: Document,
        pool: TileTexturePool
    ) -> LayerTransformPreview? {
        guard let layer = document.layers.layer(withID: layerID),
              case .raster(let tileStore) = layer.kind,
              !tileStore.isEmpty else {
            return nil
        }

        let w = document.size.width
        let h = document.size.height
        let rgba8 = unpackLayerToRGBA8(tileStore: tileStore, size: document.size, pool: pool)

        var minX = w
        var minY = h
        var maxX = -1
        var maxY = -1
        for y in 0..<h {
            let row = y * w
            for x in 0..<w {
                if rgba8[(row + x) * 4 + 3] > 0 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX && maxY >= minY else { return nil }
        let bounds = IntRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)

        let bw = bounds.width
        let bh = bounds.height
        var cropped = [UInt8](repeating: 0, count: bw * bh * 4)
        for row in 0..<bh {
            let srcStart = ((bounds.y + row) * w + bounds.x) * 4
            let dstStart = row * bw * 4
            cropped[dstStart..<(dstStart + bw * 4)] = rgba8[srcStart..<(srcStart + bw * 4)]
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let provider = CGDataProvider(data: Data(cropped) as CFData),
              let cg = CGImage(
                  width: bw,
                  height: bh,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bw * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            return nil
        }

        return LayerTransformPreview(bounds: bounds, cgImage: cg)
    }

    /// Commits a Free Transform (translation, scale, clockwise screen rotation in radians) on a raster layer.
    public static func freeTransformLayer(
        layerID: UUID,
        sourceBounds: IntRect,
        sourceImage: CGImage,
        translationX: CGFloat,
        translationY: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat,
        rotationRadians: CGFloat,
        document: Document,
        pool: TileTexturePool
    ) -> RasterPatchCommand? {
        guard let layer = document.layers.layer(withID: layerID),
              case .raster(let tileStore) = layer.kind else {
            return nil
        }

        let w = document.size.width
        let h = document.size.height
        var dst = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        dst.withUnsafeMutableBytes { rawOut in
            guard let ctx = CGContext(
                data: rawOut.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return }

            ctx.interpolationQuality = .high
            let cxDoc = CGFloat(sourceBounds.x) + CGFloat(sourceBounds.width) * 0.5 + translationX
            let cyDoc = CGFloat(sourceBounds.y) + CGFloat(sourceBounds.height) * 0.5 + translationY
            // Unflipped CGContext has origin at bottom-left, so convert top-left doc Y -> CG Y
            ctx.translateBy(x: cxDoc, y: CGFloat(h) - cyDoc)
            ctx.rotate(by: -rotationRadians)
            ctx.scaleBy(x: scaleX, y: scaleY)

            let drawRect = CGRect(
                x: -CGFloat(sourceBounds.width) * 0.5,
                y: -CGFloat(sourceBounds.height) * 0.5,
                width: CGFloat(sourceBounds.width),
                height: CGFloat(sourceBounds.height)
            )
            ctx.draw(sourceImage, in: drawRect)
        }

        var allCoords: Set<TileCoord> = Set(tileStore.tiles.keys)
        for ty in 0..<document.size.tileRows {
            for tx in 0..<document.size.tileColumns {
                allCoords.insert(TileCoord(x: tx, y: ty))
            }
        }
        return buildPatchCommand(
            name: "Free Transform",
            layerID: layerID,
            originalStore: tileStore,
            updatedRGBA8: dst,
            size: document.size,
            touchedCoords: allCoords,
            pool: pool
        )
    }

    // MARK: - Document Transforms (Crop, Resize, Canvas Size, Rotate, Flip)

    public static func transformDocument(
        _ op: DocumentTransformOp,
        document: Document,
        pool: TileTexturePool
    ) -> TransformDocumentCommand? {
        let oldSize = document.size
        let newSize: PixelSize
        switch op {
        case .crop(let rect):
            guard rect.width > 0 && rect.height > 0 else { return nil }
            newSize = PixelSize(width: rect.width, height: rect.height)
        case .resize(let s), .canvasSize(let s):
            newSize = s
        case .rotate90CW, .rotate90CCW:
            newSize = PixelSize(width: oldSize.height, height: oldSize.width)
        case .rotate180, .flipHorizontal, .flipVertical:
            newSize = oldSize
        }

        let transformedNodes = transformNodes(
            document.layers.nodes,
            op: op,
            oldSize: oldSize,
            newSize: newSize,
            pool: pool
        )

        return TransformDocumentCommand(
            name: op.displayName,
            beforeSize: oldSize,
            afterSize: newSize,
            beforeLayers: document.layers,
            afterLayers: LayerTree(nodes: transformedNodes)
        )
    }

    private static func transformNodes(
        _ nodes: [LayerNode],
        op: DocumentTransformOp,
        oldSize: PixelSize,
        newSize: PixelSize,
        pool: TileTexturePool
    ) -> [LayerNode] {
        nodes.map { node in
            switch node {
            case .layer(var layer):
                if case .raster(let tileStore) = layer.kind, !tileStore.isEmpty {
                    let transformed = transformTileStore(
                        tileStore,
                        op: op,
                        oldSize: oldSize,
                        newSize: newSize,
                        pool: pool
                    )
                    layer.kind = .raster(transformed)
                }
                return .layer(layer)
            case .group(var group):
                group.children = transformNodes(
                    group.children,
                    op: op,
                    oldSize: oldSize,
                    newSize: newSize,
                    pool: pool
                )
                return .group(group)
            }
        }
    }

    private static func transformTileStore(
        _ tileStore: TileStore,
        op: DocumentTransformOp,
        oldSize: PixelSize,
        newSize: PixelSize,
        pool: TileTexturePool
    ) -> TileStore {
        let src = unpackLayerToRGBA8(tileStore: tileStore, size: oldSize, pool: pool)
        let ow = oldSize.width
        let oh = oldSize.height
        let nw = newSize.width
        let nh = newSize.height

        var dst = [UInt8](repeating: 0, count: nw * nh * 4)

        switch op {
        case .crop(let rect):
            for y in 0..<nh {
                let sy = rect.y + y
                if sy < 0 || sy >= oh { continue }
                for x in 0..<nw {
                    let sx = rect.x + x
                    if sx < 0 || sx >= ow { continue }
                    let s = (sy * ow + sx) * 4
                    let d = (y * nw + x) * 4
                    dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]; dst[d + 3] = src[s + 3]
                }
            }
        case .canvasSize:
            let offsetX = (nw - ow) / 2
            let offsetY = (nh - oh) / 2
            for y in 0..<nh {
                let sy = y - offsetY
                if sy < 0 || sy >= oh { continue }
                for x in 0..<nw {
                    let sx = x - offsetX
                    if sx < 0 || sx >= ow { continue }
                    let s = (sy * ow + sx) * 4
                    let d = (y * nw + x) * 4
                    dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]; dst[d + 3] = src[s + 3]
                }
            }
        case .resize:
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            if let provider = CGDataProvider(data: Data(src) as CFData),
               let cg = CGImage(
                   width: ow,
                   height: oh,
                   bitsPerComponent: 8,
                   bitsPerPixel: 32,
                   bytesPerRow: ow * 4,
                   space: colorSpace,
                   bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                   provider: provider,
                   decode: nil,
                   shouldInterpolate: true,
                   intent: .defaultIntent
               ) {
                dst.withUnsafeMutableBytes { rawOut in
                    if let ctx = CGContext(
                        data: rawOut.baseAddress,
                        width: nw,
                        height: nh,
                        bitsPerComponent: 8,
                        bytesPerRow: nw * 4,
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                    ) {
                        ctx.interpolationQuality = .high
                        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: nw, height: nh))
                    }
                }
            }
        case .rotate90CW:
            for y in 0..<oh {
                for x in 0..<ow {
                    let nx = oh - 1 - y
                    let ny = x
                    let s = (y * ow + x) * 4
                    let d = (ny * nw + nx) * 4
                    dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]; dst[d + 3] = src[s + 3]
                }
            }
        case .rotate90CCW:
            for y in 0..<oh {
                for x in 0..<ow {
                    let nx = y
                    let ny = ow - 1 - x
                    let s = (y * ow + x) * 4
                    let d = (ny * nw + nx) * 4
                    dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]; dst[d + 3] = src[s + 3]
                }
            }
        case .rotate180:
            for y in 0..<oh {
                for x in 0..<ow {
                    let nx = ow - 1 - x
                    let ny = oh - 1 - y
                    let s = (y * ow + x) * 4
                    let d = (ny * nw + nx) * 4
                    dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]; dst[d + 3] = src[s + 3]
                }
            }
        case .flipHorizontal:
            for y in 0..<oh {
                for x in 0..<ow {
                    let nx = ow - 1 - x
                    let s = (y * ow + x) * 4
                    let d = (y * nw + nx) * 4
                    dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]; dst[d + 3] = src[s + 3]
                }
            }
        case .flipVertical:
            for y in 0..<oh {
                let ny = oh - 1 - y
                for x in 0..<ow {
                    let s = (y * ow + x) * 4
                    let d = (ny * nw + x) * 4
                    dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]; dst[d + 3] = src[s + 3]
                }
            }
        }

        return packRGBA8ToTileStore(rgba8: dst, size: newSize, pool: pool)
    }

    // MARK: - Helpers

    private static func unpackCompositedToRGBA8(
        document: Document,
        compositor: TileCompositor,
        pool: TileTexturePool
    ) -> [UInt8] {
        compositor.compositeAllTiles(for: document, pool: pool)
        let w = document.size.width
        let h = document.size.height
        let bytesPerRow = w * 4
        var rgba8 = [UInt8](repeating: 0, count: h * bytesPerRow)
        let ts = TileConstants.tileSize

        for ty in 0..<document.size.tileRows {
            let y0 = ty * ts
            let th = min(ts, h - y0)
            for tx in 0..<document.size.tileColumns {
                guard let tileData = compositor.readCachedTileData(at: TileCoord(x: tx, y: ty)) else { continue }
                let x0 = tx * ts
                let tw = min(ts, w - x0)
                tileData.withUnsafeBytes { rawIn in
                    let src = rawIn.bindMemory(to: UInt16.self)
                    for row in 0..<th {
                        let srcRow = row * ts * 4
                        let dstRow = (y0 + row) * bytesPerRow + x0 * 4
                        for col in 0..<tw {
                            let s = srcRow + col * 4
                            let d = dstRow + col * 4
                            rgba8[d] = UInt8(max(0, min(255, Int(round(HalfFloat.toFloat(src[s]) * 255.0)))))
                            rgba8[d + 1] = UInt8(max(0, min(255, Int(round(HalfFloat.toFloat(src[s + 1]) * 255.0)))))
                            rgba8[d + 2] = UInt8(max(0, min(255, Int(round(HalfFloat.toFloat(src[s + 2]) * 255.0)))))
                            rgba8[d + 3] = UInt8(max(0, min(255, Int(round(HalfFloat.toFloat(src[s + 3]) * 255.0)))))
                        }
                    }
                }
            }
        }
        return rgba8
    }

    private static func unpackLayerToRGBA8(
        tileStore: TileStore,
        size: PixelSize,
        pool: TileTexturePool
    ) -> [UInt8] {
        let w = size.width
        let h = size.height
        let bytesPerRow = w * 4
        var rgba8 = [UInt8](repeating: 0, count: h * bytesPerRow)
        let ts = TileConstants.tileSize

        for (coord, tileID) in tileStore.tiles {
            guard let tileData = pool.readTileData(tileID) else { continue }
            let x0 = coord.x * ts
            let y0 = coord.y * ts
            let tw = min(ts, w - x0)
            let th = min(ts, h - y0)
            guard tw > 0 && th > 0 else { continue }

            tileData.withUnsafeBytes { rawIn in
                let src = rawIn.bindMemory(to: UInt16.self)
                for row in 0..<th {
                    let srcRow = row * ts * 4
                    let dstRow = (y0 + row) * bytesPerRow + x0 * 4
                    for col in 0..<tw {
                        let s = srcRow + col * 4
                        let d = dstRow + col * 4
                        rgba8[d] = UInt8(max(0, min(255, Int(round(HalfFloat.toFloat(src[s]) * 255.0)))))
                        rgba8[d + 1] = UInt8(max(0, min(255, Int(round(HalfFloat.toFloat(src[s + 1]) * 255.0)))))
                        rgba8[d + 2] = UInt8(max(0, min(255, Int(round(HalfFloat.toFloat(src[s + 2]) * 255.0)))))
                        rgba8[d + 3] = UInt8(max(0, min(255, Int(round(HalfFloat.toFloat(src[s + 3]) * 255.0)))))
                    }
                }
            }
        }
        return rgba8
    }

    private static func packRGBA8ToTileStore(
        rgba8: [UInt8],
        size: PixelSize,
        pool: TileTexturePool
    ) -> TileStore {
        let lut: [UInt16] = (0..<256).map { HalfFloat.fromFloat(Float($0) / 255.0) }
        let ts = TileConstants.tileSize
        let w = size.width
        let h = size.height
        let bytesPerRow = w * 4
        var tiles: [TileCoord: TileID] = [:]
        var tileBuffer = Data(count: TileConstants.bytesPerTile)

        for ty in 0..<size.tileRows {
            let y0 = ty * ts
            let th = min(ts, h - y0)
            for tx in 0..<size.tileColumns {
                let x0 = tx * ts
                let tw = min(ts, w - x0)
                var hasNonZero = false
                tileBuffer.withUnsafeMutableBytes { rawOut in
                    let out = rawOut.bindMemory(to: UInt16.self)
                    out.initialize(repeating: 0)
                    for row in 0..<th {
                        let srcRow = (y0 + row) * bytesPerRow + x0 * 4
                        let dstRow = row * ts * 4
                        for col in 0..<tw {
                            let s = srcRow + col * 4
                            let a = rgba8[s + 3]
                            if a != 0 {
                                hasNonZero = true
                                let d = dstRow + col * 4
                                out[d] = lut[Int(rgba8[s])]
                                out[d + 1] = lut[Int(rgba8[s + 1])]
                                out[d + 2] = lut[Int(rgba8[s + 2])]
                                out[d + 3] = lut[Int(a)]
                            }
                        }
                    }
                }
                if hasNonZero {
                    let id = pool.allocateEmptyTile()
                    pool.writeTileData(id, data: tileBuffer)
                    tiles[TileCoord(x: tx, y: ty)] = id
                }
            }
        }
        return TileStore(tiles: tiles)
    }

    private static func buildPatchCommand(
        name: String,
        layerID: UUID,
        originalStore: TileStore,
        updatedRGBA8: [UInt8],
        size: PixelSize,
        touchedCoords: Set<TileCoord>,
        pool: TileTexturePool
    ) -> RasterPatchCommand {
        let lut: [UInt16] = (0..<256).map { HalfFloat.fromFloat(Float($0) / 255.0) }
        let ts = TileConstants.tileSize
        let w = size.width
        let h = size.height
        let bytesPerRow = w * 4

        var beforeTiles: [TileCoord: TileID?] = [:]
        var afterTiles: [TileCoord: TileID?] = [:]
        var tileBuffer = Data(count: TileConstants.bytesPerTile)

        for coord in touchedCoords {
            beforeTiles[coord] = originalStore[coord]
            let x0 = coord.x * ts
            let y0 = coord.y * ts
            let tw = min(ts, w - x0)
            let th = min(ts, h - y0)
            guard tw > 0 && th > 0 else {
                afterTiles[coord] = nil
                continue
            }

            var hasNonZero = false
            tileBuffer.withUnsafeMutableBytes { rawOut in
                let out = rawOut.bindMemory(to: UInt16.self)
                out.initialize(repeating: 0)
                for row in 0..<th {
                    let srcRow = (y0 + row) * bytesPerRow + x0 * 4
                    let dstRow = row * ts * 4
                    for col in 0..<tw {
                        let s = srcRow + col * 4
                        let a = updatedRGBA8[s + 3]
                        if a != 0 {
                            hasNonZero = true
                            let d = dstRow + col * 4
                            out[d] = lut[Int(updatedRGBA8[s])]
                            out[d + 1] = lut[Int(updatedRGBA8[s + 1])]
                            out[d + 2] = lut[Int(updatedRGBA8[s + 2])]
                            out[d + 3] = lut[Int(a)]
                        }
                    }
                }
            }

            if hasNonZero {
                let newID = pool.allocateEmptyTile()
                pool.writeTileData(newID, data: tileBuffer)
                afterTiles[coord] = newID
            } else {
                afterTiles[coord] = nil
            }
        }

        return RasterPatchCommand(
            name: name,
            layerID: layerID,
            beforeTiles: beforeTiles,
            afterTiles: afterTiles
        )
    }
}
