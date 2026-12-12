cask "paintdrop-pro" do
  version "0.1.3"
  sha256 "96fe5de7246458add9fb863f98c356120dbd3b38e534dbbfc0be8c8df82b273b"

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
