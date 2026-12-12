# Handoff

Written 2026-12-10 by JARVIS (Kiro) so another tool can continue without the original conversation.

## State
- **M0 (Engine spike)** is complete and all five 4K performance gates passed on the Intel dev Mac (see `docs/BENCHMARKS.md`).
- **M1 (Core editor)** is complete: PSP-style window shell (left tool strip, top dynamic options bar, right Materials/Layers/History/Navigator palettes toggleable with Tab, bottom status bar, native document tabs), 14 tools (Move, Free Transform with interactive scale/rotate handles, Hand, Zoom, Rect/Ellipse/Lasso/Polygon/Magic Wand selections with contour marching ants, Crop, Brush/Eraser with smoothing & tablet pressure/tilt, Flood Fill, Eyedropper), all 12 blend modes, PNG/JPEG/TIFF/HEIC + `.pdrop` I/O with `thumbnail.png`, Open Recent menu, clipboard, drag-in & drag-out PNG export, and Image transforms (Crop, Resize, Canvas Size, Rotate, Flip).
- The next milestone is **M2, Photo tools** (see `docs/ROADMAP.md` and GitHub issues `#5`, `#6`, `#8`, `#10`, `#12`).

## Why this project exists
Yusuf Kaka used Jasc Paint Shop Pro in the 1990s and 2000s. Jasc sold it to Corel in 2004 (not Adobe). It is Windows-only. In 2012 he asked on Google+ for a Mac equivalent and has never had a good one. He wants a modern, native Mac app with PSP's simple, fixed screen layout and its mix of raster and vector layers, strong photo correction tools, and a script recorder, plus an AI companion that collaborates on the document.

## Decisions (final unless Yusuf changes them)
| Topic | Decision |
|---|---|
| Name | PaintDrop Pro. Bundle id suggestion: `za.co.kaka.paintdroppro`. |
| Licence | MIT, copyright Yusuf Kaka 2026 |
| Platform | macOS 14+, universal binary (x86_64 and arm64). Dev Mac is Intel, macOS 15.8.3, Xcode 26.3, Swift 6.2.4 |
| Stack | Swift, AppKit canvas, SwiftUI for inspector panels, Metal compositor, Core Image filters |
| Look | Classic PSP layout (tools left, options bar top, palettes right, status bar bottom). Standard macOS controls only, so Liquid Glass appears automatically on macOS 26 |
| Release | Homebrew cask in `yusufk/homebrew-tap`, DMG built by GitHub Actions, no Developer ID, cask postflight runs `xattr -cr` |
| AI | Companion in the first public version. Edits go through the command stack. MCP server on localhost. Local-first, cloud optional per document |
| ImageMagick/libvips | Optional helpers for batch and odd formats only, never in the interactive path. Benchmark before adopting |

## Machine facts to verify first
The shell on the dev Mac reported `x86_64`. Before benchmarking, run:
```
sysctl -n machdep.cpu.brand_string
system_profiler SPDisplaysDataType | grep -E "Chipset|Metal|VRAM"
sysctl -n sysctl.proc_translated 2>/dev/null   # 1 means running under Rosetta
```
If the GPU is an Intel integrated one, the M0 performance gates in ROADMAP.md are the real test. Record the machine in `docs/BENCHMARKS.md`.

## How to start (suggested prompt for the next tool)
> You are continuing PaintDrop Pro, a native macOS image editor. Read `AGENTS.md`, `docs/HANDOFF.md`, `docs/ARCHITECTURE.md` and `docs/ROADMAP.md` in `~/Development/PaintDropPro`. Implement milestone M0 tasks in order, committing after each task. Stop and report if a performance gate in ROADMAP.md is missed, with measurements. Do not start M1.

## Repository layout to create in M0
```
PaintDropPro/
  Package.swift                 # PaintDropCore, PaintDropRender, tests
  Sources/PaintDropCore/        # model, commands, history, file format (no UI imports)
  Sources/PaintDropRender/      # Metal compositor, tile textures, brush
  Tests/PaintDropCoreTests/
  App/                          # AppKit app target (XcodeGen project.yml)
  project.yml                   # XcodeGen spec (brew install xcodegen)
  docs/
```
XcodeGen keeps the Xcode project out of git conflicts. If it is unavailable, create the Xcode project by hand and commit it.

## Open questions for Yusuf (none block M0)
- App icon and visual identity (a "drop" theme is implied by the name).
- Whether the docs site (VitePress on GitHub Pages, as ZoomacIt) is wanted before M6.
- Which cloud AI provider, if any, should be offered first in M3.

## Known gaps
- `.pdrop` archives store deflate-compressed raw `rgba16f` tile files (`tiles/<layerID>/<x>_<y>.tile`) plus `thumbnail.png` preview; flattened 16-bit PNG layers inside `.pdrop` remain optional for external viewers.
- Blend modes (`normal`, `multiply`, `screen`, `overlay`) were verified against exact closed-form W3C/PDF equations in `TileCompositorTests`; side-by-side visual comparison with another editor has not been run manually yet.
- `PaintDropRenderTests` requires Metal GPU access (`swift test` outside the sandbox); inside a GPU-restricted sandbox, GPU tests skip when `MTLCreateSystemDefaultDevice()` returns `nil`.

## Reference material
- Paint Shop Pro background: https://en.wikipedia.org/wiki/PaintShop_Pro
- PSP help (feature inventory): https://help.corel.com/paintshop-pro/v24/en/help/Corel_PaintShop_Pro/starting-from-a-blank-canvas.html
- Open-source native Mac editors to read for ideas (quality and licences unchecked, do not copy code): Pixeltje (mvklingeren/pixeltje-macosx), tiramisu (TaisoAI/tiramisu), Compositor (Assim-Genshi/Compositor-for-14-), imageflow (dmbfm/imageflow).
- Prior art for the release pipeline: Yusuf's ZoomacIt repo (`yusufk/ZoomacIt`, `yusufk/homebrew-tap`).
- MemPalace wing `paintdrop_pro` holds the decision log (only reachable from Yusuf's JARVIS setup).
