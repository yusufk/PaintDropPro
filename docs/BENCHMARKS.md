# Benchmarks (M0 Engine Spike)

Recorded: 2026-12-10T19:39:35Z

## Machine
- **CPU:** Intel(R) Core(TM) i5-8259U CPU @ 2.30GHz (`x86_64`)
- **GPU:** Intel(R) Iris(TM) Plus Graphics 655 (unified memory: yes, recommended max working set: 1536 MB)
- **RAM:** 16.0 GB
- **OS:** Version 15.8.3 (Build 24H241)

## Test Workload
- Canvas: `3840x2160` (15 x 9 = 135 tiles per full layer, `256x256` `rgba16Float`)
- Layers: 3 full-canvas layers (`normal`, `multiply`, `overlay` with varying opacity) = 405 layer tiles
- Viewport render target: `2560x1600` (`bgra8Unorm`, Retina 2x of 1280x800)

## M0 Gate Results

| Gate | Budget | Measured | Status |
|---|---|---|---|
| Pan and zoom (180 frames) | p95 < 16.7 ms (60 fps) | p50 2.16 ms, p95 8.19 ms | PASS |
| Brush stroke (60 steps + frame render) | p95 < 16.0 ms | p50 3.15 ms, p95 9.80 ms | PASS |
| Undo / Redo of one stroke (incl. re-render) | < 50.0 ms | undo p95 12.62 ms, redo p95 12.41 ms | PASS |
| Memory (process physical footprint) | < 600 MB | 299.8 MB (tile pool 202.5 MB, cache 67.5 MB) | PASS |
| `.pdrop` save + reopen (405 tiles) | < 3.00 s | save 0.91 s, open 1.22 s, total 2.14 s (archive 0.71 MB, 405 tiles restored) | PASS |

## Extra Diagnostics
- Cold full-canvas 3-layer composite (all 135 tiles): 144.62 ms
- Command to reproduce: `swift run -c release bench`