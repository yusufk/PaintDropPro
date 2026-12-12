import Foundation

public struct BrushSettings: Hashable, Codable, Sendable {
    public var diameter: Float
    public var hardness: Float
    public var spacing: Float
    public var color: ColorRGBA
    public var opacity: Float
    public var isEraser: Bool
    public var smoothing: Float
    public var pressureAffectsSize: Bool
    public var pressureAffectsOpacity: Bool

    public init(
        diameter: Float = 32.0,
        hardness: Float = 0.8,
        spacing: Float = 0.25,
        color: ColorRGBA = .black,
        opacity: Float = 1.0,
        isEraser: Bool = false,
        smoothing: Float = 0.25,
        pressureAffectsSize: Bool = true,
        pressureAffectsOpacity: Bool = true
    ) {
        self.diameter = max(1.0, diameter)
        self.hardness = max(0.0, min(1.0, hardness))
        self.spacing = max(0.05, min(2.0, spacing))
        self.color = color
        self.opacity = max(0.0, min(1.0, opacity))
        self.isEraser = isEraser
        self.smoothing = max(0.0, min(1.0, smoothing))
        self.pressureAffectsSize = pressureAffectsSize
        self.pressureAffectsOpacity = pressureAffectsOpacity
    }
}

/// Pixel-changing command for a brush stroke.
/// Stores before-tiles (copy-on-write on first touch) and after-tiles so undo/redo is an O(touched tiles) ID swap.
public final class StrokeCommand: Command, @unchecked Sendable {
    public let name: String = "Brush Stroke"
    public let origin: Origin
    public let layerID: UUID
    public let settings: BrushSettings
    public let dabs: [CommandRecord.BrushDabRecord]

    /// Maps touched tile coordinates to the TileID that existed before the stroke (nil if tile was unallocated).
    public let beforeTiles: [TileCoord: TileID?]
    /// Maps touched tile coordinates to the TileID produced by the stroke.
    public let afterTiles: [TileCoord: TileID]

    private let lock = NSLock()
    private var discarded = false

    public init(
        layerID: UUID,
        settings: BrushSettings,
        dabs: [CommandRecord.BrushDabRecord],
        beforeTiles: [TileCoord: TileID?],
        afterTiles: [TileCoord: TileID],
        origin: Origin = .user
    ) {
        self.layerID = layerID
        self.settings = settings
        self.dabs = dabs
        self.beforeTiles = beforeTiles
        self.afterTiles = afterTiles
        self.origin = origin
    }

    public var record: CommandRecord {
        CommandRecord(
            origin: origin,
            payload: .stroke(
                layerID: layerID,
                color: settings.color,
                diameter: settings.diameter,
                hardness: settings.hardness,
                opacity: settings.opacity,
                spacing: settings.spacing,
                dabs: dabs
            )
        )
    }

    public var touchedCoords: [TileCoord] {
        Array(afterTiles.keys)
    }

    public var estimatedMemoryBytes: Int {
        let savedCount = beforeTiles.values.compactMap { $0 }.count
        return 256 + savedCount * TileConstants.bytesPerTile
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
            for (coord, previousID) in beforeTiles {
                tileStore[coord] = previousID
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

        if isApplied {
            // Live document references afterTiles; release non-nil beforeTiles.
            for previousID in beforeTiles.values {
                if let id = previousID {
                    store.releaseTile(id)
                }
            }
        } else {
            // Live document references beforeTiles; release afterTiles.
            for newID in afterTiles.values {
                store.releaseTile(newID)
            }
        }
    }
}
