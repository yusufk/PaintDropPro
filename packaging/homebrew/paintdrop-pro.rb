cask "paintdrop-pro" do
  version "0.1.2"
  sha256 "ed2f72ff267707306b1eebf234a71e507a32c72362ec1eb3d516f8e462774e57"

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
