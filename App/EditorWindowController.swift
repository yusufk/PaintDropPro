import AppKit
import PaintDropCore
import PaintDropRender
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class EditorWindowController: NSWindowController {
    let session: DocumentSession
    let canvasView: CanvasView

    private var palettesVisible = true
    private var leftToolView: NSView?
    private var rightPaletteView: NSView?
    private var leftWidthConstraint: NSLayoutConstraint?
    private var rightWidthConstraint: NSLayoutConstraint?

    init(session: DocumentSession, onOpenDroppedFiles: @escaping ([URL]) -> Void) {
        self.session = session
        self.canvasView = CanvasView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), session: session)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1360, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 820, height: 540)
        window.tabbingMode = .preferred
        window.title = session.displayTitle

        super.init(window: window)

        canvasView.onTogglePalettes = { [weak self] in
            self?.togglePalettes(nil)
        }
        canvasView.onOpenDroppedFiles = onOpenDroppedFiles
        session.onTitleNeedsUpdate = { [weak self] in
            guard let self else { return }
            self.window?.title = self.session.displayTitle
        }

        buildPSPLayout(in: window)
        window.center()
        window.makeFirstResponder(canvasView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildPSPLayout(in window: NSWindow) {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        // Top Tool Options Bar
        let optionsBar = NSHostingView(
            rootView: ToolOptionsBarView(
                session: session,
                onZoomFit: { [weak self] in self?.canvasView.fitToWindow(nil) },
                onZoomActual: { [weak self] in self?.canvasView.actualPixels(nil) }
            )
        )
        optionsBar.translatesAutoresizingMaskIntoConstraints = false

        let topSeparator = makeSeparator(horizontal: true)

        // Left Vertical Tool Strip
        let toolStrip = NSHostingView(rootView: ToolStripView(session: session))
        toolStrip.translatesAutoresizingMaskIntoConstraints = false
        self.leftToolView = toolStrip

        let leftSeparator = makeSeparator(horizontal: false)

        // Center Metal Canvas
        canvasView.translatesAutoresizingMaskIntoConstraints = false

        // Right Docked Palette Stack
        let rightSeparator = makeSeparator(horizontal: false)
        let palettes = NSHostingView(
            rootView: RightPalettesView(
                session: session,
                hud: session.hud,
                onZoomFit: { [weak self] in self?.canvasView.fitToWindow(nil) },
                onZoomActual: { [weak self] in self?.canvasView.actualPixels(nil) },
                onZoomChanged: { [weak self] z in self?.canvasView.setZoom(z) }
            )
        )
        palettes.translatesAutoresizingMaskIntoConstraints = false
        self.rightPaletteView = palettes

        // Bottom Status Bar
        let bottomSeparator = makeSeparator(horizontal: true)
        let statusBar = NSHostingView(rootView: StatusBarView(session: session, hud: session.hud))
        statusBar.translatesAutoresizingMaskIntoConstraints = false

        for sub in [optionsBar, topSeparator, toolStrip, leftSeparator, canvasView, rightSeparator, palettes, bottomSeparator, statusBar] {
            root.addSubview(sub)
        }

        let leftW = toolStrip.widthAnchor.constraint(equalToConstant: 42)
        let rightW = palettes.widthAnchor.constraint(equalToConstant: 256)
        self.leftWidthConstraint = leftW
        self.rightWidthConstraint = rightW

        NSLayoutConstraint.activate([
            // Top bar
            optionsBar.topAnchor.constraint(equalTo: root.topAnchor),
            optionsBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            optionsBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            optionsBar.heightAnchor.constraint(equalToConstant: 36),

            topSeparator.topAnchor.constraint(equalTo: optionsBar.bottomAnchor),
            topSeparator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topSeparator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topSeparator.heightAnchor.constraint(equalToConstant: 1),

            // Bottom status bar
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 24),

            bottomSeparator.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            bottomSeparator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomSeparator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomSeparator.heightAnchor.constraint(equalToConstant: 1),

            // Left tool strip
            toolStrip.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            toolStrip.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            toolStrip.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            leftW,

            leftSeparator.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            leftSeparator.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            leftSeparator.leadingAnchor.constraint(equalTo: toolStrip.trailingAnchor),
            leftSeparator.widthAnchor.constraint(equalToConstant: 1),

            // Right palettes
            palettes.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            palettes.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            palettes.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            rightW,

            rightSeparator.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            rightSeparator.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            rightSeparator.trailingAnchor.constraint(equalTo: palettes.leadingAnchor),
            rightSeparator.widthAnchor.constraint(equalToConstant: 1),

            // Center canvas
            canvasView.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            canvasView.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            canvasView.leadingAnchor.constraint(equalTo: leftSeparator.trailingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: rightSeparator.leadingAnchor),
        ])

        window.contentView = root
    }

    private func makeSeparator(horizontal: Bool) -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    // MARK: - Menu Actions

    @objc func togglePalettes(_ sender: Any?) {
        palettesVisible.toggle()
        leftWidthConstraint?.constant = palettesVisible ? 42 : 0
        rightWidthConstraint?.constant = palettesVisible ? 256 : 0
        leftToolView?.isHidden = !palettesVisible
        rightPaletteView?.isHidden = !palettesVisible
    }

    @objc func saveDocument(_ sender: Any?) {
        if let url = session.fileURL {
            do {
                try session.save(to: url)
            } catch {
                presentErrorAlert("Save failed", error: error)
            }
        } else {
            saveDocumentAs(sender)
        }
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pdrop") ?? .data]
        panel.nameFieldStringValue = (session.fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled") + ".pdrop"
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try self.session.save(to: url)
            } catch {
                self.presentErrorAlert("Save failed", error: error)
            }
        }
    }

    @objc func exportPNG(_ sender: Any?) { exportWithPanel(format: .png) }
    @objc func exportJPEG(_ sender: Any?) { exportWithPanel(format: .jpeg) }
    @objc func exportTIFF(_ sender: Any?) { exportWithPanel(format: .tiff) }
    @objc func exportHEIC(_ sender: Any?) { exportWithPanel(format: .heic) }

    private func exportWithPanel(format: ExportImageFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.utType]
        let base = session.fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
        panel.nameFieldStringValue = "\(base).\(format.fileExtension)"
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try self.session.export(to: url, format: format)
            } catch {
                self.presentErrorAlert("Export failed", error: error)
            }
        }
    }

    @objc func performUndo(_ sender: Any?) { session.undo() }
    @objc func performRedo(_ sender: Any?) { session.redo() }
    @objc func copySelection(_ sender: Any?) { session.copyToClipboard() }
    @objc func cutSelection(_ sender: Any?) { session.cutToClipboard() }
    @objc func pasteAsLayer(_ sender: Any?) { session.pasteFromClipboard() }

    @objc func selectAllCanvas(_ sender: Any?) { session.selectAll() }
    @objc func deselectCanvas(_ sender: Any?) { session.deselect() }
    @objc func invertSelectionCanvas(_ sender: Any?) { session.invertSelection() }

    @objc func cropToSelection(_ sender: Any?) { session.cropToSelection() }
    @objc func startFreeTransform(_ sender: Any?) { session.activeTool = .freeTransform }
    @objc func rotate90CW(_ sender: Any?) { session.applyTransform(.rotate90CW) }
    @objc func rotate90CCW(_ sender: Any?) { session.applyTransform(.rotate90CCW) }
    @objc func rotate180(_ sender: Any?) { session.applyTransform(.rotate180) }
    @objc func flipHorizontal(_ sender: Any?) { session.applyTransform(.flipHorizontal) }
    @objc func flipVertical(_ sender: Any?) { session.applyTransform(.flipVertical) }

    @objc func showResizeDialog(_ sender: Any?) {
        promptForDimensions(
            title: "Resize Image",
            initialWidth: session.document.size.width,
            initialHeight: session.document.size.height
        ) { [weak self] w, h in
            self?.session.applyTransform(.resize(PixelSize(width: w, height: h)))
        }
    }

    @objc func showCanvasSizeDialog(_ sender: Any?) {
        promptForDimensions(
            title: "Canvas Size",
            initialWidth: session.document.size.width,
            initialHeight: session.document.size.height
        ) { [weak self] w, h in
            self?.session.applyTransform(.canvasSize(PixelSize(width: w, height: h)))
        }
    }

    private func promptForDimensions(
        title: String,
        initialWidth: Int,
        initialHeight: Int,
        completion: @escaping (Int, Int) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 220, height: 56)

        let wField = NSTextField(string: "\(initialWidth)")
        let hField = NSTextField(string: "\(initialHeight)")

        let wRow = NSStackView(views: [NSTextField(labelWithString: "Width (px):"), wField])
        let hRow = NSStackView(views: [NSTextField(labelWithString: "Height (px):"), hField])
        stack.addArrangedSubview(wRow)
        stack.addArrangedSubview(hRow)
        alert.accessoryView = stack

        if alert.runModal() == .alertFirstButtonReturn {
            let w = max(1, min(16384, Int(wField.stringValue) ?? initialWidth))
            let h = max(1, min(16384, Int(hField.stringValue) ?? initialHeight))
            completion(w, h)
        }
    }

    private func presentErrorAlert(_ title: String, error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }
}
