import Foundation
import Metal
import PaintDropCore
import simd

/// Per-tile Metal compositor with dirty tracking and flattened tile caching.
public final class TileCompositor: @unchecked Sendable {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue

    private let clearPipeline: MTLComputePipelineState
    private let compositePipeline: MTLComputePipelineState
    private let checkerPipeline: MTLRenderPipelineState
    private let tilePipeline: MTLRenderPipelineState
    private let nearestSampler: MTLSamplerState
    private let linearSampler: MTLSamplerState

    private let storageMode: MTLStorageMode
    private var cachedTiles: [TileCoord: MTLTexture] = [:]
    private let scratchTile: MTLTexture
    private var dirtyTiles: Set<TileCoord> = []
    private var allDirty: Bool = true

    private struct CompositeUniforms {
        var opacity: Float
        var blendMode: UInt32
        var pad0: UInt32 = 0
        var pad1: UInt32 = 0
    }

    private struct TileQuadUniforms {
        var tileOriginDoc: SIMD2<Float>
        var tileSizeDoc: SIMD2<Float>
        var uvMax: SIMD2<Float>
        var pan: SIMD2<Float>
        var viewportSize: SIMD2<Float>
        var zoom: Float
        var pad: Float = 0
    }

    private struct CheckerUniforms {
        var docSize: SIMD2<Float>
        var pan: SIMD2<Float>
        var viewportSize: SIMD2<Float>
        var zoom: Float
        var checkerSize: Float
    }

    public init(
        device: MTLDevice,
        commandQueue: MTLCommandQueue,
        colorPixelFormat: MTLPixelFormat = .bgra8Unorm
    ) throws {
        self.device = device
        self.commandQueue = commandQueue
        self.storageMode = device.hasUnifiedMemory ? .shared : .managed

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: PaintDropShaders.source, options: nil)
        } catch {
            throw MetalRenderError.shaderLibraryFailed(String(describing: error))
        }

        guard let clearFn = library.makeFunction(name: "clearTileKernel"),
              let compFn = library.makeFunction(name: "compositeLayerKernel"),
              let chkVert = library.makeFunction(name: "checkerVertex"),
              let chkFrag = library.makeFunction(name: "checkerFragment"),
              let tileVert = library.makeFunction(name: "tileVertex"),
              let tileFrag = library.makeFunction(name: "tileFragment") else {
            throw MetalRenderError.shaderLibraryFailed("Missing shader functions")
        }

        self.clearPipeline = try device.makeComputePipelineState(function: clearFn)
        self.compositePipeline = try device.makeComputePipelineState(function: compFn)

        let checkerDesc = MTLRenderPipelineDescriptor()
        checkerDesc.vertexFunction = chkVert
        checkerDesc.fragmentFunction = chkFrag
        checkerDesc.colorAttachments[0].pixelFormat = colorPixelFormat
        self.checkerPipeline = try device.makeRenderPipelineState(descriptor: checkerDesc)

        let tileDesc = MTLRenderPipelineDescriptor()
        tileDesc.vertexFunction = tileVert
        tileDesc.fragmentFunction = tileFrag
        let att = tileDesc.colorAttachments[0]!
        att.pixelFormat = colorPixelFormat
        att.isBlendingEnabled = true
        // Cached tiles are premultiplied RGBA
        att.sourceRGBBlendFactor = .one
        att.destinationRGBBlendFactor = .oneMinusSourceAlpha
        att.sourceAlphaBlendFactor = .one
        att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        self.tilePipeline = try device.makeRenderPipelineState(descriptor: tileDesc)

        let nearestDesc = MTLSamplerDescriptor()
        nearestDesc.minFilter = .nearest
        nearestDesc.magFilter = .nearest
        nearestDesc.sAddressMode = .clampToEdge
        nearestDesc.tAddressMode = .clampToEdge
        guard let ns = device.makeSamplerState(descriptor: nearestDesc) else {
            throw MetalRenderError.pipelineFailed("Nearest sampler")
        }
        self.nearestSampler = ns

        let linearDesc = MTLSamplerDescriptor()
        linearDesc.minFilter = .linear
        linearDesc.magFilter = .linear
        linearDesc.sAddressMode = .clampToEdge
        linearDesc.tAddressMode = .clampToEdge
        guard let ls = device.makeSamplerState(descriptor: linearDesc) else {
            throw MetalRenderError.pipelineFailed("Linear sampler")
        }
        self.linearSampler = ls

        self.scratchTile = Self.makeCacheTexture(device: device, storageMode: storageMode)
    }

    public var cachedTileCount: Int {
        cachedTiles.count
    }

    public var hasDirtyTiles: Bool {
        allDirty || !dirtyTiles.isEmpty
    }

    public func invalidateAll() {
        allDirty = true
        dirtyTiles.removeAll()
    }

    public func invalidate(coord: TileCoord) {
        if !allDirty {
            dirtyTiles.insert(coord)
        }
    }

    public func invalidate(coords: some Sequence<TileCoord>) {
        if !allDirty {
            dirtyTiles.formUnion(coords)
        }
    }

    public func clearCache() {
        cachedTiles.removeAll()
        allDirty = true
        dirtyTiles.removeAll()
    }

    /// Re-composites all tiles in the document synchronously (used for tests and full exports).
    public func compositeAllTiles(for document: Document, pool: TileTexturePool) {
        guard let cmdBuf = commandQueue.makeCommandBuffer() else { return }
        let visibleLayers = document.layers.flattenedVisibleLayers()
        for ty in 0..<document.size.tileRows {
            for tx in 0..<document.size.tileColumns {
                let coord = TileCoord(x: tx, y: ty)
                compositeTile(coord: coord, visibleLayers: visibleLayers, pool: pool, commandBuffer: cmdBuf)
            }
        }
        allDirty = false
        dirtyTiles.removeAll()
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
    }

    /// Encodes lazy dirty-tile compositing + canvas viewport rendering into `commandBuffer`.
    public func render(
        document: Document,
        pool: TileTexturePool,
        viewport: ViewportTransform,
        renderPassDescriptor: MTLRenderPassDescriptor,
        commandBuffer: MTLCommandBuffer,
        suppressedLayerID: UUID? = nil
    ) {
        let visibleRange = viewport.visibleTileRange()
        let visibleLayers = document.layers.flattenedVisibleLayers().filter { $0.id != suppressedLayerID }

        // 1. Update only visible dirty tiles
        if let range = visibleRange {
            if allDirty {
                for ty in range.minY...range.maxY {
                    for tx in range.minX...range.maxX {
                        let coord = TileCoord(x: tx, y: ty)
                        compositeTile(coord: coord, visibleLayers: visibleLayers, pool: pool, commandBuffer: commandBuffer)
                    }
                }
                // Mark off-screen tiles dirty so they update when panned into view
                dirtyTiles.removeAll()
                for ty in 0..<document.size.tileRows {
                    for tx in 0..<document.size.tileColumns {
                        if tx < range.minX || tx > range.maxX || ty < range.minY || ty > range.maxY {
                            dirtyTiles.insert(TileCoord(x: tx, y: ty))
                        }
                    }
                }
                allDirty = false
            } else if !dirtyTiles.isEmpty {
                for ty in range.minY...range.maxY {
                    for tx in range.minX...range.maxX {
                        let coord = TileCoord(x: tx, y: ty)
                        if dirtyTiles.remove(coord) != nil {
                            compositeTile(coord: coord, visibleLayers: visibleLayers, pool: pool, commandBuffer: commandBuffer)
                        }
                    }
                }
            }
        }

        // 2. Draw checkerboard + visible cached tiles into the drawable
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            return
        }

        // Draw transparency checkerboard for the document rectangle
        encoder.setRenderPipelineState(checkerPipeline)
        var checkerUniforms = CheckerUniforms(
            docSize: SIMD2<Float>(Float(document.size.width), Float(document.size.height)),
            pan: viewport.pan,
            viewportSize: viewport.viewportSize,
            zoom: viewport.zoom,
            checkerSize: 12.0
        )
        encoder.setVertexBytes(&checkerUniforms, length: MemoryLayout<CheckerUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&checkerUniforms, length: MemoryLayout<CheckerUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        // Draw visible cached tiles
        if let range = visibleRange {
            encoder.setRenderPipelineState(tilePipeline)
            let sampler = viewport.zoom >= 2.0 ? nearestSampler : linearSampler
            encoder.setFragmentSamplerState(sampler, index: 0)

            let ts = TileConstants.tileSize
            for ty in range.minY...range.maxY {
                for tx in range.minX...range.maxX {
                    let coord = TileCoord(x: tx, y: ty)
                    guard let tex = cachedTiles[coord] else { continue }

                    let originX = tx * ts
                    let originY = ty * ts
                    let tileW = min(ts, document.size.width - originX)
                    let tileH = min(ts, document.size.height - originY)
                    guard tileW > 0 && tileH > 0 else { continue }

                    var uniforms = TileQuadUniforms(
                        tileOriginDoc: SIMD2<Float>(Float(originX), Float(originY)),
                        tileSizeDoc: SIMD2<Float>(Float(tileW), Float(tileH)),
                        uvMax: SIMD2<Float>(Float(tileW) / Float(ts), Float(tileH) / Float(ts)),
                        pan: viewport.pan,
                        viewportSize: viewport.viewportSize,
                        zoom: viewport.zoom
                    )
                    encoder.setVertexBytes(&uniforms, length: MemoryLayout<TileQuadUniforms>.stride, index: 0)
                    encoder.setFragmentTexture(tex, index: 0)
                    encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                }
            }
        }

        encoder.endEncoding()
    }

    public func readCachedTileData(at coord: TileCoord) -> Data? {
        guard let tex = cachedTiles[coord] else { return nil }
        if storageMode == .managed,
           let cmdBuf = commandQueue.makeCommandBuffer(),
           let blit = cmdBuf.makeBlitCommandEncoder() {
            blit.synchronize(resource: tex)
            blit.endEncoding()
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
        }
        var data = Data(count: TileConstants.bytesPerTile)
        let bytesPerRow = TileConstants.tileSize * TileConstants.bytesPerPixel
        let region = MTLRegionMake2D(0, 0, TileConstants.tileSize, TileConstants.tileSize)
        data.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            tex.getBytes(base, bytesPerRow: bytesPerRow, from: region, mipmapLevel: 0)
        }
        return data
    }

    public func readCachedTilePixel(at coord: TileCoord, x: Int, y: Int) -> ColorRGBA? {
        guard let tex = cachedTiles[coord] else { return nil }
        if storageMode == .managed,
           let cmdBuf = commandQueue.makeCommandBuffer(),
           let blit = cmdBuf.makeBlitCommandEncoder() {
            blit.synchronize(resource: tex)
            blit.endEncoding()
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
        }
        var pixel = [UInt16](repeating: 0, count: 4)
        let region = MTLRegionMake2D(x, y, 1, 1)
        tex.getBytes(&pixel, bytesPerRow: 8, from: region, mipmapLevel: 0)
        return ColorRGBA(
            r: HalfFloat.toFloat(pixel[0]),
            g: HalfFloat.toFloat(pixel[1]),
            b: HalfFloat.toFloat(pixel[2]),
            a: HalfFloat.toFloat(pixel[3])
        )
    }

    // MARK: - Private

    private func compositeTile(
        coord: TileCoord,
        visibleLayers: [Layer],
        pool: TileTexturePool,
        commandBuffer: MTLCommandBuffer
    ) {
        // Collect participating layer textures at this tile coordinate
        var sources: [(texture: MTLTexture, opacity: Float, blendMode: BlendMode)] = []
        for layer in visibleLayers {
            guard layer.opacity > 0,
                  let store = layer.kind.tileStore,
                  let tileID = store[coord],
                  let tex = pool.texture(for: tileID) else {
                continue
            }
            sources.append((tex, layer.opacity, layer.blendMode))
        }

        if sources.isEmpty {
            // No layer covers this tile; remove from cache so we don't draw an empty quad
            cachedTiles.removeValue(forKey: coord)
            return
        }

        let target: MTLTexture
        if let existing = cachedTiles[coord] {
            target = existing
        } else {
            target = Self.makeCacheTexture(device: device, storageMode: storageMode)
            cachedTiles[coord] = target
        }

        guard let compute = commandBuffer.makeComputeCommandEncoder() else { return }
        let ts = TileConstants.tileSize
        let threadsPerGroup = MTLSize(width: 16, height: 16, depth: 1)
        let threadgroups = MTLSize(width: ts / 16, height: ts / 16, depth: 1)

        // Ping-pong between target and scratch so final result lands in `target`.
        // Clear initial accumulator to transparent black.
        let startInTarget = (sources.count % 2 == 0)
        var currentDst = startInTarget ? target : scratchTile
        var currentOut = startInTarget ? scratchTile : target

        compute.setComputePipelineState(clearPipeline)
        compute.setTexture(currentDst, index: 0)
        compute.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadsPerGroup)

        compute.setComputePipelineState(compositePipeline)
        for src in sources {
            var uniforms = CompositeUniforms(
                opacity: src.opacity,
                blendMode: src.blendMode.shaderIndex
            )
            compute.setTexture(currentDst, index: 0)
            compute.setTexture(src.texture, index: 1)
            compute.setTexture(currentOut, index: 2)
            compute.setBytes(&uniforms, length: MemoryLayout<CompositeUniforms>.stride, index: 0)
            compute.dispatchThreadgroups(threadgroups, threadsPerThreadgroup: threadsPerGroup)

            swap(&currentDst, &currentOut)
        }

        compute.endEncoding()
    }

    private static func makeCacheTexture(device: MTLDevice, storageMode: MTLStorageMode) -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: TileConstants.tileSize,
            height: TileConstants.tileSize,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = storageMode
        guard let tex = device.makeTexture(descriptor: desc) else {
            fatalError("Failed to allocate cached composite tile texture")
        }
        return tex
    }
}
