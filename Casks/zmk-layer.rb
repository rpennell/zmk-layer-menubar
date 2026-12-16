cask "zmk-layer" do
  version "1.1.0"
  sha256 "117352f855d64032847ef423a570dfbf4279c552cc7e8470fa3c4f19cc558df2"

  url "https://github.com/rpennell/zmk-layer-menubar/releases/download/v#{version}/zmk-layer-menubar-macos-universal.dmg"
  name "ZMK Layer"
  desc "Display the active Toucan keyboard layer in the menu bar"
  homepage "https://github.com/rpennell/zmk-layer-menubar"

  depends_on macos: :ventura

  app "ZMK Layer.app"
end
