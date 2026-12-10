# AGENTS.md: instructions for any AI coding tool working on PaintDrop Pro

Read `docs/HANDOFF.md` first, then `docs/ARCHITECTURE.md` and `docs/ROADMAP.md`.

## Project in one line
Native macOS image editor (Swift, AppKit, Metal, Core Image) inspired by Jasc Paint Shop Pro's screen layout, with an AI companion that edits through the same command stack as the user. MIT licence. Released via a Homebrew cask.

## Hard rules
1. **Universal binary.** The development Mac is Intel. Everything must build and run on x86_64 and arm64. Never use Apple-Silicon-only APIs without a runtime availability check and a fallback.
2. **Deployment target macOS 14.** Build with the Xcode 26 SDK.
3. **MIT-compatible dependencies only.** No GPL or AGPL code. LGPL libraries (libvips) only as dynamically linked libraries or subprocesses. Check the licence before adding any dependency and record it in `docs/DEPENDENCIES.md`.
4. **Every document change is a `Command`.** UI code, scripts and the AI companion never mutate the document directly. See ARCHITECTURE.md section 3.
5. **No Corel material.** No Paint Shop Pro icons, screenshots, strings, or the name "Paint Shop Pro" in the UI. Mentioning it in docs as inspiration is fine.
6. **Core stays UI-free.** `PaintDropCore` must not import AppKit, SwiftUI or Metal. It must be testable with `swift test`.
7. **Local-first privacy.** No network calls and no telemetry unless the user has switched on a cloud AI provider for that document.

## Conventions
- Swift 6 toolchain. `PaintDropCore` in Swift 6 language mode. The app target may use Swift 5 mode if strict concurrency blocks progress; note the reason in a comment.
- Format with `swift-format` defaults if installed. Otherwise follow the surrounding style.
- Tests first for Core (commands, history, file format). Use Swift Testing (`import Testing`) or XCTest, whichever the package already uses.
- Small commits, imperative messages ("Add layer stack model"). No force pushes.
- Prose in docs and commit messages: plain, direct. Do not use em dashes.

## Definition of done for any task
- Builds for x86_64 and arm64 (`xcodebuild ... ARCHS="x86_64 arm64"`).
- `swift test` passes.
- The acceptance criteria in `docs/ROADMAP.md` for that task are met and measured where a number is given.
- Docs updated if behaviour or architecture changed.
- Anything skipped or uncertain is written down in `docs/HANDOFF.md` under "Known gaps".
