import AppKit
import PaintDropCore
import PaintDropRender
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windowControllers: [EditorWindowController] = []
    private var recentMenu: NSMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()
        openBlankDocument(asTab: false)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Handles drag-and-drop onto the Dock icon or Finder "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        openFiles(urls)
    }

    // MARK: - Document Lifecycle

    @objc func newDocument(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "New Image"
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 220, height: 56)

        let wField = NSTextField(string: "1920")
        let hField = NSTextField(string: "1080")
        stack.addArrangedSubview(NSStackView(views: [NSTextField(labelWithString: "Width (px):"), wField]))
        stack.addArrangedSubview(NSStackView(views: [NSTextField(labelWithString: "Height (px):"), hField]))
        alert.accessoryView = stack

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let w = max(1, min(16384, Int(wField.stringValue) ?? 1920))
        let h = max(1, min(16384, Int(hField.stringValue) ?? 1080))
        openBlankDocument(width: w, height: h, asTab: !windowControllers.isEmpty)
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        var types: [UTType] = [.png, .jpeg, .tiff, .heic, .gif, .bmp]
        if let pdrop = UTType(filenameExtension: "pdrop") {
            types.insert(pdrop, at: 0)
        }
        panel.allowedContentTypes = types

        if panel.runModal() == .OK {
            openFiles(panel.urls)
        }
    }

    private func openBlankDocument(width: Int = 1920, height: Int = 1080, asTab: Bool) {
        do {
            let session = try DocumentSession.makeDefaultBlank(width: width, height: height, fillColor: .white)
            presentController(for: session, asTab: asTab)
        } catch {
            NSLog("Failed to create blank document: \(error)")
        }
    }

    private func openFiles(_ urls: [URL]) {
        for url in urls {
            do {
                let pool = try TileTexturePool()
                let doc: Document
                if url.pathExtension.lowercased() == "pdrop" {
                    doc = try PdropDocumentCodec.open(from: url, store: pool)
                } else {
                    doc = try ImageIOBridge.importDocument(from: url, pool: pool)
                }
                let session = try DocumentSession(document: doc, tilePool: pool, fileURL: url)
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
                presentController(for: session, asTab: !windowControllers.isEmpty)
            } catch {
                let alert = NSAlert()
                alert.messageText = "Could not open \(url.lastPathComponent)"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func presentController(for session: DocumentSession, asTab: Bool) {
        let controller = EditorWindowController(session: session) { [weak self] urls in
            self?.openFiles(urls)
        }

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: controller.window,
            queue: .main
        ) { [weak self, weak controller] _ in
            guard let self, let controller else { return }
            MainActor.assumeIsolated {
                self.windowControllers.removeAll { $0 === controller }
            }
        }

        if asTab, let keyWindow = NSApp.keyWindow ?? windowControllers.last?.window,
           let newWindow = controller.window {
            keyWindow.addTabbedWindow(newWindow, ordered: .above)
            newWindow.makeKeyAndOrderFront(nil)
        } else {
            controller.showWindow(nil)
        }
        windowControllers.append(controller)
    }

    // MARK: - Main Menu

    private func setupMenus() {
        let mainMenu = NSMenu()

        // App Menu
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About PaintDrop Pro", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide PaintDrop Pro", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit PaintDrop Pro", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // File Menu
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New…", action: #selector(newDocument(_:)), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "Open…", action: #selector(openDocument(_:)), keyEquivalent: "o")

        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentSubmenu = NSMenu(title: "Open Recent")
        recentSubmenu.delegate = self
        recentItem.submenu = recentSubmenu
        self.recentMenu = recentSubmenu
        fileMenu.addItem(recentItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Save", action: #selector(EditorWindowController.saveDocument(_:)), keyEquivalent: "s")
        let saveAs = NSMenuItem(title: "Save As…", action: #selector(EditorWindowController.saveDocumentAs(_:)), keyEquivalent: "S")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(saveAs)

        let exportItem = NSMenuItem(title: "Export", action: nil, keyEquivalent: "")
        let exportMenu = NSMenu(title: "Export")
        exportMenu.addItem(withTitle: "PNG…", action: #selector(EditorWindowController.exportPNG(_:)), keyEquivalent: "")
        exportMenu.addItem(withTitle: "JPEG…", action: #selector(EditorWindowController.exportJPEG(_:)), keyEquivalent: "")
        exportMenu.addItem(withTitle: "TIFF…", action: #selector(EditorWindowController.exportTIFF(_:)), keyEquivalent: "")
        exportMenu.addItem(withTitle: "HEIC…", action: #selector(EditorWindowController.exportHEIC(_:)), keyEquivalent: "")
        exportItem.submenu = exportMenu
        fileMenu.addItem(exportItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu

        // Edit Menu
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: #selector(EditorWindowController.performUndo(_:)), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: #selector(EditorWindowController.performRedo(_:)), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(EditorWindowController.cutSelection(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(EditorWindowController.copySelection(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste as New Layer", action: #selector(EditorWindowController.pasteAsLayer(_:)), keyEquivalent: "v")
        editItem.submenu = editMenu

        // Image Menu
        let imageItem = NSMenuItem()
        mainMenu.addItem(imageItem)
        let imageMenu = NSMenu(title: "Image")
        imageMenu.addItem(withTitle: "Crop to Selection", action: #selector(EditorWindowController.cropToSelection(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Free Transform", action: #selector(EditorWindowController.startFreeTransform(_:)), keyEquivalent: "t")
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Resize Image…", action: #selector(EditorWindowController.showResizeDialog(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Canvas Size…", action: #selector(EditorWindowController.showCanvasSizeDialog(_:)), keyEquivalent: "")
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Rotate 90° Clockwise", action: #selector(EditorWindowController.rotate90CW(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Rotate 90° Counter-Clockwise", action: #selector(EditorWindowController.rotate90CCW(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Rotate 180°", action: #selector(EditorWindowController.rotate180(_:)), keyEquivalent: "")
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Flip Horizontal", action: #selector(EditorWindowController.flipHorizontal(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Flip Vertical", action: #selector(EditorWindowController.flipVertical(_:)), keyEquivalent: "")
        imageItem.submenu = imageMenu

        // Selection Menu
        let selItem = NSMenuItem()
        mainMenu.addItem(selItem)
        let selMenu = NSMenu(title: "Selection")
        selMenu.addItem(withTitle: "Select All", action: #selector(EditorWindowController.selectAllCanvas(_:)), keyEquivalent: "a")
        selMenu.addItem(withTitle: "Deselect", action: #selector(EditorWindowController.deselectCanvas(_:)), keyEquivalent: "d")
        let inv = NSMenuItem(title: "Invert Selection", action: #selector(EditorWindowController.invertSelectionCanvas(_:)), keyEquivalent: "I")
        inv.keyEquivalentModifierMask = [.command, .shift]
        selMenu.addItem(inv)
        selItem.submenu = selMenu

        // View Menu
        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Fit to Window", action: #selector(CanvasView.fitToWindow(_:)), keyEquivalent: "0")
        viewMenu.addItem(withTitle: "Actual Pixels", action: #selector(CanvasView.actualPixels(_:)), keyEquivalent: "1")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Zoom In", action: #selector(CanvasView.zoomIn(_:)), keyEquivalent: "+")
        let zoomInEq = NSMenuItem(title: "Zoom In", action: #selector(CanvasView.zoomIn(_:)), keyEquivalent: "=")
        zoomInEq.isAlternate = true
        zoomInEq.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(zoomInEq)
        viewMenu.addItem(withTitle: "Zoom Out", action: #selector(CanvasView.zoomOut(_:)), keyEquivalent: "-")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Toggle Palettes (Tab)", action: #selector(EditorWindowController.togglePalettes(_:)), keyEquivalent: "")
        viewItem.submenu = viewMenu

        // Window Menu
        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Show Next Tab", action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "")
        windowMenu.addItem(withTitle: "Show Previous Tab", action: #selector(NSWindow.selectPreviousTab(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Open Recent Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let urls = NSDocumentController.shared.recentDocumentURLs
        if urls.isEmpty {
            let empty = NSMenuItem(title: "No Recent Documents", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for url in urls {
                let item = NSMenuItem(
                    title: url.lastPathComponent,
                    action: #selector(openRecentItem(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = url
                item.toolTip = url.path
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let clearItem = NSMenuItem(
                title: "Clear Menu",
                action: #selector(clearRecentDocuments(_:)),
                keyEquivalent: ""
            )
            clearItem.target = self
            menu.addItem(clearItem)
        }
    }

    @objc private func openRecentItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openFiles([url])
    }

    @objc private func clearRecentDocuments(_ sender: Any?) {
        NSDocumentController.shared.clearRecentDocuments(nil)
    }
}
