import Foundation
import Testing
import ZIPFoundation
@testable import PaintDropCore

@Suite("Pdrop File Format")
struct PdropDocumentCodecTests {
    @Test func saveAndOpenRoundTripIsPixelExact() throws {
        let store1 = InMemoryTileStorage()
        let size = PixelSize(width: 512, height: 512)

        let t00 = store1.allocateFilledTile(color: ColorRGBA(r: 0.25, g: 0.5, b: 0.75, a: 1.0))
        let t11 = store1.allocateFilledTile(color: ColorRGBA(r: 1.0, g: 0.0, b: 0.5, a: 0.5))

        let bg = Layer(
            name: "Background",
            visible: true,
            opacity: 1.0,
            blendMode: .normal,
            kind: .raster(TileStore(tiles: [TileCoord(x: 0, y: 0): t00]))
        )
        let fg = Layer(
            name: "Accent",
            visible: true,
            opacity: 0.65,
            blendMode: .overlay,
            kind: .raster(TileStore(tiles: [TileCoord(x: 1, y: 1): t11]))
        )

        let original = Document(
            size: size,
            layers: LayerTree(nodes: [.layer(bg), .layer(fg)])
        )

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).pdrop")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try PdropDocumentCodec.save(document: original, store: store1, to: tempURL)
        #expect(FileManager.default.fileExists(atPath: tempURL.path))

        let store2 = InMemoryTileStorage()
        let reopened = try PdropDocumentCodec.open(from: tempURL, store: store2)

        #expect(reopened.id == original.id)
        #expect(reopened.size == original.size)
        #expect(reopened.colorSpace == original.colorSpace)
        #expect(reopened.layers.count == 2)

        let reopenedBG = try #require(reopened.layers.layer(withID: bg.id))
        let reopenedFG = try #require(reopened.layers.layer(withID: fg.id))
        #expect(reopenedFG.blendMode == .overlay)
        #expect(reopenedFG.opacity == 0.65)

        let bgTileID = try #require(reopenedBG.kind.tileStore?[TileCoord(x: 0, y: 0)])
        let fgTileID = try #require(reopenedFG.kind.tileStore?[TileCoord(x: 1, y: 1)])

        // Pixel-for-pixel exact byte comparison
        #expect(store2.readTileData(bgTileID) == store1.readTileData(t00))
        #expect(store2.readTileData(fgTileID) == store1.readTileData(t11))
    }

    @Test func saveWritesThumbnailPngEntry() throws {
        let store = InMemoryTileStorage()
        let doc = Document(size: PixelSize(width: 256, height: 256))
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("thumb-\(UUID().uuidString).pdrop")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try PdropDocumentCodec.save(document: doc, store: store, to: tempURL, thumbnailPNG: fakePNG)

        let archive = try Archive(url: tempURL, accessMode: .read)
        let entry = try #require(archive["thumbnail.png"])
        var extracted = Data()
        _ = try archive.extract(entry) { extracted.append($0) }
        #expect(extracted == fakePNG)
    }
}
