cask "paintdrop-pro" do
  version "0.1.1"
  sha256 "45137527125bc6e2e0a2eb3c78f0d2dd653cbe695f116bdc1ed9167792e0178b"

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
