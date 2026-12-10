import Foundation

public enum Origin: Hashable, Codable, Sendable {
    case user
    case script
    case ai(agent: String)
}

public enum CommandError: Error, Equatable, Sendable {
    case notApplied
    case invalidTarget(String)
}

/// Codable, versioned record representing a command for scripting, AI companion, and MCP.
public struct CommandRecord: Hashable, Codable, Sendable {
    public static let currentVersion: Int = 1

    public var version: Int
    public var origin: Origin
    public var payload: Payload

    public init(
        version: Int = CommandRecord.currentVersion,
        origin: Origin = .user,
        payload: Payload
    ) {
        self.version = version
        self.origin = origin
        self.payload = payload
    }

    public enum LayerProperty: Hashable, Codable, Sendable {
        case name(String)
        case visible(Bool)
        case opacity(Float)
        case blendMode(BlendMode)
    }

    public struct BrushDabRecord: Hashable, Codable, Sendable {
        public var x: Float
        public var y: Float

        public init(x: Float, y: Float) {
            self.x = x
            self.y = y
        }
    }

    public enum Payload: Hashable, Codable, Sendable {
        case addLayer(layerID: UUID, name: String, index: Int?)
        case removeLayer(layerID: UUID)
        case reorderLayer(layerID: UUID, toIndex: Int)
        case setLayerProperty(layerID: UUID, property: LayerProperty)
        case stroke(
            layerID: UUID,
            color: ColorRGBA,
            diameter: Float,
            hardness: Float,
            opacity: Float,
            spacing: Float,
            dabs: [BrushDabRecord]
        )
        case rasterPatch(layerID: UUID, actionName: String)
        case transformDocument(actionName: String, newSize: PixelSize)
    }
}

public protocol Command: Sendable {
    var name: String { get }
    var origin: Origin { get }
    var record: CommandRecord { get }

    /// Estimated memory retained by this command (used for History memory capping).
    var estimatedMemoryBytes: Int { get }

    func apply(_ doc: inout Document, _ store: TileStorage) throws
    func undo(_ doc: inout Document, _ store: TileStorage) throws

    /// Called when this command is permanently discarded from History (evicted or redo cleared).
    /// Implementations should release any tile IDs that are no longer referenced by the live document.
    func discardRetainedTiles(isApplied: Bool, _ store: TileStorage)
}

public extension Command {
    var estimatedMemoryBytes: Int { 256 }
    func discardRetainedTiles(isApplied: Bool, _ store: TileStorage) {}
}
