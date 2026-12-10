import Foundation

public struct Selection: Hashable, Codable, Sendable {
    public var maskTiles: TileStore

    public init(maskTiles: TileStore = TileStore()) {
        self.maskTiles = maskTiles
    }
}

public struct DocumentMetadata: Hashable, Codable, Sendable {
    public var created: Date
    public var modified: Date
    public var appVersion: String

    public init(
        created: Date = Date(),
        modified: Date = Date(),
        appVersion: String = PaintDropCoreVersion.current
    ) {
        self.created = created
        self.modified = modified
        self.appVersion = appVersion
    }
}

public struct Document: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var size: PixelSize
    public var colorSpace: ColorSpace
    public var layers: LayerTree
    public var selection: Selection?
    public var metadata: DocumentMetadata

    public init(
        id: UUID = UUID(),
        size: PixelSize,
        colorSpace: ColorSpace = .sRGB,
        layers: LayerTree = LayerTree(),
        selection: Selection? = nil,
        metadata: DocumentMetadata = DocumentMetadata()
    ) {
        self.id = id
        self.size = size
        self.colorSpace = colorSpace
        self.layers = layers
        self.selection = selection
        self.metadata = metadata
    }
}
