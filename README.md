<p align="center">
  <img src="docs/logo.png" width="160" alt="PaintDrop Pro Logo" />
</p>

# PaintDrop Pro

A native macOS layered image editor inspired by the Jasc Paint Shop Pro (v7 to v9) workspace: a clean, fixed screen layout, fast tiled Metal rendering, raster and vector layers in one document, photo correction tools, scripting, and a local-first AI companion that edits through the same undoable command stack as you.

## Status

- **M0 (Engine Spike):** Complete. All five 4K performance gates passed on an Intel Core i5-8259U / Iris Plus Graphics 655 (see [docs/BENCHMARKS.md](docs/BENCHMARKS.md)).
- **M1 (Core Editor):** Complete. Classic fixed layout shell, 13 tools, selections with marching ants, 12 blend modes, transforms, PNG/JPEG/TIFF/HEIC and `.pdrop` I/O, clipboard, drag-and-drop, and document tabs.
- **Next:** **M2 (Photo Tools):** non-destructive adjustment layers (Levels, Curves, White Balance, Hue/Saturation, Brightness/Contrast, Colour Balance), Histogram palette, Core Image Sharpen/Blur/Denoise, Clone brush, and Dodge/Burn.

## Highlights

- **Native macOS stack:** Swift 6, AppKit window & Metal `MTKView` canvas, SwiftUI docked palettes, Core Image filters. Universal binary (`x86_64` and `arm64`), macOS 14+.
- **Tiled 16-bit float Metal engine:** Sparse `256x256` `rgba16Float` GPU tile pool with per-tile caching, dirty tracking, and copy-on-write before-tiles for instant undo/redo.
- **Classic workspace:**
  - Left vertical tool strip (`V` Move, `H` Hand, `Z` Zoom, `M` Rect, `O` Ellipse, `L` Lasso, `P` Polygon Lasso, `W` Magic Wand, `C` Crop, `B` Brush, `E` Eraser, `F` Flood Fill, `I` Eyedropper)
  - Top dynamic Tool Options bar
  - Right docked palettes: **Materials** (foreground/background swatches, `X` swap, `D` reset), **Layers** (12 blend modes, opacity, visibility, reorder), **History**, **Navigator**
  - Bottom status bar (cursor coordinates, zoom, canvas size, colour mode)
  - Press **`Tab`** to toggle palettes; left-click uses foreground, right-click uses background.
- **Local-first privacy:** No telemetry and no network calls unless you explicitly enable a cloud AI provider for a document (M3).

## Install via Homebrew

```bash
brew tap yusufk/tap
brew install --cask paintdrop-pro
```

## Quick Start (from source)

Requires macOS 14+, Xcode 26 SDK (Swift 6), and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
# Build (Release) and launch the app
./run.sh
# or: make run

# Run the full Core + Metal unit test suite
swift test

# Run the 4K Metal benchmark suite (updates docs/BENCHMARKS.md)
swift run -c release bench

# Build a universal x86_64 + arm64 Release binary
make universal
```

## Shortcuts

| Shortcut | Action |
|---|---|
| `B` / `E` / `F` / `I` | Brush / Eraser / Flood Fill / Eyedropper |
| `V` / `H` / `Z` / `C` | Move / Hand / Zoom / Crop |
| `M` / `O` / `L` / `P` / `W` | Rect / Ellipse / Lasso / Polygon Lasso / Magic Wand |
| `[` / `]` | Decrease / increase brush size |
| `X` / `D` | Swap / reset foreground and background colours |
| `Space` + drag | Temporary pan |
| `Cmd+0` / `Cmd+1` / `Cmd++` / `Cmd+-` | Fit / 100% / Zoom In / Zoom Out |
| `Tab` | Hide / show tool strip and palettes |
| `Cmd+Z` / `Shift+Cmd+Z` | Undo / Redo |
| `Cmd+A` / `Cmd+D` / `Shift+Cmd+I` | Select All / Deselect / Invert Selection |

## Architecture & Docs

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): module boundaries, command stack, Metal compositor, `.pdrop` format, AI companion design
- [docs/ROADMAP.md](docs/ROADMAP.md): milestones M0 through M6
- [docs/BENCHMARKS.md](docs/BENCHMARKS.md): measured 4K Intel Mac gate numbers
- [docs/DEPENDENCIES.md](docs/DEPENDENCIES.md): MIT-compatible dependency log
- [docs/RELEASE.md](docs/RELEASE.md): universal DMG and Homebrew cask pipeline

## Licence

MIT. See [LICENSE](LICENSE).

## Not Affiliated

"Paint Shop Pro" is a trademark of Corel. PaintDrop Pro is an independent project and uses no Corel code or artwork.
