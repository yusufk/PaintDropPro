import AppKit
import PaintDropCore
import PaintDropRender

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindow: NSWindow?
    private var canvasView: CanvasView?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "PaintDrop Pro (M0 Spike)"

        do {
            let pool = try TileTexturePool()
            let size = PixelSize(width: 3840, height: 2160)
            let bg = Layer(
                name: "Background",
                opacity: 1.0,
                kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 0.96, g: 0.95, b: 0.92, a: 1.0)))
            )
            let mid = Layer(
                name: "Mid Tint",
                opacity: 0.35,
                kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 0.15, g: 0.45, b: 0.85, a: 1.0)))
            )
            let top = Layer(
                name: "Paint Layer",
                opacity: 1.0,
                kind: .raster(TileStore())
            )
            let doc = Document(
                size: size,
                layers: LayerTree(nodes: [.layer(bg), .layer(mid), .layer(top)])
            )
            let canvas = try CanvasView(frame: window.contentLayoutRect, document: doc, tilePool: pool)
            canvas.autoresizingMask = [.width, .height]
            window.contentView = canvas
            self.canvasView = canvas
        } catch {
            NSLog("Failed to initialize Metal canvas: \(error)")
        }

        window.center()
        window.makeKeyAndOrderFront(nil)
        self.mainWindow = window

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func setupMenus() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit PaintDrop Pro",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        NSApp.mainMenu = mainMenu
    }
}
