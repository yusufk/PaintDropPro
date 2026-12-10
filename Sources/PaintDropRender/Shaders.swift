import Foundation

enum PaintDropShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct CompositeUniforms {
        float opacity;
        uint blendMode; // 0 = normal, 1 = multiply, 2 = screen, 3 = overlay
        uint2 _pad;
    };

    struct TileQuadUniforms {
        float2 tileOriginDoc;   // Top-left of tile in document pixels
        float2 tileSizeDoc;     // Clipped width/height of tile in document pixels (<= 256)
        float2 uvMax;           // tileSizeDoc / 256.0
        float2 pan;             // Viewport offset in backing pixels
        float2 viewportSize;    // Drawable size in backing pixels
        float zoom;             // Document pixels -> backing pixels scale
        float _pad;
    };

    struct CheckerUniforms {
        float2 docSize;
        float2 pan;
        float2 viewportSize;
        float zoom;
        float checkerSize;
    };

    // Unpremultiply safely
    inline float3 unpremult(float4 c) {
        return c.a > 1e-5 ? (c.rgb / c.a) : float3(0.0);
    }

    inline float3 blendChannel(float3 dst, float3 src, uint mode) {
        switch (mode) {
            case 1: // multiply
                return dst * src;
            case 2: // screen
                return 1.0 - (1.0 - dst) * (1.0 - src);
            case 3: // overlay
            {
                float3 low = 2.0 * dst * src;
                float3 high = 1.0 - 2.0 * (1.0 - dst) * (1.0 - src);
                return select(high, low, dst < 0.5);
            }
            case 4: // darken
                return min(dst, src);
            case 5: // lighten
                return max(dst, src);
            case 6: // colorDodge
            {
                float3 safe = max(1.0 - src, float3(1e-5));
                return select(min(float3(1.0), dst / safe), float3(0.0), dst <= 0.0);
            }
            case 7: // colorBurn
            {
                float3 safe = max(src, float3(1e-5));
                return select(1.0 - min(float3(1.0), (1.0 - dst) / safe), float3(1.0), dst >= 1.0);
            }
            case 8: // hardLight
            {
                float3 low = 2.0 * dst * src;
                float3 high = 1.0 - 2.0 * (1.0 - dst) * (1.0 - src);
                return select(high, low, src < 0.5);
            }
            case 9: // softLight (W3C formula)
            {
                float3 d = select(sqrt(max(dst, float3(0.0))), ((16.0 * dst - 12.0) * dst + 4.0) * dst, dst <= 0.25);
                float3 low = dst - (1.0 - 2.0 * src) * dst * (1.0 - dst);
                float3 high = dst + (2.0 * src - 1.0) * (d - dst);
                return select(high, low, src <= 0.5);
            }
            case 10: // difference
                return abs(dst - src);
            case 11: // exclusion
                return dst + src - 2.0 * dst * src;
            default: // 0: normal
                return src;
        }
    }

    kernel void clearTileKernel(
        texture2d<float, access::write> outTex [[texture(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
        outTex.write(float4(0.0, 0.0, 0.0, 0.0), gid);
    }

    kernel void compositeLayerKernel(
        texture2d<float, access::read> dstTex [[texture(0)]],
        texture2d<float, access::read> srcTex [[texture(1)]],
        texture2d<float, access::write> outTex [[texture(2)]],
        constant CompositeUniforms& u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;

        float4 dst = dstTex.read(gid);
        float4 src = srcTex.read(gid) * u.opacity;

        // Porter-Duff source-over with blend mode
        float sa = clamp(src.a, 0.0, 1.0);
        float da = clamp(dst.a, 0.0, 1.0);

        if (sa <= 1e-6) {
            outTex.write(dst, gid);
            return;
        }

        float3 sc = unpremult(src);
        float3 dc = unpremult(dst);
        float3 blended = blendChannel(dc, sc, u.blendMode);

        // Standard PDF/SVG compositing equation for premultiplied RGBA:
        // Cout = (1 - da) * src.rgb + (1 - sa) * dst.rgb + sa * da * B(dc, sc)
        float3 outRGB = (1.0 - da) * src.rgb + (1.0 - sa) * dst.rgb + (sa * da) * blended;
        float outA = sa + da * (1.0 - sa);

        outTex.write(float4(outRGB, outA), gid);
    }

    struct QuadVertexOut {
        float4 position [[position]];
        float2 uv;
        float2 docPos;
    };

    // Unit quad triangle strip: (0,0), (1,0), (0,1), (1,1)
    constant float2 kQuadCorners[4] = {
        float2(0.0, 0.0),
        float2(1.0, 0.0),
        float2(0.0, 1.0),
        float2(1.0, 1.0)
    };

    inline float4 docToClip(float2 docPos, float2 pan, float zoom, float2 viewportSize) {
        float2 viewPos = docPos * zoom + pan;
        float2 ndc = (viewPos / viewportSize) * 2.0 - 1.0;
        ndc.y = -ndc.y; // Top-left origin
        return float4(ndc, 0.0, 1.0);
    }

    vertex QuadVertexOut checkerVertex(
        uint vid [[vertex_id]],
        constant CheckerUniforms& u [[buffer(0)]]
    ) {
        float2 corner = kQuadCorners[vid];
        float2 docPos = corner * u.docSize;
        QuadVertexOut out;
        out.position = docToClip(docPos, u.pan, u.zoom, u.viewportSize);
        out.uv = corner;
        out.docPos = docPos;
        return out;
    }

    fragment float4 checkerFragment(
        QuadVertexOut in [[stage_in]],
        constant CheckerUniforms& u [[buffer(0)]]
    ) {
        float2 cell = floor((in.docPos * u.zoom) / max(u.checkerSize, 1.0));
        float parity = fmod(cell.x + cell.y, 2.0);
        float shade = parity < 1.0 ? 0.85 : 0.72;
        return float4(shade, shade, shade, 1.0);
    }

    vertex QuadVertexOut tileVertex(
        uint vid [[vertex_id]],
        constant TileQuadUniforms& u [[buffer(0)]]
    ) {
        float2 corner = kQuadCorners[vid];
        float2 docPos = u.tileOriginDoc + corner * u.tileSizeDoc;
        QuadVertexOut out;
        out.position = docToClip(docPos, u.pan, u.zoom, u.viewportSize);
        out.uv = corner * u.uvMax;
        out.docPos = docPos;
        return out;
    }

    fragment float4 tileFragment(
        QuadVertexOut in [[stage_in]],
        texture2d<float> tileTex [[texture(0)]],
        sampler samp [[sampler(0)]]
    ) {
        return tileTex.sample(samp, in.uv);
    }
    """
}
