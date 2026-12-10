import Foundation
import ZIPFoundation

public enum PdropCodecError: Error, Sendable {
    case archiveOpenFailed(URL)
    case missingManifest
    case unsupportedFormatVersion(Int)
    case missingTileEntry(String)
    case corruptTileData(String)
}

/// Saves and opens native `.pdrop` zip archives with atomic writes.
public enum PdropDocumentCodec {
    public static let currentFormatVersion: Int = 1

    private struct Manifest: Codable {
        var formatVersion: Int
        var tileSize: Int
        var tileEncoding: String
        var id: UUID
        var size: PixelSize
        var colorSpace: ColorSpace
        var created: Date
        var modified: Date
        var appVersion: String
        var layers: [ManifestNode]
    }

    private enum ManifestNode: Codable {
        case layer(ManifestLayer)
        case group(ManifestGroup)
    }

    private struct ManifestLayer: Codable {
        var id: UUID
        var name: String
        var visible: Bool
        var opacity: Float
        var blendMode: BlendMode
        var kind: ManifestLayerKind
    }

    private enum ManifestLayerKind: Codable {
        case raster(tiles: [TileCoord])
        case vector(VectorContent)
        case adjustment(AdjustmentSpec)
        case text(TextContent)
    }

    private struct ManifestGroup: Codable {
        var id: UUID
        var name: String
        var visible: Bool
        var opacity: Float
        var blendMode: BlendMode
        var children: [ManifestNode]
    }

    public static func save(
        document: Document,
        store: TileStorage,
        to destinationURL: URL,
        thumbnailPNG: Data? = nil,
        compression: CompressionMethod = .deflate
    ) throws {
        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let tempURL = parentDir.appendingPathComponent(
            ".\(destinationURL.lastPathComponent).tmp-\(UUID().uuidString)"
        )
        defer {
            try? fm.removeItem(at: tempURL)
        }

        let archive: Archive
        do {
            archive = try Archive(url: tempURL, accessMode: .create)
        } catch {
            throw PdropCodecError.archiveOpenFailed(tempURL)
        }

        var tileEntries: [(path: String, tileID: TileID)] = []
        let manifestNodes = buildManifestNodes(from: document.layers.nodes, collecting: &tileEntries)

        let manifest = Manifest(
            formatVersion: currentFormatVersion,
            tileSize: TileConstants.tileSize,
            tileEncoding: "rgba16f",
            id: document.id,
            size: document.size,
            colorSpace: document.colorSpace,
            created: document.metadata.created,
            modified: Date(),
            appVersion: document.metadata.appVersion,
            layers: manifestNodes
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let manifestData = try encoder.encode(manifest)

        try addDataEntry(manifestData, path: "manifest.json", compression: .deflate, to: archive)

        if let thumb = thumbnailPNG {
            try addDataEntry(thumb, path: "thumbnail.png", compression: .none, to: archive)
        }

        for entry in tileEntries {
            guard let tileData = store.readTileData(entry.tileID) else {
                throw PdropCodecError.missingTileEntry(entry.path)
            }
            try addDataEntry(tileData, path: entry.path, compression: compression, to: archive)
        }

        // Atomic replacement
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destinationURL)
        }
    }

    public static func open(
        from url: URL,
        store: TileStorage
    ) throws -> Document {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw PdropCodecError.archiveOpenFailed(url)
        }

        guard let manifestEntry = archive["manifest.json"] else {
            throw PdropCodecError.missingManifest
        }
        let manifestData = try extractData(entry: manifestEntry, from: archive)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(Manifest.self, from: manifestData)

        guard manifest.formatVersion <= currentFormatVersion else {
            throw PdropCodecError.unsupportedFormatVersion(manifest.formatVersion)
        }

        let nodes = try restoreNodes(from: manifest.layers, archive: archive, store: store)
        return Document(
            id: manifest.id,
            size: manifest.size,
            colorSpace: manifest.colorSpace,
            layers: LayerTree(nodes: nodes),
            selection: nil,
            metadata: DocumentMetadata(
                created: manifest.created,
                modified: manifest.modified,
                appVersion: manifest.appVersion
            )
        )
    }

    // MARK: - Helpers

    private static func tilePath(layerID: UUID, coord: TileCoord) -> String {
        "tiles/\(layerID.uuidString)/\(coord.x)_\(coord.y).tile"
    }

    private static func buildManifestNodes(
        from nodes: [LayerNode],
        collecting entries: inout [(path: String, tileID: TileID)]
    ) -> [ManifestNode] {
        nodes.map { node in
            switch node {
            case .layer(let layer):
                let manifestKind: ManifestLayerKind
                switch layer.kind {
                case .raster(let tileStore):
                    let coords = tileStore.allocatedCoords
                    for coord in coords {
                        if let tileID = tileStore[coord] {
                            entries.append((tilePath(layerID: layer.id, coord: coord), tileID))
                        }
                    }
                    manifestKind = .raster(tiles: coords)
                case .vector(let v):
                    manifestKind = .vector(v)
                case .adjustment(let a):
                    manifestKind = .adjustment(a)
                case .text(let t):
                    manifestKind = .text(t)
                }
                return .layer(
                    ManifestLayer(
                        id: layer.id,
                        name: layer.name,
                        visible: layer.visible,
                        opacity: layer.opacity,
                        blendMode: layer.blendMode,
                        kind: manifestKind
                    )
                )
            case .group(let group):
                return .group(
                    ManifestGroup(
                        id: group.id,
                        name: group.name,
                        visible: group.visible,
                        opacity: group.opacity,
                        blendMode: group.blendMode,
                        children: buildManifestNodes(from: group.children, collecting: &entries)
                    )
                )
            }
        }
    }

    private static func restoreNodes(
        from manifestNodes: [ManifestNode],
        archive: Archive,
        store: TileStorage
    ) throws -> [LayerNode] {
        try manifestNodes.map { node in
            switch node {
            case .layer(let ml):
                let kind: LayerKind
                switch ml.kind {
                case .raster(let coords):
                    var tiles: [TileCoord: TileID] = [:]
                    tiles.reserveCapacity(coords.count)
                    for coord in coords {
                        let path = tilePath(layerID: ml.id, coord: coord)
                        guard let entry = archive[path] else {
                            throw PdropCodecError.missingTileEntry(path)
                        }
                        let data = try extractData(entry: entry, from: archive)
                        guard data.count == TileConstants.bytesPerTile else {
                            throw PdropCodecError.corruptTileData(path)
                        }
                        let tileID = store.allocateEmptyTile()
                        store.writeTileData(tileID, data: data)
                        tiles[coord] = tileID
                    }
                    kind = .raster(TileStore(tiles: tiles))
                case .vector(let v):
                    kind = .vector(v)
                case .adjustment(let a):
                    kind = .adjustment(a)
                case .text(let t):
                    kind = .text(t)
                }
                return .layer(
                    Layer(
                        id: ml.id,
                        name: ml.name,
                        visible: ml.visible,
                        opacity: ml.opacity,
                        blendMode: ml.blendMode,
                        kind: kind
                    )
                )
            case .group(let mg):
                let children = try restoreNodes(from: mg.children, archive: archive, store: store)
                return .group(
                    LayerGroup(
                        id: mg.id,
                        name: mg.name,
                        visible: mg.visible,
                        opacity: mg.opacity,
                        blendMode: mg.blendMode,
                        children: children
                    )
                )
            }
        }
    }

    private static func addDataEntry(
        _ data: Data,
        path: String,
        compression: CompressionMethod,
        to archive: Archive
    ) throws {
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: compression
        ) { position, size in
            let start = Int(position)
            let end = min(start + size, data.count)
            return data.subdata(in: start..<end)
        }
    }

    private static func extractData(entry: Entry, from archive: Archive) throws -> Data {
        var result = Data()
        result.reserveCapacity(Int(entry.uncompressedSize))
        _ = try archive.extract(entry) { chunk in
            result.append(chunk)
        }
        return result
    }
}
