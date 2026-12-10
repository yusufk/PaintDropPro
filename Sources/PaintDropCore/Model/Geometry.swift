import Foundation

public enum TileConstants {
    public static let tileSize: Int = 256
    public static let channelsPerPixel: Int = 4
    public static let bytesPerChannel: Int = 2 // IEEE 754 float16 (rgba16Float)
    public static let bytesPerPixel: Int = channelsPerPixel * bytesPerChannel
    public static let bytesPerTile: Int = tileSize * tileSize * bytesPerPixel // 524,288 bytes (512 KB)
}

public struct PixelSize: Hashable, Codable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        precondition(width > 0 && height > 0, "PixelSize dimensions must be positive")
        self.width = width
        self.height = height
    }

    public var tileColumns: Int {
        (width + TileConstants.tileSize - 1) / TileConstants.tileSize
    }

    public var tileRows: Int {
        (height + TileConstants.tileSize - 1) / TileConstants.tileSize
    }
}

public struct TileCoord: Hashable, Codable, Sendable, Comparable {
    public var x: Int
    public var y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }

    public static func < (lhs: TileCoord, rhs: TileCoord) -> Bool {
        if lhs.y != rhs.y {
            return lhs.y < rhs.y
        }
        return lhs.x < rhs.x
    }
}

public struct TileID: Hashable, Codable, Sendable {
    public var rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

public enum ColorSpace: String, Hashable, Codable, Sendable {
    case sRGB
}

/// Premultiplied or straight RGBA colour in floating-point sRGB (0.0 to 1.0 typical range).
public struct ColorRGBA: Hashable, Codable, Sendable {
    public var r: Float
    public var g: Float
    public var b: Float
    public var a: Float

    public init(r: Float, g: Float, b: Float, a: Float = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public static let clear = ColorRGBA(r: 0, g: 0, b: 0, a: 0)
    public static let black = ColorRGBA(r: 0, g: 0, b: 0, a: 1)
    public static let white = ColorRGBA(r: 1, g: 1, b: 1, a: 1)
    public static let red = ColorRGBA(r: 1, g: 0, b: 0, a: 1)
    public static let green = ColorRGBA(r: 0, g: 1, b: 0, a: 1)
    public static let blue = ColorRGBA(r: 0, g: 0, b: 1, a: 1)
}

/// Sparse mapping of tile coordinates to opaque tile texture IDs.
public struct TileStore: Hashable, Codable, Sendable {
    public var tiles: [TileCoord: TileID]

    public init(tiles: [TileCoord: TileID] = [:]) {
        self.tiles = tiles
    }

    public var count: Int {
        tiles.count
    }

    public var isEmpty: Bool {
        tiles.isEmpty
    }

    public subscript(coord: TileCoord) -> TileID? {
        get { tiles[coord] }
        set { tiles[coord] = newValue }
    }

    public var allocatedCoords: [TileCoord] {
        tiles.keys.sorted()
    }
}
