# Release via Homebrew

Mirror the ZoomacIt pipeline (`yusufk/ZoomacIt`, tap `yusufk/homebrew-tap`).

## Build
- Universal binary: `xcodebuild -scheme PaintDropPro -configuration Release ARCHS="x86_64 arm64" ONLY_ACTIVE_ARCH=NO -derivedDataPath build clean build`
- Verify with `lipo -archs build/Build/Products/Release/PaintDropPro.app/Contents/MacOS/PaintDropPro` (expect `x86_64 arm64`).
- No code signing identity needed. Use ad hoc signing (`CODE_SIGN_IDENTITY="-"`) so the binary runs on Apple Silicon, which refuses fully unsigned arm64 code.
- Package a DMG (`hdiutil create` or `create-dmg`) named `PaintDropPro-<version>.dmg`.

## GitHub Actions (`.github/workflows/release.yml`)
- Trigger: push of a tag `v*`.
- Runner: `macos-latest` (Apple Silicon). Build both architectures as above.
- Steps: build, create DMG, compute `shasum -a 256`, create a GitHub Release with the DMG attached, print the SHA256 in the job summary.
- Optional later: a step that opens a PR on `yusufk/homebrew-tap` updating version and sha256.

## Cask (`Casks/paintdrop-pro.rb` in `yusufk/homebrew-tap`)
```ruby
cask "paintdrop-pro" do
  version "0.1.0"
  sha256 "<sha256 of the DMG>"

  url "https://github.com/yusufk/PaintDropPro/releases/download/v#{version}/PaintDropPro-#{version}.dmg"
  name "PaintDrop Pro"
  desc "Layered image editor inspired by Paint Shop Pro, with an AI companion"
  homepage "https://github.com/yusufk/PaintDropPro"

  depends_on macos: :sonoma   # use the symbol form; the string ">= :sonoma" fails

  app "PaintDropPro.app"

  postflight do
    system_command "/usr/bin/xattr", args: ["-cr", "#{appdir}/PaintDropPro.app"]
  end

  zap trash: [
    "~/Library/Application Support/PaintDropPro",
    "~/Library/Preferences/za.co.kaka.paintdroppro.plist",
  ]
end
```
Lessons from ZoomacIt: the symbol form for `depends_on`, and the `xattr -cr` postflight is what lets an un-notarised app launch.

## Test the cask
```
brew tap yusufk/tap
brew install --cask paintdrop-pro
brew audit --cask --online paintdrop-pro
```
Test on one Intel Mac and one Apple Silicon Mac before announcing.

## Docs site (optional)
VitePress on GitHub Pages. Config file must be `.mjs` or `.mts`, not `.js`. Custom domain mapping comes from the account-level Pages setting (`yusuf.kaka.co.za/PaintDropPro/`).

## Version policy
Semantic versions. `0.x` until M3 ships. Tag `v0.1.0` after M1 is usable.
