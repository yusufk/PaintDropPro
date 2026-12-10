# Handoff

Written 2026-12-10 by JARVIS (Kiro) so another tool can continue without the original conversation.

## State
- Planning is complete. **No code exists yet.** The repo holds docs, an MIT licence and `AGENTS.md`.
- The next task is **M0, the engine spike** (see ROADMAP.md). Nothing else should start before M0 passes its performance gates.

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
(none yet; the next tool should append here)

## Reference material
- Paint Shop Pro background: https://en.wikipedia.org/wiki/PaintShop_Pro
- PSP help (feature inventory): https://help.corel.com/paintshop-pro/v24/en/help/Corel_PaintShop_Pro/starting-from-a-blank-canvas.html
- Open-source native Mac editors to read for ideas (quality and licences unchecked, do not copy code): Pixeltje (mvklingeren/pixeltje-macosx), tiramisu (TaisoAI/tiramisu), Compositor (Assim-Genshi/Compositor-for-14-), imageflow (dmbfm/imageflow).
- Prior art for the release pipeline: Yusuf's ZoomacIt repo (`yusufk/ZoomacIt`, `yusufk/homebrew-tap`).
- MemPalace wing `paintdrop_pro` holds the decision log (only reachable from Yusuf's JARVIS setup).
