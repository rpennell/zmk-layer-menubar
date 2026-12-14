class ZmkLayer < Formula
  desc "Display the active Toucan keyboard layer in the menu bar"
  homepage "https://github.com/rpennell/zmk-layer-menubar"
  url "https://github.com/rpennell/zmk-layer-menubar/archive/refs/tags/v1.0.3.tar.gz"
  sha256 "ffa995997448affcef92de1d887fa92270659a245091880176127b128ba1a47f"
  license "MIT"

  depends_on macos: :ventura

  def install
    # scripts/build.sh also starts AppKit, which needs a graphical session outside the build sandbox.
    system "xcrun", "swiftc", "-O", "-o", "zmk-layer-menubar", *Dir["Sources/*.swift"],
           "-framework", "AppKit", "-framework", "IOKit", "-framework", "Carbon"
    bin.install "zmk-layer-menubar"
  end

  def caveats
    "Run zmk-layer-menubar from your graphical login session to start the menu bar helper."
  end

  test do
    # The full --self-test initializes AppKit and cannot run in Homebrew's sandbox.
    libraries = shell_output("otool -L #{bin}/zmk-layer-menubar")
    assert_match "AppKit.framework", libraries
    assert_match "IOKit.framework", libraries
  end
end
