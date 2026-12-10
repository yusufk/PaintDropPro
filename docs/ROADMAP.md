# Roadmap

Each task has acceptance criteria. Do them in order within a milestone. Commit after each task.

## M0: Engine spike (do this first)
Purpose: prove the tiled Metal engine and command stack are fast enough on the Intel dev Mac before building anything on top.

| # | Task | Acceptance |
|---|---|---|
| 0.1 | Create `Package.swift` with `PaintDropCore`, `PaintDropRender` and test targets. Add `project.yml` (XcodeGen) and an empty AppKit app target that opens one window | `swift build` and `xcodebuild` both succeed for x86_64 and arm64 |
| 0.2 | Core model: `Document`, `Layer`, `LayerTree`, `TileCoord`, `TileStorage` protocol with in-memory fake | Unit tests for add, remove, reorder and visibility of layers |
| 0.3 | `Command` protocol, `History` with undo and redo, `CommandRecord` enum with version field. Commands: AddLayer, RemoveLayer, ReorderLayer, SetLayerProperty | Tests: apply then undo restores equal documents, redo works, history cap by memory works |
| 0.4 | Render: `TileTexture` pool, `rgba16Float` tiles 256x256, sparse allocation | Allocating a 3840x2160 layer uses only the touched tiles |
| 0.5 | Canvas `MTKView` with compositor for normal blend, per-tile cache and dirty tracking | Three solid layers composite correctly, visible in the app |
| 0.6 | Pan and zoom (trackpad pinch, scroll, space-drag, Cmd+0, Cmd+1, Cmd++ and Cmd+-) | Meets the 60 fps gate in ARCHITECTURE.md section 9 |
| 0.7 | Brush: round dab, size, hardness, spacing, colour, opacity. `StrokeCommand` saving before-tiles | Stroke latency gate met. Undo and redo under 50 ms |
| 0.8 | Layers: blend modes normal, multiply, screen, overlay, plus opacity, in the compositor | Visual check against a reference image made in another editor |
| 0.9 | `.pdrop` save and open with ZIPFoundation, atomic write | Round trip equals original pixel for pixel. Under 3 s |
| 0.10 | Benchmark harness (`swift run bench` or an in-app debug menu) writing `docs/BENCHMARKS.md` with machine info | Numbers for every gate recorded |

**M0 exit:** all gates in ARCHITECTURE.md section 9 met, or a written report of misses with measurements.

## M1: Core editor
- PSP-style window shell: left tool strip, top tool options bar, right palette stack, status bar, document tabs, Tab toggles palettes.
- Palettes: Layers, Materials (foreground and background swatches, colour picker), History, Navigator.
- Tools: move, zoom, hand, brush, eraser, fill, colour picker, eyedropper.
- Selections: rectangle, ellipse, lasso, polygon lasso, magic wand, select all, invert, feather, add and subtract modes. Marching ants.
- Transform: crop, resize, rotate, flip, free transform, canvas size.
- Clipboard and drag in or out of the app.
- Open and save PNG, JPEG, TIFF, HEIC. Recent files. Drag and drop onto the Dock icon.
- Remaining blend modes.
- Accept: a user can open a photo, edit with layers and selections, and export it. No crashes in a 30 minute manual session.

## M2: Photo tools
- Adjustments as non-destructive adjustment layers: brightness and contrast, levels, curves, hue and saturation, colour balance, white balance, vibrance, fill light, clarity, fade correction.
- Histogram palette.
- Noise removal, sharpen, blur family, unsharp mask (Core Image).
- Clone brush, scratch remover, red-eye removal, dodge and burn.
- Crop with straighten, perspective correction.
- Accept: a typical scanned or phone photo can be corrected end to end faster than in Preview.

## M3: AI companion v1
- Companion palette (chat plus proposal cards with preview, accept, reject).
- `CompanionProvider` protocol and Vision provider: select subject, suggest crop, detect text.
- Cloud provider with consent toggle and tool calling against `CommandRecord`.
- History palette badges AI commands. "Revert all AI changes" action.
- MCP server (localhost, off by default, token). Test with an external MCP client editing a live document.
- Accept: from the chat, "select the subject and brighten the background" produces a previewable proposal that applies and undoes cleanly.

## M4: Vector and text
- Vector layers: pen, line, rectangle, ellipse, polygon, preset shapes, node editing, stroke and fill, boolean ops.
- Text tool with live editing, fonts, kerning, text on a path.
- Convert vector layer to raster.
- Accept: a poster with photo, shapes and text round-trips through save and reopen with vector content still editable.

## M5: Effects, batch, scripting
- Effects menu: artistic, distortion, edge, texture, and a warp brush. Core Image first, custom Metal kernels where needed.
- Picture tubes style brushes (image-based brush tips).
- Batch process: convert, resize, rename, apply recorded script to a folder. Optional ImageMagick or libvips helper, subprocess only.
- Script recorder, replay, JavaScriptCore binding.
- Accept: record "resize to 1600 px and sharpen", replay on a folder of 100 photos.

## M6: Formats and release
- PSD import (layers, masks, blend modes) and export. Evaluate an MIT-compatible parser before writing one.
- RAW open through `CIRAWFilter` with basic develop controls.
- App icon, About window, preferences, sample documents.
- Release pipeline, see `docs/RELEASE.md`.
- Docs site (optional, VitePress).
- Accept: `brew install --cask yusufk/tap/paintdrop-pro` installs and launches on both an Intel and an Apple Silicon Mac.

## Later ideas (not planned)
Plugin API, Python scripting, tablet pressure curves beyond basic, HDR editing, iPad companion app, App Store build (needs Developer ID).
