# PaintDrop Pro: Spec and Plan

Created 2026-12-10. Status: draft for review.

## 1. Decisions so far
| # | Decision | Notes |
|---|---|---|
| 1 | Public release via Homebrew cask | Reuse the ZoomacIt flow: GitHub Actions builds a DMG, cask lives in `yusufk/homebrew-tap`. |
| 2 | Classic PSP layout, modern native materials | Build with Xcode 26 so standard controls pick up Liquid Glass on macOS 26 and fall back to vibrancy on older systems. No custom glass chrome. |
| 3 | Universal binary, x86_64 and arm64 | Development Mac is Intel. Deployment target macOS 14. macOS 26 is the last release for Intel Macs, so Intel is a first-class target while it lasts. |
| 4 | Name: PaintDrop Pro | Check the name for clashes before the first public release. |
| 5 | AI companion from the first milestone | See section 4. |

| 6 | Licence: MIT | Dependencies must stay MIT-compatible. libvips (LGPL) is fine as a dynamically linked library or subprocess. Avoid GPL code. |
| 7 | No Developer ID or notarisation for now | The cask postflight runs `xattr -cr` as ZoomacIt does. Revisit before any paid or App Store distribution. |

Open: none at present.

## 2. Screen layout (the thing worth keeping)
- Menu bar, then a standard toolbar.
- Left: vertical tool palette.
- Top: tool options bar, changes with the active tool.
- Right: stacked palettes: Layers, Materials (foreground and background colour), Histogram, AI Companion.
- Bottom: status bar (cursor position, zoom, document size, colour mode).
- Documents open as tabs. Palettes can be hidden with Tab, as in PSP.

## 3. Architecture
Principle: every edit is a **Command** with `apply`, `undo` and a serialisable description. The UI, the script recorder, and the AI companion all go through the same command stack.

- **Document model:** layers (raster, vector, adjustment, mask, group), blend modes, opacity, non-destructive adjustment layers.
- **Raster engine:** tiled 16-bit float RGBA in a wide colour space, composited in Metal. Core Image for adjustments and standard filters.
- **Vector layers:** Core Graphics paths, node editing, text.
- **Formats:** native `.pdrop` (zip of layer PNGs plus JSON). Import and export through ImageIO (JPEG, PNG, TIFF, HEIC). RAW through `CIRAWFilter`. PSD import in a later milestone.
- **Back-ends:** ImageMagick or libvips as optional subprocess helpers for batch conversion and odd formats. Not in the interactive path. Decide after benchmarking on real images.
- **Automation:** script recorder emits the command log. Replay is the same log. JavaScriptCore for editing scripts.

## 4. AI companion
Goal: a collaborator that sees the document and edits it alongside you, rather than a prompt box that generates images.

- **Same command API.** The companion can only change the document through Commands. Its edits appear in the history panel tagged "AI", and you can undo them like your own.
- **Proposals, not surprises.** AI edits land on a dedicated AI layer or as a pending adjustment. You accept, reject or tweak.
- **Context.** It receives the flattened image, the layer tree, the selection and your recent commands, never more than needed.
- **Provider abstraction.** Local first: Vision framework (subject masks, saliency, text), Core ML models, and Apple Foundation Models where available (Apple Silicon only, so Intel cannot rely on it). Optional cloud providers behind an explicit toggle and per-document consent.
- **MCP server.** PaintDrop Pro exposes its command set as an MCP server on localhost, so external agents (Kiro, JARVIS, others) can collaborate on an open document.
- **First tasks:** "select the subject", "fix the colour cast", "remove this object", "suggest a crop", explain a tool.

Intel caveat: heavy local generative models run poorly on Intel. The companion must degrade to Vision-based and cloud tasks there.

## 5. Milestones
| M | Scope | Done when |
|---|---|---|
| M0 | Spike: Metal canvas with pan and zoom, 3 layers, brush, command stack with undo, `.pdrop` save | Smooth at 4K on the Intel Mac |
| M1 | Core editor: PSP layout shell, selections (rectangle, lasso, magic wand), move and transform, layer panel, JPEG/PNG/TIFF I/O | Daily-usable for simple edits |
| M2 | Photo tools: levels, curves, white balance, noise, sharpen, clone, red-eye, crop | Replaces Preview for photo fixes |
| M3 | AI companion v1: panel, command-API tool calling, subject select, colour fix, MCP server | An agent edits a document live |
| M4 | Vector layers, text, shapes | Mixed raster and vector documents |
| M5 | Effects gallery, batch processing, script recorder | Macro replay works |
| M6 | PSD import, RAW, packaging: DMG, GitHub Actions, Homebrew cask, docs site | `brew install --cask paintdrop-pro` works |

M3 is early on purpose: the companion shapes the command architecture, so it is cheaper to build it in than to add it later.

## 6. Risks
- Writing a tiled layer engine is the largest cost. Mitigation: M0 spike before anything else.
- Name and trademark: "Paint Shop Pro" is Corel's. PaintDrop Pro must not reuse their icons, screenshots or strings.
- Unsigned apps trigger Gatekeeper warnings. The cask strips quarantine for now. Revisit if distribution widens.
- Intel Macs are ending. Keep the engine independent of Apple Silicon features.

## 7. References
- Paint Shop Pro background: https://en.wikipedia.org/wiki/PaintShop_Pro
- Open-source native Mac editors to study (quality unverified): Pixeltje, tiramisu, Compositor, imageflow on GitHub.
