cask "zmk-layer" do
  version "1.0.3"
  sha256 "0f01e57e6bbdfc43d29a16c4b327949d080662f806ddea0cefe09859f543b7b0"

  url "https://github.com/rpennell/zmk-layer-menubar/releases/download/v#{version}/zmk-layer-menubar-macos-universal.dmg"
  name "ZMK Layer"
  desc "Display the active Toucan keyboard layer in the menu bar"
  homepage "https://github.com/rpennell/zmk-layer-menubar"

  depends_on macos: ">= :ventura"

  app "ZMK Layer.app"
end
