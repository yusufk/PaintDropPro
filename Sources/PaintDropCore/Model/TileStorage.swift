import Foundation

/// Abstraction over tile pixel storage so PaintDropCore stays UI- and GPU-free.
/// Implementations live in PaintDropRender (Metal textures) and tests (InMemoryTileStorage).
public protocol TileStorage: AnyObject, Sendable {
    func allocateEmptyTile() -> TileID
    func allocateFilledTile(color: ColorRGBA) -> TileID
    func cloneTile(_ id: TileID) -> TileID?
    func releaseTile(_ id: TileID)
    func containsTile(_ id: TileID) -> Bool
    func readTileData(_ id: TileID) -> Data?
    func writeTileData(_ id: TileID, data: Data)
    func estimatedMemoryBytes(for id: TileID) -> Int
    var allocatedTileCount: Int { get }
}

/// Thread-safe in-memory TileStorage used by Core unit tests and headless operations.
public final class InMemoryTileStorage: TileStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [TileID: Data] = [:]

    public init() {}

    public var allocatedTileCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    public func allocateEmptyTile() -> TileID {
        let id = TileID()
        let data = Data(count: TileConstants.bytesPerTile)
        lock.lock()
        storage[id] = data
        lock.unlock()
        return id
    }

    public func allocateFilledTile(color: ColorRGBA) -> TileID {
        let id = TileID()
        var data = Data(count: TileConstants.bytesPerTile)
        let r16 = HalfFloat.fromFloat(color.r)
        let g16 = HalfFloat.fromFloat(color.g)
        let b16 = HalfFloat.fromFloat(color.b)
        let a16 = HalfFloat.fromFloat(color.a)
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
        lock.lock()
        storage[id] = data
        lock.unlock()
        return id
    }

    public func cloneTile(_ id: TileID) -> TileID? {
        lock.lock()
        defer { lock.unlock() }
        guard let existing = storage[id] else { return nil }
        let newID = TileID()
        storage[newID] = existing
        return newID
    }

    public func releaseTile(_ id: TileID) {
        lock.lock()
        storage.removeValue(forKey: id)
        lock.unlock()
    }

    public func containsTile(_ id: TileID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage[id] != nil
    }

    public func readTileData(_ id: TileID) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[id]
    }

    public func writeTileData(_ id: TileID, data: Data) {
        precondition(data.count == TileConstants.bytesPerTile, "Tile data must be exactly \(TileConstants.bytesPerTile) bytes")
        lock.lock()
        storage[id] = data
        lock.unlock()
    }

    public func estimatedMemoryBytes(for id: TileID) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return storage[id]?.count ?? 0
    }
}
