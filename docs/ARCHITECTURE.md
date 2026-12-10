# Architecture

Targets: macOS 14+, x86_64 and arm64. Swift, AppKit, Metal, Core Image.

## 1. Modules
| Module | Imports | Responsibility |
|---|---|---|
| `PaintDropCore` | Foundation only | Document model, layers, commands, history, selection, file format, script log |
| `PaintDropRender` | Metal, MetalKit, CoreImage, Core | Tile textures, compositor, brush engine, filter execution, thumbnails |
| `PaintDropAI` (M3) | Core, Vision | Companion protocol, providers, MCP server |
| App | all of the above, AppKit, SwiftUI | Windows, canvas view, palettes, menus |

Dependency direction is one way: App, then Render and AI, then Core. Core never imports a UI or GPU framework.

## 2. Document model (Core)
```
Document { id, size: PixelSize, colorSpace, layers: LayerTree, selection: Selection?, metadata }
LayerNode = Layer | Group
Layer { id, name, visible, opacity, blendMode, mask: LayerMask?, kind: LayerKind }
LayerKind = .raster(TileStore) | .vector(VectorContent) | .adjustment(AdjustmentSpec) | .text(TextContent)
TileStore  // sparse dictionary [TileCoord: TileID]; tile size 256x256
```
- Pixel data lives in the Render module as GPU textures. Core refers to tiles by `TileID` through a `TileStorage` protocol, so Core tests can use an in-memory fake.
- Pixel format: premultiplied RGBA, 16-bit float (`rgba16Float`) per tile. Working colour space: sRGB with gamma-encoded blending for M0, matching classic editors. A linear-light option is a later setting.
- Blend modes at M0: normal, multiply, screen, overlay. The rest in M1.

## 3. Commands (the central rule)
```swift
public protocol Command: Sendable {
    var name: String { get }                       // shown in History palette
    var origin: Origin { get }                     // .user, .script, .ai(agent: String)
    func apply(_ doc: inout Document, _ store: TileStorage) throws
    func undo(_ doc: inout Document, _ store: TileStorage) throws
    var record: CommandRecord { get }              // Codable form for scripts, AI, MCP
}
```
- `History` holds an undo stack and redo stack, supports coalescing (for example consecutive brush dabs form one `StrokeCommand`), and a cap by memory, not count.
- `CommandRecord` is a Codable enum with one case per command and stable names. It is the shared language of the script recorder, the AI companion and the MCP server. Add a version field from day one.
- Pixel-changing commands save **before-tiles** (copy on first touch) so undo is a texture swap, not a recompute.
- Origin is recorded so the History palette can badge AI edits and the user can filter or revert them.

## 4. Rendering (Render)
- One `MTKView` subclass for the canvas, inside an `NSScrollView`-free custom viewport. Pan and zoom are a transform, not scroll bars (scroll bars optional later).
- Compositor: for each visible tile in view, draw layers bottom to top into the view's drawable with a blend-mode fragment shader. Cache a flattened result per tile and invalidate only dirty tiles.
- Zoom levels: nearest neighbour at 200% and above, bilinear below, mipmaps for far zoom-out.
- Brush engine (M0): stamp dabs along the stroke path at `spacing * diameter`, rendered as instanced quads into the active layer's tiles, with a hardness falloff texture. Pressure, tilt and smoothing arrive in M1.
- Filters: Core Image `CIFilter` graph rendered through a `CIContext` created with the same `MTLDevice`. Custom effects as Metal kernels.
- Never block the main thread with GPU waits. Use `MTLCommandBuffer` completion handlers.
- Pick the device with `MTLCreateSystemDefaultDevice()`. On dual-GPU Intel Macs, prefer the device driving the display. Do not assume unified memory.

## 5. UI (App)
- AppKit owns: main window, tab bar for documents, canvas, tool palette, tool options bar, menus, dockable palettes (as child panels or a right-hand split view).
- SwiftUI (via `NSHostingView`) is allowed for palette contents (Layers list, Materials, Histogram, History, AI Companion).
- Layout, copied from PSP's structure not its artwork: left tool strip, top tool options bar, right palette stack, bottom status bar. Tab hides and shows palettes.
- Use system colours, SF Symbols and standard controls so macOS 26 styling applies automatically. No custom blur or glass drawing.
- Accessibility: every tool and palette control needs a label. Keyboard shortcuts follow PSP where they do not clash with macOS (V move, B brush, and so on).

## 6. File format `.pdrop`
Zip archive:
```
manifest.json     { formatVersion, size, colorSpace, layers[...], selection?, created, appVersion }
layers/<id>.png   16-bit PNG per raster layer (flattened tiles), or tiles/<id>/<x>_<y>.png for large layers
vector/<id>.json  vector layer content
thumbnail.png
```
- Zip library: ZIPFoundation (MIT). Confirm licence and add to `docs/DEPENDENCIES.md`.
- Save atomically (write temp, then rename). Keep `formatVersion` so older files can be migrated.
- Import and export of flat formats through ImageIO: PNG, JPEG, TIFF, HEIC, GIF, BMP. RAW through `CIRAWFilter`. PSD import is M6.

## 7. Scripting
- Recorder subscribes to the command stack and writes `CommandRecord` JSON lines.
- Replay executes the records against any document. Parameters can be edited in a script editor later.
- M5: JavaScriptCore binding exposing the same command set as functions.

## 8. AI companion (M3)
```swift
protocol CompanionProvider {
    func respond(to request: CompanionRequest) async throws -> CompanionResponse
}
struct CompanionRequest { prompt, snapshot: DocumentSnapshot, selection, recentCommands: [CommandRecord] }
struct CompanionResponse { message: String, proposals: [Proposal] }   // Proposal = [CommandRecord] + preview
```
- The companion never mutates the document. It returns proposals, each a list of `CommandRecord`s. The user previews and accepts, and only then are they applied with `origin = .ai`.
- `DocumentSnapshot` is a downscaled flatten (max 1568 px long edge), the layer tree as JSON, and the selection mask. Send the minimum a task needs.
- Providers, in order of work:
  1. **Vision-based local tools**: subject mask (`VNGenerateForegroundInstanceMaskRequest`, macOS 14), saliency crop, text detection. These work on Intel.
  2. **Cloud LLM provider** behind a per-document consent toggle, tool-calling against the command set.
  3. **Apple Foundation Models** where available (Apple Silicon, macOS 26). Always behind an availability check, never required.
- **MCP server**: localhost only, off by default, token required. Tools map one to one onto `CommandRecord` cases plus read tools: `get_document`, `get_layer_image`, `get_selection`, `list_commands`, `apply_commands`, `undo`. Use the official Swift MCP SDK if its licence allows, and verify its API at the time.
- Suggested first prompts: "select the subject", "fix the colour cast", "suggest a crop", "explain this tool".

## 9. Performance budget (M0 gates)
Measured on the Intel dev Mac, 3840x2160 canvas, 3 full-canvas layers:
- Pan and zoom: 60 fps sustained (frame time under 16.7 ms at the 95th percentile).
- Brush stroke: dab latency under 16 ms per frame while drawing.
- Undo or redo of one stroke: under 50 ms.
- Memory: under 600 MB for the test document.
- Save and reopen the test document: under 3 s.
If a gate is missed, record numbers in `docs/BENCHMARKS.md`, try tile-size and caching changes, then report. Do not paper over it.
