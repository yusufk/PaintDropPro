import AppKit
import PaintDropCore
import PaintDropRender
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Left Vertical Tool Strip

struct ToolStripView: View {
    @ObservedObject var session: DocumentSession

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(EditorTool.allCases) { tool in
                    Button {
                        session.activeTool = tool
                    } label: {
                        Image(systemName: tool.symbolName)
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 30, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(session.activeTool == tool ? Color.accentColor.opacity(0.22) : Color.clear)
                            )
                            .foregroundStyle(session.activeTool == tool ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help("\(tool.title) (\(tool.shortcutKey))")
                    .accessibilityLabel("\(tool.title) tool")
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 5)
        }
        .frame(width: 42)
        .background(.windowBackground)
    }
}

// MARK: - Top Dynamic Tool Options Bar

struct ToolOptionsBarView: View {
    @ObservedObject var session: DocumentSession
    var onZoomFit: () -> Void
    var onZoomActual: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Label(session.activeTool.title, systemImage: session.activeTool.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .frame(minWidth: 110, alignment: .leading)

            Divider().frame(height: 18)

            switch session.activeTool {
            case .brush, .eraser:
                HStack(spacing: 6) {
                    Text("Size")
                    Slider(value: $session.brushDiameter, in: 1...250)
                        .frame(width: 90)
                    Text("\(Int(session.brushDiameter)) px")
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
                HStack(spacing: 6) {
                    Text("Hardness")
                    Slider(value: $session.brushHardness, in: 0...1)
                        .frame(width: 75)
                    Text("\(Int(session.brushHardness * 100))%")
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }
                HStack(spacing: 6) {
                    Text("Opacity")
                    Slider(value: $session.brushOpacity, in: 0.05...1)
                        .frame(width: 75)
                    Text("\(Int(session.brushOpacity * 100))%")
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }
                HStack(spacing: 6) {
                    Text("Spacing")
                    Slider(value: $session.brushSpacing, in: 0.05...1.0)
                        .frame(width: 55)
                }
                HStack(spacing: 6) {
                    Text("Smooth")
                    Slider(value: $session.brushSmoothing, in: 0...1)
                        .frame(width: 60)
                }
                Toggle("Pressure", isOn: $session.pressureSensitivity)
                    .toggleStyle(.checkbox)

            case .freeTransform:
                if let ft = session.freeTransform {
                    let deg = Int(round(ft.rotationRadians * 180.0 / .pi))
                    Text("Scale \(Int(round(ft.scaleX * 100)))% × \(Int(round(ft.scaleY * 100)))% · \(deg)°")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Apply (Return)") {
                        session.commitFreeTransform()
                    }
                    .keyboardShortcut(.return, modifiers: [])
                    Button("Cancel (Esc)") {
                        session.cancelFreeTransform()
                    }
                } else {
                    Text("Active layer has no raster content to transform")
                        .foregroundStyle(.secondary)
                }

            case .fill, .magicWand:
                HStack(spacing: 6) {
                    Text("Tolerance")
                    Slider(value: $session.fillTolerance, in: 0...1)
                        .frame(width: 110)
                    Text("\(Int(session.fillTolerance * 100))%")
                        .monospacedDigit()
                        .frame(width: 38, alignment: .trailing)
                }
                Toggle("Sample All Layers", isOn: $session.sampleAllLayers)
                    .toggleStyle(.checkbox)
                if session.activeTool == .magicWand {
                    selectionModePicker
                }

            case .selectRect, .selectEllipse, .lasso, .polygonLasso:
                selectionModePicker
                HStack(spacing: 6) {
                    Text("Feather")
                    Stepper("\(session.selectionFeather) px", value: $session.selectionFeather, in: 0...64)
                        .fixedSize()
                }
                Button("Apply Feather") {
                    session.applyFeatherToSelection()
                }
                .disabled(session.selectionMask == nil || session.selectionFeather == 0)

                Button("Deselect") {
                    session.deselect()
                }
                .disabled(session.selectionMask == nil)

            case .crop:
                Text("Drag on canvas to crop, or:")
                    .foregroundStyle(.secondary)
                Button("Crop to Selection") {
                    session.cropToSelection()
                }
                .disabled(session.selectionMask == nil)

            case .zoom, .hand:
                Button("Fit (⌘0)", action: onZoomFit)
                Button("100% (⌘1)", action: onZoomActual)

            case .move, .eyedropper:
                Text(session.activeTool.hint)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(.windowBackground)
    }

    private var selectionModePicker: some View {
        Picker("Mode", selection: $session.selectionMode) {
            ForEach(SelectionCombineMode.allCases, id: \.self) { mode in
                Text(mode.displayName).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: 185)
    }
}

// MARK: - Right Docked Palette Stack (Materials, Layers, History, Navigator)

struct RightPalettesView: View {
    @ObservedObject var session: DocumentSession
    @ObservedObject var hud: CursorHUDState
    var onZoomFit: () -> Void
    var onZoomActual: () -> Void
    var onZoomChanged: (Float) -> Void

    @State private var showMaterials = true
    @State private var showLayers = true
    @State private var showHistory = true
    @State private var showNavigator = true
    @State private var editingBackground = false

    private let quickSwatches: [ColorRGBA] = [
        .black, .white,
        ColorRGBA(r: 0.85, g: 0.16, b: 0.18, a: 1),
        ColorRGBA(r: 0.95, g: 0.55, b: 0.12, a: 1),
        ColorRGBA(r: 0.95, g: 0.82, b: 0.15, a: 1),
        ColorRGBA(r: 0.18, g: 0.68, b: 0.30, a: 1),
        ColorRGBA(r: 0.12, g: 0.45, b: 0.88, a: 1),
        ColorRGBA(r: 0.55, g: 0.25, b: 0.82, a: 1),
    ]

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 8) {
                DisclosureGroup("Materials", isExpanded: $showMaterials) {
                    materialsContent
                        .padding(.top, 6)
                }
                .paletteCard()

                DisclosureGroup("Layers", isExpanded: $showLayers) {
                    layersContent
                        .padding(.top, 6)
                }
                .paletteCard()

                DisclosureGroup("History", isExpanded: $showHistory) {
                    historyContent
                        .padding(.top, 6)
                }
                .paletteCard()

                DisclosureGroup("Navigator", isExpanded: $showNavigator) {
                    navigatorContent
                        .padding(.top, 6)
                }
                .paletteCard()
            }
            .padding(8)
        }
        .frame(width: 256)
        .background(.windowBackground)
    }

    // MARK: Materials (PSP Rainbow Wheel + FG/BG Swatches)

    private var activeColorBinding: Binding<ColorRGBA> {
        Binding(
            get: { editingBackground ? session.backgroundColor : session.foregroundColor },
            set: { newVal in
                if editingBackground {
                    session.backgroundColor = newVal
                } else {
                    session.foregroundColor = newVal
                }
            }
        )
    }

    private var materialsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Classic PSP Rainbow Hue Ring + SV Square
            PSPColorWheelView(color: activeColorBinding)
                .frame(width: 176, height: 176)
                .frame(maxWidth: .infinity)

            HStack(spacing: 10) {
                // Classic PSP overlapping FG / BG swatches (click either to edit on wheel)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(session.backgroundColor.swiftUIColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(editingBackground ? Color.accentColor : Color.primary.opacity(0.4), lineWidth: editingBackground ? 2 : 1)
                        )
                        .frame(width: 28, height: 28)
                        .offset(x: 16, y: 14)
                        .onTapGesture { editingBackground = true }
                        .help("Click to edit Background colour")
                        .accessibilityLabel("Background colour swatch")

                    RoundedRectangle(cornerRadius: 4)
                        .fill(session.foregroundColor.swiftUIColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(!editingBackground ? Color.accentColor : Color.primary.opacity(0.4), lineWidth: !editingBackground ? 2 : 1)
                        )
                        .frame(width: 28, height: 28)
                        .onTapGesture { editingBackground = false }
                        .help("Click to edit Foreground colour")
                        .accessibilityLabel("Foreground colour swatch")
                }
                .frame(width: 48, height: 44)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(editingBackground ? "BG" : "FG")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(activeColorBinding.wrappedValue.hexString)
                            .font(.system(size: 11, design: .monospaced))
                        Spacer()
                        ColorPicker(
                            "",
                            selection: Binding(
                                get: { activeColorBinding.wrappedValue.swiftUIColor },
                                set: { activeColorBinding.wrappedValue = ColorRGBA.fromSwiftUIColor($0) }
                            ),
                            supportsOpacity: true
                        )
                        .labelsHidden()
                        .help("Open macOS Colour Panel")
                    }

                    HStack(spacing: 6) {
                        Button("Swap (X)") { session.swapColors() }
                        Button("Reset (D)") { session.resetColors() }
                    }
                    .font(.system(size: 10))
                }
            }

            HStack(spacing: 5) {
                ForEach(Array(quickSwatches.enumerated()), id: \.offset) { _, swatch in
                    Button {
                        activeColorBinding.wrappedValue = swatch
                    } label: {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(swatch.swiftUIColor)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.primary.opacity(0.25), lineWidth: 1))
                            .frame(width: 21, height: 18)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Layers

    private var layersContent: some View {
        VStack(spacing: 8) {
            if let active = session.activeLayer {
                HStack(spacing: 6) {
                    Picker(
                        "Blend",
                        selection: Binding(
                            get: { active.blendMode },
                            set: { session.setLayerBlendMode(id: active.id, blendMode: $0) }
                        )
                    ) {
                        ForEach(PaintDropCore.BlendMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }

                HStack(spacing: 6) {
                    Text("Opacity")
                        .font(.system(size: 11))
                    Slider(
                        value: Binding(
                            get: { Double(active.opacity) },
                            set: { session.setLayerOpacity(id: active.id, opacity: Float($0)) }
                        ),
                        in: 0...1
                    )
                    Text("\(Int(round(active.opacity * 100)))%")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .frame(width: 34, alignment: .trailing)
                }
            }

            // Display layers top-to-bottom (reversed from bottom-to-top compositing order)
            VStack(spacing: 2) {
                ForEach(Array(session.document.layers.nodes.reversed()), id: \.id) { node in
                    layerRow(node)
                }
            }

            HStack(spacing: 6) {
                Button { session.addNewLayer() } label: { Image(systemName: "plus") }
                    .help("New Layer")
                    .accessibilityLabel("New Layer")
                Button { session.duplicateActiveLayer() } label: { Image(systemName: "plus.square.on.square") }
                    .help("Duplicate Layer")
                    .accessibilityLabel("Duplicate Layer")
                Button { session.moveLayer(id: session.activeLayerID, direction: 1) } label: { Image(systemName: "arrow.up") }
                    .help("Move Layer Up")
                    .accessibilityLabel("Move Layer Up")
                Button { session.moveLayer(id: session.activeLayerID, direction: -1) } label: { Image(systemName: "arrow.down") }
                    .help("Move Layer Down")
                    .accessibilityLabel("Move Layer Down")
                Spacer()
                Button { session.removeLayer(id: session.activeLayerID) } label: { Image(systemName: "trash") }
                    .disabled(session.document.layers.count <= 1)
                    .help("Delete Layer")
                    .accessibilityLabel("Delete Layer")
            }
            .buttonStyle(.borderless)
        }
    }

    private func layerRow(_ node: LayerNode) -> some View {
        let isSelected = node.id == session.activeLayerID
        return HStack(spacing: 6) {
            Button {
                session.setLayerVisible(id: node.id, visible: !node.visible)
            } label: {
                Image(systemName: node.visible ? "eye" : "eye.slash")
                    .font(.system(size: 11))
                    .foregroundStyle(node.visible ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(node.visible ? "Hide \(node.name)" : "Show \(node.name)")

            Text(node.name)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)

            Spacer()

            Text("\(Int(round(node.opacity * 100)))%")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            session.activeLayerID = node.id
        }
    }

    // MARK: History

    private var historyContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("Undo") { session.undo() }
                    .disabled(!session.history.canUndo)
                Button("Redo") { session.redo() }
                    .disabled(!session.history.canRedo)
                Spacer()
                Text("\(session.history.undoCount) steps")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11))

            if session.history.undoEntries.isEmpty {
                Text("No edits yet")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(session.history.undoEntries.suffix(8).enumerated()), id: \.offset) { _, cmd in
                        HStack {
                            Text(cmd.name)
                                .font(.system(size: 11))
                                .lineLimit(1)
                            Spacer()
                            originBadge(cmd.origin)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func originBadge(_ origin: Origin) -> some View {
        switch origin {
        case .user:
            EmptyView()
        case .script:
            Text("Script")
                .font(.system(size: 9, weight: .semibold))
                .padding(.horizontal, 4)
                .background(Capsule().fill(Color.orange.opacity(0.2)))
        case .ai:
            Text("AI")
                .font(.system(size: 9, weight: .semibold))
                .padding(.horizontal, 4)
                .background(Capsule().fill(Color.purple.opacity(0.2)))
        }
    }

    // MARK: Navigator

    private var navigatorContent: some View {
        VStack(spacing: 6) {
            if let img = session.navigatorImage {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 110)
                    .background(Color.black.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            HStack(spacing: 6) {
                Slider(
                    value: Binding(
                        get: { Double(hud.zoomPercent) / 100.0 },
                        set: { onZoomChanged(Float($0)) }
                    ),
                    in: 0.1...4.0
                )
                Text("\(hud.zoomPercent)%")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .frame(width: 42, alignment: .trailing)
            }

            HStack {
                Button("Fit", action: onZoomFit)
                Button("100%", action: onZoomActual)
                Spacer()
                DragOutPNGButton(session: session)
                    .frame(width: 82, height: 20)
            }
            .font(.system(size: 11))
        }
    }
}

private extension View {
    func paletteCard() -> some View {
        self
            .font(.system(size: 12, weight: .semibold))
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

// MARK: - Bottom Status Bar

struct StatusBarView: View {
    @ObservedObject var session: DocumentSession
    @ObservedObject var hud: CursorHUDState

    var body: some View {
        HStack(spacing: 14) {
            if let pt = hud.cursorDocPoint {
                Text("X: \(Int(pt.x))  Y: \(Int(pt.y))")
                    .monospacedDigit()
                    .frame(width: 115, alignment: .leading)
            } else {
                Text("X: —  Y: —")
                    .foregroundStyle(.secondary)
                    .frame(width: 115, alignment: .leading)
            }

            Divider().frame(height: 12)

            Text("\(hud.zoomPercent)%")
                .monospacedDigit()
                .frame(width: 48, alignment: .leading)

            Divider().frame(height: 12)

            Text("\(session.document.size.width) × \(session.document.size.height) px")
                .monospacedDigit()

            Divider().frame(height: 12)

            Text("RGBA 16F · \(session.document.colorSpace.rawValue)")
                .foregroundStyle(.secondary)

            Spacer()

            DragOutPNGButton(session: session)
                .frame(width: 82, height: 18)

            Divider().frame(height: 12)

            Text(session.activeTool.hint)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(.windowBackground)
    }
}

// MARK: - Drag-Out PNG File Promise Handle

struct DragOutPNGButton: NSViewRepresentable {
    let session: DocumentSession

    func makeNSView(context: Context) -> DragOutSourceNSView {
        DragOutSourceNSView(session: session)
    }

    func updateNSView(_ nsView: DragOutSourceNSView, context: Context) {
        nsView.session = session
    }
}

@MainActor
final class DragOutSourceNSView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var session: DocumentSession

    init(session: DocumentSession) {
        self.session = session
        super.init(frame: .zero)
        toolTip = "Drag onto Desktop, Finder, or another app to export PNG"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ]
        let label = "↗ Drag PNG" as NSString
        let size = label.size(withAttributes: attrs)
        label.draw(
            at: NSPoint(x: (bounds.width - size.width) * 0.5, y: (bounds.height - size.height) * 0.5),
            withAttributes: attrs
        )
    }

    override func mouseDragged(with event: NSEvent) {
        let provider = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: self)
        let item = NSDraggingItem(pasteboardWriter: provider)
        let preview = session.navigatorImage ?? NSImage(size: NSSize(width: 48, height: 48))
        item.setDraggingFrame(NSRect(x: 0, y: 0, width: 48, height: 48), contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        fileNameForType fileType: String
    ) -> String {
        let base: String
        if Thread.isMainThread {
            base = MainActor.assumeIsolated {
                session.fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
            }
        } else {
            base = DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    session.fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
                }
            }
        }
        return "\(base).png"
    }

    nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let data: Data?
        if Thread.isMainThread {
            data = MainActor.assumeIsolated { session.renderDragOutPNGData() }
        } else {
            data = DispatchQueue.main.sync {
                MainActor.assumeIsolated { session.renderDragOutPNGData() }
            }
        }

        if let data {
            do {
                try data.write(to: url, options: .atomic)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        } else {
            completionHandler(
                NSError(
                    domain: "PaintDropPro",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Failed to render PNG"]
                )
            )
        }
    }
}

// MARK: - Interactive PSP-Style Rainbow Colour Wheel (Hue Ring + SV Square)

struct PSPColorWheelView: View {
    @Binding var color: ColorRGBA
    @State private var hue: Double = 0.6
    @State private var saturation: Double = 0.85
    @State private var brightness: Double = 0.85
    @State private var dragTarget: DragTarget?

    private enum DragTarget {
        case ring
        case square
    }

    private let ringThickness: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: size * 0.5, y: size * 0.5)
            let outerRadius = size * 0.5
            let innerRadius = outerRadius - ringThickness
            let squareSide = floor(innerRadius * sqrt(2.0) - 8)
            let squareOrigin = CGPoint(
                x: center.x - squareSide * 0.5,
                y: center.y - squareSide * 0.5
            )

            ZStack {
                // Rainbow Hue Ring
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                Color(hue: 0.0, saturation: 1, brightness: 1),
                                Color(hue: 1.0 / 6.0, saturation: 1, brightness: 1),
                                Color(hue: 2.0 / 6.0, saturation: 1, brightness: 1),
                                Color(hue: 3.0 / 6.0, saturation: 1, brightness: 1),
                                Color(hue: 4.0 / 6.0, saturation: 1, brightness: 1),
                                Color(hue: 5.0 / 6.0, saturation: 1, brightness: 1),
                                Color(hue: 1.0, saturation: 1, brightness: 1),
                            ]),
                            center: .center
                        ),
                        lineWidth: ringThickness
                    )
                    .frame(width: size, height: size)

                // Hue puck on ring
                let hueAngle = hue * 2.0 * .pi
                let midRadius = outerRadius - ringThickness * 0.5
                Circle()
                    .stroke(Color.white, lineWidth: 2)
                    .background(Circle().fill(Color(hue: hue, saturation: 1, brightness: 1)))
                    .shadow(radius: 1.5)
                    .frame(width: 13, height: 13)
                    .position(
                        x: center.x + CGFloat(cos(hueAngle)) * midRadius,
                        y: center.y + CGFloat(sin(hueAngle)) * midRadius
                    )

                // Inner Saturation/Brightness Square
                ZStack {
                    LinearGradient(
                        colors: [.white, Color(hue: hue, saturation: 1, brightness: 1)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    LinearGradient(
                        colors: [.clear, .black],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(width: squareSide, height: squareSide)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color.primary.opacity(0.25), lineWidth: 1)
                )

                // SV puck
                Circle()
                    .stroke(Color.white, lineWidth: 2)
                    .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 0.75))
                    .frame(width: 11, height: 11)
                    .position(
                        x: squareOrigin.x + CGFloat(saturation) * squareSide,
                        y: squareOrigin.y + CGFloat(1.0 - brightness) * squareSide
                    )
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let loc = value.location
                        if dragTarget == nil {
                            let dx = loc.x - center.x
                            let dy = loc.y - center.y
                            let dist = sqrt(dx * dx + dy * dy)
                            dragTarget = dist >= innerRadius - 2 ? .ring : .square
                        }
                        if dragTarget == .ring {
                            var angle = atan2(loc.y - center.y, loc.x - center.x)
                            if angle < 0 { angle += 2.0 * .pi }
                            hue = Double(angle / (2.0 * .pi))
                            pushHSBToColor()
                        } else {
                            let s = (loc.x - squareOrigin.x) / max(1, squareSide)
                            let b = 1.0 - (loc.y - squareOrigin.y) / max(1, squareSide)
                            saturation = max(0, min(1, Double(s)))
                            brightness = max(0, min(1, Double(b)))
                            pushHSBToColor()
                        }
                    }
                    .onEnded { _ in
                        dragTarget = nil
                    }
            )
            .onAppear { syncFromColor(color) }
            .onChange(of: color) { _, newColor in
                if dragTarget == nil {
                    syncFromColor(newColor)
                }
            }
        }
    }

    private func pushHSBToColor() {
        let ns = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: CGFloat(color.a))
            .usingColorSpace(.sRGB) ?? .black
        color = ColorRGBA(
            r: Float(ns.redComponent),
            g: Float(ns.greenComponent),
            b: Float(ns.blueComponent),
            a: color.a
        )
    }

    private func syncFromColor(_ c: ColorRGBA) {
        let ns = NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        ns.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s > 0.001 && b > 0.001 {
            hue = Double(h)
        }
        saturation = Double(s)
        brightness = Double(b)
    }
}

private extension ColorRGBA {
    var hexString: String {
        let ri = max(0, min(255, Int(round(r * 255))))
        let gi = max(0, min(255, Int(round(g * 255))))
        let bi = max(0, min(255, Int(round(b * 255))))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }
}
