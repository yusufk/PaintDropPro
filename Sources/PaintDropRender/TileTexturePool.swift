import Foundation
import Metal
import PaintDropCore

public enum MetalRenderError: Error, Sendable {
    case noMetalDevice
    case commandQueueUnavailable
    case shaderLibraryFailed(String)
    case pipelineFailed(String)
}

/// GPU-backed sparse tile pool using 256x256 rgba16Float Metal textures.
public final class TileTexturePool: TileStorage, @unchecked Sendable {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let maxPooledFreeTextures: Int

    private let lock = NSLock()
    private var activeTextures: [TileID: MTLTexture] = [:]
    private var freePool: [MTLTexture] = []
    private let storageMode: MTLStorageMode
    private let zeroTileBytes: Data

    public init(device: MTLDevice? = nil, maxPooledFreeTextures: Int = 64) throws {
        guard let resolvedDevice = device ?? MTLCreateSystemDefaultDevice() else {
            throw MetalRenderError.noMetalDevice
        }
        guard let queue = resolvedDevice.makeCommandQueue() else {
            throw MetalRenderError.commandQueueUnavailable
        }
        self.device = resolvedDevice
        self.commandQueue = queue
        self.maxPooledFreeTextures = max(0, maxPooledFreeTextures)
        self.storageMode = resolvedDevice.hasUnifiedMemory ? .shared : .managed
        self.zeroTileBytes = Data(count: TileConstants.bytesPerTile)
    }

    public var allocatedTileCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return activeTextures.count
    }

    public var pooledFreeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return freePool.count
    }

    public var totalTextureMemoryBytes: Int {
        lock.lock()
        let count = activeTextures.count + freePool.count
        lock.unlock()
        return count * TileConstants.bytesPerTile
    }

    public func texture(for id: TileID) -> MTLTexture? {
        lock.lock()
        defer { lock.unlock() }
        return activeTextures[id]
    }

    public func allocateEmptyTile() -> TileID {
        let texture = acquireTexture()
        // Clear via fast GPU render pass loadAction = .clear instead of 512 KB CPU upload
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        if let cmdBuf = commandQueue.makeCommandBuffer(),
           let enc = cmdBuf.makeRenderCommandEncoder(descriptor: pass) {
            enc.endEncoding()
            cmdBuf.commit()
        } else {
            uploadBytes(zeroTileBytes, to: texture)
        }
        let id = TileID()
        lock.lock()
        activeTextures[id] = texture
        lock.unlock()
        return id
    }

    public func allocateFilledTile(color: ColorRGBA) -> TileID {
        let texture = acquireTexture()
        let data = makeSolidTileData(color: color)
        uploadBytes(data, to: texture)
        let id = TileID()
        lock.lock()
        activeTextures[id] = texture
        lock.unlock()
        return id
    }

    /// Allocates a full-canvas solid TileStore only when a fill colour is provided.
    /// When fillColor is nil, returns an empty sparse TileStore (0 tiles allocated).
    public func makeLayerTileStore(size: PixelSize, fillColor: ColorRGBA?) -> TileStore {
        guard let color = fillColor else {
            return TileStore()
        }
        let templateData = makeSolidTileData(color: color)
        var tiles: [TileCoord: TileID] = [:]
        tiles.reserveCapacity(size.tileColumns * size.tileRows)
        for ty in 0..<size.tileRows {
            for tx in 0..<size.tileColumns {
                let tex = acquireTexture()
                uploadBytes(templateData, to: tex)
                let id = TileID()
                lock.lock()
                activeTextures[id] = tex
                lock.unlock()
                tiles[TileCoord(x: tx, y: ty)] = id
            }
        }
        return TileStore(tiles: tiles)
    }

    /// GPU-to-GPU blit copy of a tile for fast copy-on-write undo snapshots.
    /// Non-blocking by default: Metal guarantees FIFO execution on the same command queue,
    /// so subsequent brush draws and compositor passes see the copied pixels with zero CPU stall.
    public func cloneTile(_ id: TileID) -> TileID? {
        cloneTile(id, waitForGPU: false)
    }

    public func cloneTile(_ id: TileID, waitForGPU: Bool) -> TileID? {
        guard let source = texture(for: id) else { return nil }
        let dest = acquireTexture()
        if let cmdBuf = commandQueue.makeCommandBuffer(),
           let blit = cmdBuf.makeBlitCommandEncoder() {
            blit.copy(
                from: source,
                sourceSlice: 0,
                sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: TileConstants.tileSize, height: TileConstants.tileSize, depth: 1),
                to: dest,
                destinationSlice: 0,
                destinationLevel: 0,
                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
            blit.endEncoding()
            cmdBuf.commit()
            if waitForGPU {
                cmdBuf.waitUntilCompleted()
            }
        }
        let newID = TileID()
        lock.lock()
        activeTextures[newID] = dest
        lock.unlock()
        return newID
    }

    public func releaseTile(_ id: TileID) {
        lock.lock()
        if let tex = activeTextures.removeValue(forKey: id) {
            if freePool.count < maxPooledFreeTextures {
                freePool.append(tex)
            }
        }
        lock.unlock()
    }

    public func purgeFreePool() {
        lock.lock()
        freePool.removeAll()
        lock.unlock()
    }

    public func containsTile(_ id: TileID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeTextures[id] != nil
    }

    public func readTileData(_ id: TileID) -> Data? {
        guard let tex = texture(for: id) else { return nil }
        // Ensure any in-flight GPU blits or brush strokes on this queue finish before CPU readback.
        if let cmdBuf = commandQueue.makeCommandBuffer() {
            if storageMode == .managed, let blit = cmdBuf.makeBlitCommandEncoder() {
                blit.synchronize(resource: tex)
                blit.endEncoding()
            }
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

    public func writeTileData(_ id: TileID, data: Data) {
        precondition(data.count == TileConstants.bytesPerTile, "Tile data must be \(TileConstants.bytesPerTile) bytes")
        // Acquire a fresh texture so CPU replaceRegion never races with an in-flight GPU clear/blit on the old texture.
        let tex = acquireTexture()
        uploadBytes(data, to: tex)
        lock.lock()
        activeTextures[id] = tex
        lock.unlock()
    }

    public func estimatedMemoryBytes(for id: TileID) -> Int {
        containsTile(id) ? TileConstants.bytesPerTile : 0
    }

    // MARK: - Helpers

    private func acquireTexture() -> MTLTexture {
        lock.lock()
        if let recycled = freePool.popLast() {
            lock.unlock()
            return recycled
        }
        lock.unlock()

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: TileConstants.tileSize,
            height: TileConstants.tileSize,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = storageMode
        guard let texture = device.makeTexture(descriptor: desc) else {
            fatalError("Failed to allocate 256x256 rgba16Float MTLTexture")
        }
        return texture
    }

    private func uploadBytes(_ data: Data, to texture: MTLTexture) {
        let bytesPerRow = TileConstants.tileSize * TileConstants.bytesPerPixel
        let region = MTLRegionMake2D(0, 0, TileConstants.tileSize, TileConstants.tileSize)
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            texture.replace(region: region, mipmapLevel: 0, withBytes: base, bytesPerRow: bytesPerRow)
        }
    }

    private func makeSolidTileData(color: ColorRGBA) -> Data {
        var data = Data(count: TileConstants.bytesPerTile)
        // Store premultiplied RGBA16F
        let a = max(0, min(1, color.a))
        let r16 = HalfFloat.fromFloat(color.r * a)
        let g16 = HalfFloat.fromFloat(color.g * a)
        let b16 = HalfFloat.fromFloat(color.b * a)
        let a16 = HalfFloat.fromFloat(a)
        data.withUnsafeMutableBytes { rawBuffer in
            let ptr = rawBuffer.bindMemory(to: UInt16.self)
            let pixelCount = TileConstants.tileSize * TileConstants.tileSize
            for i in 0..<pixelCount {
                let base = i * 4
                ptr[base] = r16
                ptr[base + 1] = g16
                ptr[base + 2] = b16
                ptr[base + 3] = a16
            }
        }
        return data
    }
}
