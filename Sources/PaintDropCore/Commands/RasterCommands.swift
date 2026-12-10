import Foundation

/// General copy-on-write raster tile replacement command for Flood Fill, Move Layer, Clear Selection, etc.
public final class RasterPatchCommand: Command, @unchecked Sendable {
    public let name: String
    public let origin: Origin
    public let layerID: UUID
    public let beforeTiles: [TileCoord: TileID?]
    public let afterTiles: [TileCoord: TileID?]

    private let lock = NSLock()
    private var discarded = false

    public init(
        name: String,
        layerID: UUID,
        beforeTiles: [TileCoord: TileID?],
        afterTiles: [TileCoord: TileID?],
        origin: Origin = .user
    ) {
        self.name = name
        self.layerID = layerID
        self.beforeTiles = beforeTiles
        self.afterTiles = afterTiles
        self.origin = origin
    }

    public var record: CommandRecord {
        CommandRecord(
            origin: origin,
            payload: .rasterPatch(layerID: layerID, actionName: name)
        )
    }

    public var estimatedMemoryBytes: Int {
        let count = beforeTiles.values.compactMap { $0 }.count
        return 256 + count * TileConstants.bytesPerTile
    }

    public func apply(_ doc: inout Document, _ store: TileStorage) throws {
        try doc.layers.updateLayer(id: layerID) { layer in
            guard case .raster(var tileStore) = layer.kind else { return }
            for (coord, tileID) in afterTiles {
                tileStore[coord] = tileID
            }
            layer.kind = .raster(tileStore)
        }
    }

    public func undo(_ doc: inout Document, _ store: TileStorage) throws {
        try doc.layers.updateLayer(id: layerID) { layer in
            guard case .raster(var tileStore) = layer.kind else { return }
            for (coord, tileID) in beforeTiles {
                tileStore[coord] = tileID
            }
            layer.kind = .raster(tileStore)
        }
    }

    public func discardRetainedTiles(isApplied: Bool, _ store: TileStorage) {
        lock.lock()
        guard !discarded else {
            lock.unlock()
            return
        }
        discarded = true
        lock.unlock()

        let toRelease = isApplied ? beforeTiles.values : afterTiles.values
        let toKeep = Set((isApplied ? afterTiles.values : beforeTiles.values).compactMap { $0 })
        for maybeID in toRelease {
            if let id = maybeID, !toKeep.contains(id) {
                store.releaseTile(id)
            }
        }
    }
}

/// Document-wide geometry transform command (Crop, Resize, Canvas Size, Rotate, Flip).
/// Captures the full before/after size and LayerTree so undo/redo is an instant swap.
public final class TransformDocumentCommand: Command, @unchecked Sendable {
    public let name: String
    public let origin: Origin
    public let beforeSize: PixelSize
    public let afterSize: PixelSize
    public let beforeLayers: LayerTree
    public let afterLayers: LayerTree

    private let lock = NSLock()
    private var discarded = false

    public init(
        name: String,
        beforeSize: PixelSize,
        afterSize: PixelSize,
        beforeLayers: LayerTree,
        afterLayers: LayerTree,
        origin: Origin = .user
    ) {
        self.name = name
        self.beforeSize = beforeSize
        self.afterSize = afterSize
        self.beforeLayers = beforeLayers
        self.afterLayers = afterLayers
        self.origin = origin
    }

    public var record: CommandRecord {
        CommandRecord(
            origin: origin,
            payload: .transformDocument(actionName: name, newSize: afterSize)
        )
    }

    public var estimatedMemoryBytes: Int {
        let count = Self.collectTileIDs(in: beforeLayers.nodes).count
        return 512 + count * TileConstants.bytesPerTile
    }

    public func apply(_ doc: inout Document, _ store: TileStorage) throws {
        doc.size = afterSize
        doc.layers = afterLayers
    }

    public func undo(_ doc: inout Document, _ store: TileStorage) throws {
        doc.size = beforeSize
        doc.layers = beforeLayers
    }

    public func discardRetainedTiles(isApplied: Bool, _ store: TileStorage) {
        lock.lock()
        guard !discarded else {
            lock.unlock()
            return
        }
        discarded = true
        lock.unlock()

        let beforeIDs = Self.collectTileIDs(in: beforeLayers.nodes)
        let afterIDs = Self.collectTileIDs(in: afterLayers.nodes)
        let releaseSet = isApplied ? beforeIDs.subtracting(afterIDs) : afterIDs.subtracting(beforeIDs)
        for id in releaseSet {
            store.releaseTile(id)
        }
    }

    private static func collectTileIDs(in nodes: [LayerNode]) -> Set<TileID> {
        var result: Set<TileID> = []
        for node in nodes {
            switch node {
            case .layer(let layer):
                if let store = layer.kind.tileStore {
                    result.formUnion(store.tiles.values)
                }
            case .group(let group):
                result.formUnion(collectTileIDs(in: group.children))
            }
        }
        return result
    }
}
