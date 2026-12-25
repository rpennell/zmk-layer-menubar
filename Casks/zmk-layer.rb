cask "zmk-layer" do
  version "1.2.0"
  sha256 "e8b69d7636c7bc7baf556fee65e94728e4fdb70e19daa148c3f6ee705347ef63"

  url "https://github.com/rpennell/zmk-layer-menubar/releases/download/v#{version}/zmk-layer-menubar-macos-universal.dmg"
  name "ZMK Layer"
  desc "Display the active Toucan keyboard layer in the menu bar"
  homepage "https://github.com/rpennell/zmk-layer-menubar"

  depends_on macos: :ventura

  app "ZMK Layer.app"
end
