cask "paintdrop-pro" do
  version "0.1.0"
  sha256 "REPLACE_WITH_SHA256_FROM_RELEASE_WORKFLOW"

  url "https://github.com/yusufk/PaintDropPro/releases/download/v#{version}/PaintDropPro-#{version}.dmg"
  name "PaintDrop Pro"
  desc "Layered image editor inspired by classic Paint Shop Pro, with an AI companion"
  homepage "https://github.com/yusufk/PaintDropPro"

  depends_on macos: :sonoma

  app "PaintDropPro.app"

  postflight do
    system_command "/usr/bin/xattr", args: ["-cr", "#{appdir}/PaintDropPro.app"]
  end

  zap trash: [
    "~/Library/Application Support/PaintDropPro",
    "~/Library/Preferences/za.co.kaka.paintdroppro.plist",
  ]
end
