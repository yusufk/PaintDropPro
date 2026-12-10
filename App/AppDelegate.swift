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
            let history = History()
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
            let canvas = try CanvasView(
                frame: window.contentLayoutRect,
                document: doc,
                activeLayerID: top.id,
                tilePool: pool,
                history: history
            )
            canvas.autoresizingMask = [.width, .height]
            canvas.onViewportChanged = { [weak window] vp in
                let pct = Int(round(vp.zoom * 100))
                window?.title = "PaintDrop Pro (M0 Spike) - \(pct)%"
            }
            window.contentView = canvas
            window.makeFirstResponder(canvas)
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

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit PaintDrop Pro",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        // Edit menu (Cmd+Z, Shift+Cmd+Z)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(
            withTitle: "Undo",
            action: #selector(CanvasView.performUndo(_:)),
            keyEquivalent: "z"
        )
        let redoItem = NSMenuItem(
            title: "Redo",
            action: #selector(CanvasView.performRedo(_:)),
            keyEquivalent: "Z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenuItem.submenu = editMenu

        // View menu (Cmd+0, Cmd+1, Cmd++, Cmd+-)
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(
            withTitle: "Fit to Window",
            action: #selector(CanvasView.fitToWindow(_:)),
            keyEquivalent: "0"
        )
        viewMenu.addItem(
            withTitle: "Actual Pixels",
            action: #selector(CanvasView.actualPixels(_:)),
            keyEquivalent: "1"
        )
        viewMenu.addItem(NSMenuItem.separator())
        viewMenu.addItem(
            withTitle: "Zoom In",
            action: #selector(CanvasView.zoomIn(_:)),
            keyEquivalent: "+"
        )
        let zoomInEq = NSMenuItem(
            title: "Zoom In",
            action: #selector(CanvasView.zoomIn(_:)),
            keyEquivalent: "="
        )
        zoomInEq.isAlternate = true
        zoomInEq.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(zoomInEq)
        viewMenu.addItem(
            withTitle: "Zoom Out",
            action: #selector(CanvasView.zoomOut(_:)),
            keyEquivalent: "-"
        )
        viewMenuItem.submenu = viewMenu

        NSApp.mainMenu = mainMenu
    }
}
