import Foundation
import Metal
import PaintDropCore
import simd

/// GPU instanced-quad brush engine that stamps round dabs into sparse rgba16Float tiles.
public final class BrushEngine: @unchecked Sendable {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    private let dabPipeline: MTLRenderPipelineState
    private let erasePipeline: MTLRenderPipelineState

    public struct StrokeSample: Sendable {
        public var point: SIMD2<Float>
        public var pressure: Float
        public var tilt: SIMD2<Float>

        public init(
            point: SIMD2<Float>,
            pressure: Float = 1.0,
            tilt: SIMD2<Float> = .zero
        ) {
            self.point = point
            self.pressure = max(0.05, min(1.0, pressure))
            self.tilt = tilt
        }
    }

    private struct DabSpec {
        var point: SIMD2<Float>
        var sizeScale: Float
        var opacityScale: Float
    }

    private struct DabInstance {
        var centerDoc: SIMD2<Float>
        var radius: Float
        var hardness: Float
        var colorPremult: SIMD4<Float>
    }

    private struct TileOriginUniform {
        var tileOriginDoc: SIMD2<Float>
        var tileSize: Float
        var _pad: Float = 0
    }

    public final class StrokeSession {
        public let layerID: UUID
        public let settings: BrushSettings
        public let origin: Origin

        fileprivate var lastPoint: SIMD2<Float>?
        fileprivate var lastPressure: Float = 1.0
        fileprivate var smoothedPoint: SIMD2<Float>?
        fileprivate var residualDistance: Float = 0
        fileprivate var recordedDabs: [CommandRecord.BrushDabRecord] = []
        fileprivate var beforeTiles: [TileCoord: TileID?] = [:]
        fileprivate var afterTiles: [TileCoord: TileID] = [:]

        fileprivate init(layerID: UUID, settings: BrushSettings, origin: Origin) {
            self.layerID = layerID
            self.settings = settings
            self.origin = origin
        }
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct DabInstance {
        float2 centerDoc;
        float radius;
        float hardness;
        float4 colorPremult;
    };

    struct TileOriginUniform {
        float2 tileOriginDoc;
        float tileSize;
        float _pad;
    };

    struct DabVertexOut {
        float4 position [[position]];
        float2 localNorm;     // -1 .. +1 inside dab quad
        float hardness;
        float4 colorPremult;
    };

    constant float2 kUnitQuad[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };

    vertex DabVertexOut brushDabVertex(
        uint vid [[vertex_id]],
        uint iid [[instance_id]],
        constant DabInstance* dabs [[buffer(0)]],
        constant TileOriginUniform& tile [[buffer(1)]]
    ) {
        DabInstance dab = dabs[iid];
        float2 corner = kUnitQuad[vid];
        float2 docPos = dab.centerDoc + corner * dab.radius;
        float2 tilePos = docPos - tile.tileOriginDoc;
        float2 ndc = (tilePos / tile.tileSize) * 2.0 - 1.0;
        ndc.y = -ndc.y;

        DabVertexOut out;
        out.position = float4(ndc, 0.0, 1.0);
        out.localNorm = corner;
        out.hardness = dab.hardness;
        out.colorPremult = dab.colorPremult;
        return out;
    }

    fragment float4 brushDabFragment(DabVertexOut in [[stage_in]]) {
        float dist = length(in.localNorm);
        if (dist >= 1.0) {
            discard_fragment();
        }
        float h = clamp(in.hardness, 0.0, 0.999);
        float falloff = 1.0 - smoothstep(h, 1.0, dist);
        return in.colorPremult * falloff;
    }
    """

    public init(device: MTLDevice, commandQueue: MTLCommandQueue) throws {
        self.device = device
        self.commandQueue = commandQueue

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.shaderSource, options: nil)
        } catch {
            throw MetalRenderError.shaderLibraryFailed(String(describing: error))
        }

        guard let vert = library.makeFunction(name: "brushDabVertex"),
              let frag = library.makeFunction(name: "brushDabFragment") else {
            throw MetalRenderError.shaderLibraryFailed("Missing brush shader functions")
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vert
        desc.fragmentFunction = frag
        let att = desc.colorAttachments[0]!
        att.pixelFormat = .rgba16Float
        att.isBlendingEnabled = true
        att.sourceRGBBlendFactor = .one
        att.destinationRGBBlendFactor = .oneMinusSourceAlpha
        att.sourceAlphaBlendFactor = .one
        att.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        self.dabPipeline = try device.makeRenderPipelineState(descriptor: desc)

        let eraseDesc = MTLRenderPipelineDescriptor()
        eraseDesc.vertexFunction = vert
        eraseDesc.fragmentFunction = frag
        let eraseAtt = eraseDesc.colorAttachments[0]!
        eraseAtt.pixelFormat = .rgba16Float
        eraseAtt.isBlendingEnabled = true
        // Destination-out: dst * (1 - src.a) cleanly erases premultiplied RGBA
        eraseAtt.sourceRGBBlendFactor = .zero
        eraseAtt.destinationRGBBlendFactor = .oneMinusSourceAlpha
        eraseAtt.sourceAlphaBlendFactor = .zero
        eraseAtt.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        self.erasePipeline = try device.makeRenderPipelineState(descriptor: eraseDesc)
    }

    public func beginStroke(
        at docPoint: SIMD2<Float>,
        layerID: UUID,
        settings: BrushSettings,
        document: inout Document,
        pool: TileTexturePool,
        origin: Origin = .user,
        waitForGPU: Bool = false
    ) throws -> (session: StrokeSession, dirtyCoords: [TileCoord]) {
        try beginStroke(
            at: StrokeSample(point: docPoint),
            layerID: layerID,
            settings: settings,
            document: &document,
            pool: pool,
            origin: origin,
            waitForGPU: waitForGPU
        )
    }

    public func beginStroke(
        at sample: StrokeSample,
        layerID: UUID,
        settings: BrushSettings,
        document: inout Document,
        pool: TileTexturePool,
        origin: Origin = .user,
        waitForGPU: Bool = false
    ) throws -> (session: StrokeSession, dirtyCoords: [TileCoord]) {
        let session = StrokeSession(layerID: layerID, settings: settings, origin: origin)
        session.lastPoint = sample.point
        session.lastPressure = sample.pressure
        session.smoothedPoint = sample.point
        let dab = makeDabSpec(point: sample.point, pressure: sample.pressure, tilt: sample.tilt, settings: settings)
        let dirty = try stampDabs(
            [dab],
            session: session,
            document: &document,
            pool: pool,
            waitForGPU: waitForGPU
        )
        return (session, dirty)
    }

    public func continueStroke(
        session: StrokeSession,
        to docPoint: SIMD2<Float>,
        document: inout Document,
        pool: TileTexturePool,
        commandBuffer: MTLCommandBuffer? = nil,
        waitForGPU: Bool = false
    ) throws -> [TileCoord] {
        try continueStroke(
            session: session,
            samples: [StrokeSample(point: docPoint)],
            document: &document,
            pool: pool,
            commandBuffer: commandBuffer,
            waitForGPU: waitForGPU
        )
    }

    public func continueStroke(
        session: StrokeSession,
        points rawPoints: [SIMD2<Float>],
        document: inout Document,
        pool: TileTexturePool,
        commandBuffer: MTLCommandBuffer? = nil,
        waitForGPU: Bool = false
    ) throws -> [TileCoord] {
        try continueStroke(
            session: session,
            samples: rawPoints.map { StrokeSample(point: $0) },
            document: &document,
            pool: pool,
            commandBuffer: commandBuffer,
            waitForGPU: waitForGPU
        )
    }

    /// Batches multiple pointer samples into one GPU pass with smoothing and pressure/tilt dynamics.
    public func continueStroke(
        session: StrokeSession,
        samples rawSamples: [StrokeSample],
        document: inout Document,
        pool: TileTexturePool,
        commandBuffer: MTLCommandBuffer? = nil,
        waitForGPU: Bool = false
    ) throws -> [TileCoord] {
        guard !rawSamples.isEmpty else { return [] }
        let baseStep = max(1.0, session.settings.diameter * session.settings.spacing)
        let alphaSmooth = 1.0 - max(0, min(0.85, session.settings.smoothing * 0.85))
        var dabsToStamp: [DabSpec] = []
        dabsToStamp.reserveCapacity(rawSamples.count * 4)

        for sample in rawSamples {
            let filteredPoint: SIMD2<Float>
            if let prevSmooth = session.smoothedPoint, session.settings.smoothing > 0.001 {
                filteredPoint = prevSmooth + (sample.point - prevSmooth) * alphaSmooth
            } else {
                filteredPoint = sample.point
            }
            session.smoothedPoint = filteredPoint

            guard let prev = session.lastPoint else {
                session.lastPoint = filteredPoint
                session.lastPressure = sample.pressure
                dabsToStamp.append(
                    makeDabSpec(point: filteredPoint, pressure: sample.pressure, tilt: sample.tilt, settings: session.settings)
                )
                continue
            }

            let delta = filteredPoint - prev
            let dist = length(delta)
            guard dist > 0.0001 else { continue }

            let dir = delta / dist
            let prevP = session.lastPressure
            var traveled = baseStep - session.residualDistance
            while traveled <= dist {
                let t = traveled / dist
                let interpP = prevP + (sample.pressure - prevP) * t
                dabsToStamp.append(
                    makeDabSpec(
                        point: prev + dir * traveled,
                        pressure: interpP,
                        tilt: sample.tilt,
                        settings: session.settings
                    )
                )
                traveled += baseStep
            }
            session.residualDistance = dist - (traveled - baseStep)
            session.lastPoint = filteredPoint
            session.lastPressure = sample.pressure
        }

        guard !dabsToStamp.isEmpty else { return [] }
        return try stampDabs(
            dabsToStamp,
            session: session,
            document: &document,
            pool: pool,
            externalCommandBuffer: commandBuffer,
            waitForGPU: waitForGPU
        )
    }

    public func endStroke(session: StrokeSession) -> StrokeCommand {
        StrokeCommand(
            layerID: session.layerID,
            settings: session.settings,
            dabs: session.recordedDabs,
            beforeTiles: session.beforeTiles,
            afterTiles: session.afterTiles,
            origin: session.origin
        )
    }

    // MARK: - Private

    private func makeDabSpec(
        point: SIMD2<Float>,
        pressure: Float,
        tilt: SIMD2<Float>,
        settings: BrushSettings
    ) -> DabSpec {
        let p = max(0.05, min(1.0, pressure))
        let tiltMag = min(1.0, length(tilt))
        let tiltScale: Float = 1.0 + tiltMag * 0.2
        let sizeScale = settings.pressureAffectsSize ? ((0.2 + 0.8 * p) * tiltScale) : 1.0
        let opacityScale = settings.pressureAffectsOpacity ? (0.15 + 0.85 * p) : 1.0
        return DabSpec(point: point, sizeScale: sizeScale, opacityScale: opacityScale)
    }

    private func stampDabs(
        _ dabs: [DabSpec],
        session: StrokeSession,
        document: inout Document,
        pool: TileTexturePool,
        externalCommandBuffer: MTLCommandBuffer? = nil,
        waitForGPU: Bool
    ) throws -> [TileCoord] {
        guard !dabs.isEmpty else { return [] }

        let baseRadius = max(0.5, session.settings.diameter * 0.5)
        let ts = Float(TileConstants.tileSize)
        let maxCol = document.size.tileColumns - 1
        let maxRow = document.size.tileRows - 1

        // Map each affected tile coordinate to the dabs overlapping it
        var dabsByTile: [TileCoord: [DabInstance]] = [:]
        let baseAlpha = session.settings.isEraser
            ? max(0, min(1, session.settings.opacity))
            : max(0, min(1, session.settings.color.a * session.settings.opacity))

        for dab in dabs {
            let pt = dab.point
            let radius = max(0.5, baseRadius * dab.sizeScale)
            let effectiveAlpha = max(0, min(1, baseAlpha * dab.opacityScale))
            let colorPremult = SIMD4<Float>(
                session.settings.color.r * effectiveAlpha,
                session.settings.color.g * effectiveAlpha,
                session.settings.color.b * effectiveAlpha,
                effectiveAlpha
            )

            session.recordedDabs.append(
                CommandRecord.BrushDabRecord(x: pt.x, y: pt.y, scale: dab.sizeScale, opacity: dab.opacityScale)
            )
            let minX = max(0, Int(floor((pt.x - radius) / ts)))
            let maxX = min(maxCol, Int(floor((pt.x + radius) / ts)))
            let minY = max(0, Int(floor((pt.y - radius) / ts)))
            let maxY = min(maxRow, Int(floor((pt.y + radius) / ts)))
            guard minX <= maxX && minY <= maxY else { continue }

            let instance = DabInstance(
                centerDoc: pt,
                radius: radius,
                hardness: session.settings.hardness,
                colorPremult: colorPremult
            )
            for ty in minY...maxY {
                for tx in minX...maxX {
                    dabsByTile[TileCoord(x: tx, y: ty), default: []].append(instance)
                }
            }
        }

        guard !dabsByTile.isEmpty else { return [] }

        // Ensure writable copy-on-write tiles exist in the target layer
        var targetTextures: [(TileCoord, MTLTexture, [DabInstance])] = []
        targetTextures.reserveCapacity(dabsByTile.count)

        try document.layers.updateLayer(id: session.layerID) { layer in
            guard case .raster(var tileStore) = layer.kind else { return }
            for (coord, instances) in dabsByTile {
                let writableID: TileID
                if let alreadyCloned = session.afterTiles[coord] {
                    writableID = alreadyCloned
                } else if let existingID = tileStore[coord] {
                    // First touch of an existing tile: save original in beforeTiles, clone for editing
                    session.beforeTiles[coord] = existingID
                    let clonedID = pool.cloneTile(existingID) ?? pool.allocateEmptyTile()
                    session.afterTiles[coord] = clonedID
                    tileStore[coord] = clonedID
                    writableID = clonedID
                } else if session.settings.isEraser {
                    // Erasing an unallocated (already transparent) tile is a no-op
                    continue
                } else {
                    // First touch of an unallocated tile: record nil in beforeTiles, allocate empty
                    session.beforeTiles[coord] = nil as TileID?
                    let newID = pool.allocateEmptyTile()
                    session.afterTiles[coord] = newID
                    tileStore[coord] = newID
                    writableID = newID
                }

                if let tex = pool.texture(for: writableID) {
                    targetTextures.append((coord, tex, instances))
                }
            }
            layer.kind = .raster(tileStore)
        }

        let ownsCommandBuffer = (externalCommandBuffer == nil)
        guard let cmdBuf = externalCommandBuffer ?? commandQueue.makeCommandBuffer() else { return [] }

        let activePipeline = session.settings.isEraser ? erasePipeline : dabPipeline

        for (coord, tex, instances) in targetTextures {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = tex
            pass.colorAttachments[0].loadAction = .load
            pass.colorAttachments[0].storeAction = .store

            guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: pass) else { continue }
            enc.setRenderPipelineState(activePipeline)

            var tileUniform = TileOriginUniform(
                tileOriginDoc: SIMD2<Float>(Float(coord.x) * ts, Float(coord.y) * ts),
                tileSize: ts
            )
            instances.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                enc.setVertexBytes(base, length: rawBuf.count, index: 0)
            }
            enc.setVertexBytes(&tileUniform, length: MemoryLayout<TileOriginUniform>.stride, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: instances.count)
            enc.endEncoding()
        }

        if ownsCommandBuffer {
            cmdBuf.commit()
            if waitForGPU {
                cmdBuf.waitUntilCompleted()
            }
        }

        return Array(dabsByTile.keys)
    }
}
