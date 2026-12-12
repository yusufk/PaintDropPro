import CoreGraphics
import Foundation
import ImageIO
import PaintDropCore
import UniformTypeIdentifiers

public enum ImageIOError: Error, Sendable {
    case unreadableImage(URL)
    case exportFailed(URL)
}

public enum ExportImageFormat: String, CaseIterable, Sendable {
    case png
    case jpeg
    case tiff
    case heic

    public var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .tiff: return .tiff
        case .heic: return .heic
        }
    }

    public var fileExtension: String {
        rawValue
    }

    public var displayName: String {
        rawValue.uppercased()
    }
}

public enum ImageIOBridge {
    /// Imports a flat image file (PNG, JPEG, TIFF, HEIC, GIF, BMP) into a single-layer Document.
    public static func importDocument(from url: URL, pool: TileTexturePool) throws -> Document {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageIOError.unreadableImage(url)
        }
        let (size, tileStore) = importCGImage(cgImage, into: pool)
        let layer = Layer(
            name: url.deletingPathExtension().lastPathComponent,
            visible: true,
            opacity: 1.0,
            blendMode: .normal,
            kind: .raster(tileStore)
        )
        return Document(size: size, layers: LayerTree(nodes: [.layer(layer)]))
    }

    /// Converts a CGImage into sparse 256x256 premultiplied rgba16Float tiles on the given pool.
    public static func importCGImage(_ cgImage: CGImage, into pool: TileTexturePool) -> (PixelSize, TileStore) {
        let width = max(1, cgImage.width)
        let height = max(1, cgImage.height)
        let size = PixelSize(width: width, height: height)

        let bytesPerRow = width * 4
        var rgba8 = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        rgba8.withUnsafeMutableBytes { rawBuf in
            if let ctx = CGContext(
                data: rawBuf.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) {
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }

        // Precompute UInt8 (0..255) -> IEEE 754 float16 lookup table for fast conversion
        let lut: [UInt16] = (0..<256).map { HalfFloat.fromFloat(Float($0) / 255.0) }

        let ts = TileConstants.tileSize
        var tiles: [TileCoord: TileID] = [:]
        var tileBuffer = Data(count: TileConstants.bytesPerTile)

        for ty in 0..<size.tileRows {
            let y0 = ty * ts
            let h = min(ts, height - y0)
            for tx in 0..<size.tileColumns {
                let x0 = tx * ts
                let w = min(ts, width - x0)

                var hasNonZero = false
                tileBuffer.withUnsafeMutableBytes { rawOut in
                    let out = rawOut.bindMemory(to: UInt16.self)
                    out.initialize(repeating: 0)
                    for row in 0..<h {
                        let srcRowBase = (y0 + row) * bytesPerRow + x0 * 4
                        let dstRowBase = row * ts * 4
                        for col in 0..<w {
                            let s = srcRowBase + col * 4
                            let a = rgba8[s + 3]
                            if a != 0 {
                                hasNonZero = true
                                let d = dstRowBase + col * 4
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

        return (size, TileStore(tiles: tiles))
    }

    /// Flattens the document through the Metal compositor into an sRGB CGImage.
    public static func renderFlattenedCGImage(
        document: Document,
        pool: TileTexturePool,
        compositor: TileCompositor,
        maxEdge: Int? = nil
    ) -> CGImage? {
        compositor.compositeAllTiles(for: document, pool: pool)

        let width = document.size.width
        let height = document.size.height
        let bytesPerRow = width * 4
        var rgba8 = [UInt8](repeating: 0, count: height * bytesPerRow)
        let ts = TileConstants.tileSize

        for ty in 0..<document.size.tileRows {
            let y0 = ty * ts
            let h = min(ts, height - y0)
            for tx in 0..<document.size.tileColumns {
                let coord = TileCoord(x: tx, y: ty)
                guard let tileData = compositor.readCachedTileData(at: coord) else { continue }
                let x0 = tx * ts
                let w = min(ts, width - x0)

                tileData.withUnsafeBytes { rawIn in
                    let src = rawIn.bindMemory(to: UInt16.self)
                    for row in 0..<h {
                        let srcRowBase = row * ts * 4
                        let dstRowBase = (y0 + row) * bytesPerRow + x0 * 4
                        for col in 0..<w {
                            let s = srcRowBase + col * 4
                            let d = dstRowBase + col * 4
                            let r = HalfFloat.toFloat(src[s])
                            let g = HalfFloat.toFloat(src[s + 1])
                            let b = HalfFloat.toFloat(src[s + 2])
                            let a = HalfFloat.toFloat(src[s + 3])
                            rgba8[d] = UInt8(max(0, min(255, Int(round(r * 255.0)))))
                            rgba8[d + 1] = UInt8(max(0, min(255, Int(round(g * 255.0)))))
                            rgba8[d + 2] = UInt8(max(0, min(255, Int(round(b * 255.0)))))
                            rgba8[d + 3] = UInt8(max(0, min(255, Int(round(a * 255.0)))))
                        }
                    }
                }
            }
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let provider = CGDataProvider(data: Data(rgba8) as CFData),
              let fullImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            return nil
        }

        guard let maxEdge, max(width, height) > maxEdge else {
            return fullImage
        }

        let scale = Double(maxEdge) / Double(max(width, height))
        let thumbW = max(1, Int(round(Double(width) * scale)))
        let thumbH = max(1, Int(round(Double(height) * scale)))
        guard let ctx = CGContext(
            data: nil,
            width: thumbW,
            height: thumbH,
            bitsPerComponent: 8,
            bytesPerRow: thumbW * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return fullImage
        }
        ctx.interpolationQuality = .medium
        ctx.draw(fullImage, in: CGRect(x: 0, y: 0, width: thumbW, height: thumbH))
        return ctx.makeImage()
    }

    /// Exports the flattened document to PNG, JPEG, TIFF, or HEIC.
    public static func exportDocument(
        document: Document,
        pool: TileTexturePool,
        compositor: TileCompositor,
        to url: URL,
        format: ExportImageFormat,
        compressionQuality: Double = 0.92
    ) throws {
        guard let image = renderFlattenedCGImage(document: document, pool: pool, compositor: compositor) else {
            throw ImageIOError.exportFailed(url)
        }
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageIOError.exportFailed(url)
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: compressionQuality
        ]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ImageIOError.exportFailed(url)
        }
    }

    public static func encodePNGData(_ cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return data as Data
    }

    public static func renderThumbnailPNGData(
        document: Document,
        pool: TileTexturePool,
        compositor: TileCompositor,
        maxEdge: Int = 512
    ) -> Data? {
        guard let cg = renderFlattenedCGImage(
            document: document,
            pool: pool,
            compositor: compositor,
            maxEdge: maxEdge
        ) else {
            return nil
        }
        return encodePNGData(cg)
    }
}
