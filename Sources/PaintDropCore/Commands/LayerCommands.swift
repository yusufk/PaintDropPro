import Foundation

public final class AddLayerCommand: Command, @unchecked Sendable {
    public let name: String
    public let origin: Origin
    private let node: LayerNode
    private let index: Int?

    public init(node: LayerNode, at index: Int? = nil, origin: Origin = .user) {
        self.node = node
        self.index = index
        self.origin = origin
        self.name = "Add Layer \"\(node.name)\""
    }

    public var record: CommandRecord {
        CommandRecord(
            origin: origin,
            payload: .addLayer(layerID: node.id, name: node.name, index: index)
        )
    }

    public func apply(_ doc: inout Document, _ store: TileStorage) throws {
        try doc.layers.add(node, at: index)
    }

    public func undo(_ doc: inout Document, _ store: TileStorage) throws {
        _ = try doc.layers.remove(id: node.id)
    }
}

public final class RemoveLayerCommand: Command, @unchecked Sendable {
    public let name: String
    public let origin: Origin
    private let layerID: UUID
    private let lock = NSLock()
    private var removedNode: LayerNode?
    private var removedIndex: Int?

    public init(layerID: UUID, origin: Origin = .user) {
        self.layerID = layerID
        self.origin = origin
        self.name = "Remove Layer"
    }

    public var record: CommandRecord {
        CommandRecord(
            origin: origin,
            payload: .removeLayer(layerID: layerID)
        )
    }

    public var estimatedMemoryBytes: Int {
        lock.lock()
        let node = removedNode
        lock.unlock()
        guard let node else { return 256 }
        return 256 + tileCount(in: node) * TileConstants.bytesPerTile
    }

    public func apply(_ doc: inout Document, _ store: TileStorage) throws {
        let (node, idx) = try doc.layers.remove(id: layerID)
        lock.lock()
        removedNode = node
        removedIndex = idx
        lock.unlock()
    }

    public func undo(_ doc: inout Document, _ store: TileStorage) throws {
        lock.lock()
        let node = removedNode
        let idx = removedIndex
        lock.unlock()
        guard let node, let idx else {
            throw CommandError.notApplied
        }
        try doc.layers.add(node, at: idx)
    }

    public func discardRetainedTiles(isApplied: Bool, _ store: TileStorage) {
        // If the remove command is applied and then evicted from undo history,
        // the removed layer's tiles are no longer reachable from the document.
        guard isApplied else { return }
        lock.lock()
        let node = removedNode
        removedNode = nil
        lock.unlock()
        guard let node else { return }
        releaseTiles(in: node, store: store)
    }

    private func tileCount(in node: LayerNode) -> Int {
        switch node {
        case .layer(let layer):
            var count = layer.kind.tileStore?.count ?? 0
            if let mask = layer.mask {
                count += mask.tiles.count
            }
            return count
        case .group(let group):
            return group.children.reduce(0) { $0 + tileCount(in: $1) }
        }
    }

    private func releaseTiles(in node: LayerNode, store: TileStorage) {
        switch node {
        case .layer(let layer):
            if let tileStore = layer.kind.tileStore {
                for tileID in tileStore.tiles.values {
                    store.releaseTile(tileID)
                }
            }
            if let mask = layer.mask {
                for tileID in mask.tiles.tiles.values {
                    store.releaseTile(tileID)
                }
            }
        case .group(let group):
            for child in group.children {
                releaseTiles(in: child, store: store)
            }
        }
    }
}

public final class ReorderLayerCommand: Command, @unchecked Sendable {
    public let name: String = "Reorder Layer"
    public let origin: Origin
    private let layerID: UUID
    private let destinationIndex: Int
    private let lock = NSLock()
    private var previousIndex: Int?

    public init(layerID: UUID, to destinationIndex: Int, origin: Origin = .user) {
        self.layerID = layerID
        self.destinationIndex = destinationIndex
        self.origin = origin
    }

    public var record: CommandRecord {
        CommandRecord(
            origin: origin,
            payload: .reorderLayer(layerID: layerID, toIndex: destinationIndex)
        )
    }

    public func apply(_ doc: inout Document, _ store: TileStorage) throws {
        guard let oldIndex = doc.layers.index(of: layerID) else {
            throw LayerTreeError.nodeNotFound(layerID)
        }
        try doc.layers.reorder(id: layerID, to: destinationIndex)
        lock.lock()
        previousIndex = oldIndex
        lock.unlock()
    }

    public func undo(_ doc: inout Document, _ store: TileStorage) throws {
        lock.lock()
        let oldIndex = previousIndex
        lock.unlock()
        guard let oldIndex else {
            throw CommandError.notApplied
        }
        try doc.layers.reorder(id: layerID, to: oldIndex)
    }
}

public final class SetLayerPropertyCommand: Command, @unchecked Sendable {
    public let name: String
    public let origin: Origin
    private let layerID: UUID
    private let newProperty: CommandRecord.LayerProperty
    private let lock = NSLock()
    private var previousProperty: CommandRecord.LayerProperty?

    public init(
        layerID: UUID,
        property: CommandRecord.LayerProperty,
        origin: Origin = .user
    ) {
        self.layerID = layerID
        self.newProperty = property
        self.origin = origin
        switch property {
        case .name: self.name = "Rename Layer"
        case .visible(let v): self.name = v ? "Show Layer" : "Hide Layer"
        case .opacity: self.name = "Change Layer Opacity"
        case .blendMode: self.name = "Change Blend Mode"
        }
    }

    public var record: CommandRecord {
        CommandRecord(
            origin: origin,
            payload: .setLayerProperty(layerID: layerID, property: newProperty)
        )
    }

    public func apply(_ doc: inout Document, _ store: TileStorage) throws {
        guard let existing = doc.layers.layer(withID: layerID) else {
            throw LayerTreeError.nodeNotFound(layerID)
        }
        let previous: CommandRecord.LayerProperty
        switch newProperty {
        case .name: previous = .name(existing.name)
        case .visible: previous = .visible(existing.visible)
        case .opacity: previous = .opacity(existing.opacity)
        case .blendMode: previous = .blendMode(existing.blendMode)
        }
        try applyProperty(newProperty, to: &doc)
        lock.lock()
        previousProperty = previous
        lock.unlock()
    }

    public func undo(_ doc: inout Document, _ store: TileStorage) throws {
        lock.lock()
        let previous = previousProperty
        lock.unlock()
        guard let previous else {
            throw CommandError.notApplied
        }
        try applyProperty(previous, to: &doc)
    }

    private func applyProperty(_ property: CommandRecord.LayerProperty, to doc: inout Document) throws {
        try doc.layers.updateLayer(id: layerID) { layer in
            switch property {
            case .name(let value): layer.name = value
            case .visible(let value): layer.visible = value
            case .opacity(let value): layer.opacity = max(0, min(1, value))
            case .blendMode(let value): layer.blendMode = value
            }
        }
    }
}
