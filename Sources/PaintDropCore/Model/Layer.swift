import Foundation

public struct LayerMask: Hashable, Codable, Sendable {
    public var enabled: Bool
    public var tiles: TileStore

    public init(enabled: Bool = true, tiles: TileStore = TileStore()) {
        self.enabled = enabled
        self.tiles = tiles
    }
}

public struct VectorContent: Hashable, Codable, Sendable {
    public init() {}
}

public struct AdjustmentSpec: Hashable, Codable, Sendable {
    public var kind: String

    public init(kind: String) {
        self.kind = kind
    }
}

public struct TextContent: Hashable, Codable, Sendable {
    public var text: String

    public init(text: String = "") {
        self.text = text
    }
}

public enum LayerKind: Hashable, Codable, Sendable {
    case raster(TileStore)
    case vector(VectorContent)
    case adjustment(AdjustmentSpec)
    case text(TextContent)

    public var tileStore: TileStore? {
        if case .raster(let store) = self {
            return store
        }
        return nil
    }
}

public struct Layer: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var visible: Bool
    public var opacity: Float
    public var blendMode: BlendMode
    public var mask: LayerMask?
    public var kind: LayerKind

    public init(
        id: UUID = UUID(),
        name: String,
        visible: Bool = true,
        opacity: Float = 1.0,
        blendMode: BlendMode = .normal,
        mask: LayerMask? = nil,
        kind: LayerKind = .raster(TileStore())
    ) {
        self.id = id
        self.name = name
        self.visible = visible
        self.opacity = max(0, min(1, opacity))
        self.blendMode = blendMode
        self.mask = mask
        self.kind = kind
    }
}

public struct LayerGroup: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var visible: Bool
    public var opacity: Float
    public var blendMode: BlendMode
    public var children: [LayerNode]

    public init(
        id: UUID = UUID(),
        name: String,
        visible: Bool = true,
        opacity: Float = 1.0,
        blendMode: BlendMode = .normal,
        children: [LayerNode] = []
    ) {
        self.id = id
        self.name = name
        self.visible = visible
        self.opacity = max(0, min(1, opacity))
        self.blendMode = blendMode
        self.children = children
    }
}

public enum LayerNode: Identifiable, Hashable, Codable, Sendable {
    case layer(Layer)
    case group(LayerGroup)

    public var id: UUID {
        switch self {
        case .layer(let layer): return layer.id
        case .group(let group): return group.id
        }
    }

    public var name: String {
        get {
            switch self {
            case .layer(let layer): return layer.name
            case .group(let group): return group.name
            }
        }
        set {
            switch self {
            case .layer(var layer):
                layer.name = newValue
                self = .layer(layer)
            case .group(var group):
                group.name = newValue
                self = .group(group)
            }
        }
    }

    public var visible: Bool {
        get {
            switch self {
            case .layer(let layer): return layer.visible
            case .group(let group): return group.visible
            }
        }
        set {
            switch self {
            case .layer(var layer):
                layer.visible = newValue
                self = .layer(layer)
            case .group(var group):
                group.visible = newValue
                self = .group(group)
            }
        }
    }

    public var opacity: Float {
        get {
            switch self {
            case .layer(let layer): return layer.opacity
            case .group(let group): return group.opacity
            }
        }
        set {
            let clamped = max(0, min(1, newValue))
            switch self {
            case .layer(var layer):
                layer.opacity = clamped
                self = .layer(layer)
            case .group(var group):
                group.opacity = clamped
                self = .group(group)
            }
        }
    }

    public var blendMode: BlendMode {
        get {
            switch self {
            case .layer(let layer): return layer.blendMode
            case .group(let group): return group.blendMode
            }
        }
        set {
            switch self {
            case .layer(var layer):
                layer.blendMode = newValue
                self = .layer(layer)
            case .group(var group):
                group.blendMode = newValue
                self = .group(group)
            }
        }
    }
}

public enum LayerTreeError: Error, Equatable, Sendable {
    case nodeNotFound(UUID)
    case invalidIndex(Int)
    case duplicateID(UUID)
}

/// Ordered bottom-to-top tree of layers and layer groups.
public struct LayerTree: Hashable, Codable, Sendable {
    public var nodes: [LayerNode]

    public init(nodes: [LayerNode] = []) {
        self.nodes = nodes
    }

    public var count: Int {
        nodes.count
    }

    public var isEmpty: Bool {
        nodes.isEmpty
    }

    public func index(of id: UUID) -> Int? {
        nodes.firstIndex { $0.id == id }
    }

    public func node(withID id: UUID) -> LayerNode? {
        for node in nodes {
            if node.id == id {
                return node
            }
            if case .group(let group) = node {
                if let found = LayerTree(nodes: group.children).node(withID: id) {
                    return found
                }
            }
        }
        return nil
    }

    public func layer(withID id: UUID) -> Layer? {
        if case .layer(let layer) = node(withID: id) {
            return layer
        }
        return nil
    }

    public mutating func add(_ node: LayerNode, at index: Int? = nil) throws {
        if self.node(withID: node.id) != nil {
            throw LayerTreeError.duplicateID(node.id)
        }
        let targetIndex = index ?? nodes.count
        guard targetIndex >= 0 && targetIndex <= nodes.count else {
            throw LayerTreeError.invalidIndex(targetIndex)
        }
        nodes.insert(node, at: targetIndex)
    }

    @discardableResult
    public mutating func remove(id: UUID) throws -> (node: LayerNode, index: Int) {
        guard let idx = index(of: id) else {
            throw LayerTreeError.nodeNotFound(id)
        }
        let removed = nodes.remove(at: idx)
        return (removed, idx)
    }

    public mutating func reorder(id: UUID, to destinationIndex: Int) throws {
        guard let sourceIndex = index(of: id) else {
            throw LayerTreeError.nodeNotFound(id)
        }
        guard destinationIndex >= 0 && destinationIndex < nodes.count else {
            throw LayerTreeError.invalidIndex(destinationIndex)
        }
        guard sourceIndex != destinationIndex else { return }
        let item = nodes.remove(at: sourceIndex)
        nodes.insert(item, at: destinationIndex)
    }

    public mutating func updateLayer(id: UUID, _ mutate: (inout Layer) -> Void) throws {
        for i in nodes.indices {
            switch nodes[i] {
            case .layer(var layer) where layer.id == id:
                mutate(&layer)
                nodes[i] = .layer(layer)
                return
            case .group(var group):
                var sub = LayerTree(nodes: group.children)
                if sub.layer(withID: id) != nil {
                    try sub.updateLayer(id: id, mutate)
                    group.children = sub.nodes
                    nodes[i] = .group(group)
                    return
                }
            default:
                continue
            }
        }
        throw LayerTreeError.nodeNotFound(id)
    }

    public mutating func setVisibility(id: UUID, visible: Bool) throws {
        for i in nodes.indices {
            if nodes[i].id == id {
                nodes[i].visible = visible
                return
            }
            if case .group(var group) = nodes[i] {
                var sub = LayerTree(nodes: group.children)
                if sub.node(withID: id) != nil {
                    try sub.setVisibility(id: id, visible: visible)
                    group.children = sub.nodes
                    nodes[i] = .group(group)
                    return
                }
            }
        }
        throw LayerTreeError.nodeNotFound(id)
    }

    /// Returns visible leaf layers in bottom-to-top compositing order.
    public func flattenedVisibleLayers() -> [Layer] {
        var result: [Layer] = []
        collectVisibleLayers(from: nodes, parentOpacity: 1.0, into: &result)
        return result
    }

    private func collectVisibleLayers(
        from list: [LayerNode],
        parentOpacity: Float,
        into result: inout [Layer]
    ) {
        for node in list {
            guard node.visible else { continue }
            switch node {
            case .layer(var layer):
                layer.opacity *= parentOpacity
                result.append(layer)
            case .group(let group):
                collectVisibleLayers(
                    from: group.children,
                    parentOpacity: parentOpacity * group.opacity,
                    into: &result
                )
            }
        }
    }
}
