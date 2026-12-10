import Darwin
import Foundation
import Metal
import PaintDropCore
import PaintDropRender
import simd

func sysctlString(_ name: String) -> String {
    var size: Int = 0
    sysctlbyname(name, nil, &size, nil, 0)
    guard size > 0 else { return "unknown" }
    var buf = [UInt8](repeating: 0, count: size)
    sysctlbyname(name, &buf, &size, nil, 0)
    if let nul = buf.firstIndex(of: 0) {
        return String(decoding: buf[..<nul], as: UTF8.self)
    }
    return String(decoding: buf, as: UTF8.self)
}

func physicalMemoryFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return -1 }
    return Double(info.phys_footprint) / (1024.0 * 1024.0)
}

func percentile(_ sorted: [Double], _ p: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let idx = min(sorted.count - 1, max(0, Int(ceil(p * Double(sorted.count))) - 1))
    return sorted[idx]
}

func formatMs(_ v: Double) -> String {
    String(format: "%.2f ms", v)
}

func runBenchmarks() throws {
    guard let device = MTLCreateSystemDefaultDevice() else {
        fatalError("No Metal device available")
    }

    let cpuBrand = sysctlString("machdep.cpu.brand_string")
    let arch: String
    #if arch(x86_64)
    arch = "x86_64"
    #elseif arch(arm64)
    arch = "arm64"
    #else
    arch = "unknown"
    #endif
    let ramGB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
    let osVersion = ProcessInfo.processInfo.operatingSystemVersionString

    print("PaintDrop Pro M0 Benchmark Harness")
    print("CPU: \(cpuBrand) (\(arch))")
    print("GPU: \(device.name) (unifiedMemory=\(device.hasUnifiedMemory), maxWorkingSet=\(device.recommendedMaxWorkingSetSize / (1024 * 1024)) MB)")
    print("RAM: \(String(format: "%.1f", ramGB)) GB | OS: \(osVersion)")
    print("")

    // Set up 3840x2160 test document with 3 full-canvas layers (normal, multiply, overlay)
    let pool = try TileTexturePool(device: device)
    let compositor = try TileCompositor(device: device, commandQueue: pool.commandQueue, colorPixelFormat: .bgra8Unorm)
    let brush = try BrushEngine(device: device, commandQueue: pool.commandQueue)
    let history = History()

    let size = PixelSize(width: 3840, height: 2160)
    let layer1 = Layer(
        name: "Base",
        opacity: 1.0,
        blendMode: .normal,
        kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 0.92, g: 0.90, b: 0.86, a: 1.0)))
    )
    let layer2 = Layer(
        name: "Multiply Mid",
        opacity: 0.6,
        blendMode: .multiply,
        kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 0.30, g: 0.55, b: 0.85, a: 1.0)))
    )
    let layer3 = Layer(
        name: "Overlay Top",
        opacity: 0.8,
        blendMode: .overlay,
        kind: .raster(pool.makeLayerTileStore(size: size, fillColor: ColorRGBA(r: 0.75, g: 0.40, b: 0.35, a: 1.0)))
    )
    var doc = Document(
        size: size,
        layers: LayerTree(nodes: [.layer(layer1), .layer(layer2), .layer(layer3)])
    )

    // Offscreen Retina drawable (2560x1600)
    let rtDesc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm,
        width: 2560,
        height: 1600,
        mipmapped: false
    )
    rtDesc.usage = [.renderTarget, .shaderRead]
    rtDesc.storageMode = .private
    guard let renderTarget = device.makeTexture(descriptor: rtDesc) else {
        fatalError("Failed to create offscreen render target")
    }

    func makeRenderPass() -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = renderTarget
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.16, green: 0.16, blue: 0.17, alpha: 1.0)
        pass.colorAttachments[0].storeAction = .store
        return pass
    }

    var viewport = ViewportTransform(
        documentSize: size,
        viewportSize: SIMD2<Float>(2560, 1600)
    )
    viewport.fitToViewport(padding: 48)

    // Cold full-canvas composite warmup
    let coldStart = CFAbsoluteTimeGetCurrent()
    compositor.compositeAllTiles(for: doc, pool: pool)
    let coldCompositeMs = (CFAbsoluteTimeGetCurrent() - coldStart) * 1000.0

    // Measure memory right after 3 full 4K layers + flattened tile cache are live
    let memFootprintMB = physicalMemoryFootprintMB()
    let tilePoolMB = Double(pool.totalTextureMemoryBytes) / (1024.0 * 1024.0)
    let cacheMB = Double(compositor.cachedTileCount * TileConstants.bytesPerTile) / (1024.0 * 1024.0)

    // Gate 1: Pan & Zoom (180 frames at 2560x1600)
    var panZoomFrameTimes: [Double] = []
    panZoomFrameTimes.reserveCapacity(180)
    for i in 0..<180 {
        let t = Float(i) / 180.0
        viewport.zoom = 0.5 + 1.5 * (0.5 + 0.5 * sin(t * Float.pi * 4.0))
        viewport.pan = SIMD2<Float>(
            -400.0 * cos(t * Float.pi * 2.0),
            -250.0 * sin(t * Float.pi * 2.0)
        )
        let frameStart = CFAbsoluteTimeGetCurrent()
        if let cmdBuf = pool.commandQueue.makeCommandBuffer() {
            compositor.render(
                document: doc,
                pool: pool,
                viewport: viewport,
                renderPassDescriptor: makeRenderPass(),
                commandBuffer: cmdBuf
            )
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - frameStart) * 1000.0
        panZoomFrameTimes.append(elapsedMs)
    }
    let sortedPanZoom = panZoomFrameTimes.sorted()
    let panZoomP50 = percentile(sortedPanZoom, 0.50)
    let panZoomP95 = percentile(sortedPanZoom, 0.95)
    let panZoomPass = panZoomP95 < 16.7

    // Gate 2: Brush stroke dab + frame latency (60 steps across 4K canvas)
    viewport.setActualPixels()
    let brushSettings = BrushSettings(
        diameter: 48,
        hardness: 0.75,
        spacing: 0.25,
        color: ColorRGBA(r: 0.95, g: 0.2, b: 0.1, a: 1.0),
        opacity: 0.9
    )
    var brushFrameTimes: [Double] = []
    brushFrameTimes.reserveCapacity(60)

    let (session, initDirty) = try brush.beginStroke(
        at: SIMD2<Float>(400, 400),
        layerID: layer3.id,
        settings: brushSettings,
        document: &doc,
        pool: pool,
        waitForGPU: false
    )
    compositor.invalidate(coords: initDirty)

    for i in 1...60 {
        let pt = SIMD2<Float>(400.0 + Float(i) * 32.0, 400.0 + sin(Float(i) * 0.25) * 180.0)
        let frameStart = CFAbsoluteTimeGetCurrent()
        let dirty = try brush.continueStroke(
            session: session,
            to: pt,
            document: &doc,
            pool: pool,
            waitForGPU: false
        )
        compositor.invalidate(coords: dirty)
        if let cmdBuf = pool.commandQueue.makeCommandBuffer() {
            compositor.render(
                document: doc,
                pool: pool,
                viewport: viewport,
                renderPassDescriptor: makeRenderPass(),
                commandBuffer: cmdBuf
            )
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - frameStart) * 1000.0
        brushFrameTimes.append(elapsedMs)
    }
    let strokeCmd = brush.endStroke(session: session)
    history.recordApplied(strokeCmd, store: pool)

    let sortedBrush = brushFrameTimes.sorted()
    let brushP50 = percentile(sortedBrush, 0.50)
    let brushP95 = percentile(sortedBrush, 0.95)
    let brushPass = brushP95 < 16.0

    // Gate 3: Undo & Redo latency (including dirty tile recomposite & frame render)
    var undoTimes: [Double] = []
    var redoTimes: [Double] = []
    for _ in 0..<10 {
        let uStart = CFAbsoluteTimeGetCurrent()
        try history.undo(on: &doc, store: pool)
        compositor.invalidate(coords: strokeCmd.touchedCoords)
        if let cmdBuf = pool.commandQueue.makeCommandBuffer() {
            compositor.render(
                document: doc,
                pool: pool,
                viewport: viewport,
                renderPassDescriptor: makeRenderPass(),
                commandBuffer: cmdBuf
            )
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
        }
        undoTimes.append((CFAbsoluteTimeGetCurrent() - uStart) * 1000.0)

        let rStart = CFAbsoluteTimeGetCurrent()
        try history.redo(on: &doc, store: pool)
        compositor.invalidate(coords: strokeCmd.touchedCoords)
        if let cmdBuf = pool.commandQueue.makeCommandBuffer() {
            compositor.render(
                document: doc,
                pool: pool,
                viewport: viewport,
                renderPassDescriptor: makeRenderPass(),
                commandBuffer: cmdBuf
            )
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
        }
        redoTimes.append((CFAbsoluteTimeGetCurrent() - rStart) * 1000.0)
    }
    let undoP95 = percentile(undoTimes.sorted(), 0.95)
    let redoP95 = percentile(redoTimes.sorted(), 0.95)
    let undoRedoPass = max(undoP95, redoP95) < 50.0

    // Gate 4: Memory (< 600 MB)
    let memPass = memFootprintMB < 600.0

    // Gate 5: .pdrop save and reopen (< 3 s total)
    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("bench-4k-\(UUID().uuidString).pdrop")
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let saveStart = CFAbsoluteTimeGetCurrent()
    try PdropDocumentCodec.save(document: doc, store: pool, to: tempURL)
    let saveSec = CFAbsoluteTimeGetCurrent() - saveStart

    let fileSizeMB = Double((try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?.intValue ?? 0) / (1024.0 * 1024.0)

    let reopenPool = try TileTexturePool(device: device)
    let openStart = CFAbsoluteTimeGetCurrent()
    let reopened = try PdropDocumentCodec.open(from: tempURL, store: reopenPool)
    let openSec = CFAbsoluteTimeGetCurrent() - openStart
    let saveOpenTotalSec = saveSec + openSec
    let saveOpenPass = saveOpenTotalSec < 3.0

    // Verify reopened doc has all 3 layers and matching tile counts
    let reopenedTiles = reopened.layers.flattenedVisibleLayers().reduce(0) { $0 + ($1.kind.tileStore?.count ?? 0) }

    let dateStr = ISO8601DateFormatter().string(from: Date())
    let markdown = """
    # Benchmarks (M0 Engine Spike)

    Recorded: \(dateStr)

    ## Machine
    - **CPU:** \(cpuBrand) (`\(arch)`)
    - **GPU:** \(device.name) (unified memory: \(device.hasUnifiedMemory ? "yes" : "no"), recommended max working set: \(device.recommendedMaxWorkingSetSize / (1024 * 1024)) MB)
    - **RAM:** \(String(format: "%.1f", ramGB)) GB
    - **OS:** \(osVersion)

    ## Test Workload
    - Canvas: `3840x2160` (15 x 9 = 135 tiles per full layer, `256x256` `rgba16Float`)
    - Layers: 3 full-canvas layers (`normal`, `multiply`, `overlay` with varying opacity) = 405 layer tiles
    - Viewport render target: `2560x1600` (`bgra8Unorm`, Retina 2x of 1280x800)

    ## M0 Gate Results

    | Gate | Budget | Measured | Status |
    |---|---|---|---|
    | Pan and zoom (180 frames) | p95 < 16.7 ms (60 fps) | p50 \(formatMs(panZoomP50)), p95 \(formatMs(panZoomP95)) | \(panZoomPass ? "PASS" : "MISS") |
    | Brush stroke (60 steps + frame render) | p95 < 16.0 ms | p50 \(formatMs(brushP50)), p95 \(formatMs(brushP95)) | \(brushPass ? "PASS" : "MISS") |
    | Undo / Redo of one stroke (incl. re-render) | < 50.0 ms | undo p95 \(formatMs(undoP95)), redo p95 \(formatMs(redoP95)) | \(undoRedoPass ? "PASS" : "MISS") |
    | Memory (process physical footprint) | < 600 MB | \(String(format: "%.1f", memFootprintMB)) MB (tile pool \(String(format: "%.1f", tilePoolMB)) MB, cache \(String(format: "%.1f", cacheMB)) MB) | \(memPass ? "PASS" : "MISS") |
    | `.pdrop` save + reopen (405 tiles) | < 3.00 s | save \(String(format: "%.2f", saveSec)) s, open \(String(format: "%.2f", openSec)) s, total \(String(format: "%.2f", saveOpenTotalSec)) s (archive \(String(format: "%.2f", fileSizeMB)) MB, \(reopenedTiles) tiles restored) | \(saveOpenPass ? "PASS" : "MISS") |

    ## Extra Diagnostics
    - Cold full-canvas 3-layer composite (all 135 tiles): \(formatMs(coldCompositeMs))
    - Command to reproduce: `swift run -c release bench`
    """

    print(markdown)

    let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("docs/BENCHMARKS.md")
    try markdown.write(to: outputURL, atomically: true, encoding: .utf8)
    print("\nWrote \(outputURL.path)")
}

try runBenchmarks()
