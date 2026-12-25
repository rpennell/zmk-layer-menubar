class ZmkLayer < Formula
  desc "Display the active Toucan keyboard layer in the menu bar"
  homepage "https://github.com/rpennell/zmk-layer-menubar"
  url "https://github.com/rpennell/zmk-layer-menubar/archive/refs/tags/v1.2.0.tar.gz"
  sha256 "475bc613ce0080ecf7f5193d517d52819253fc0781ea1ca49a83ee622d6b7f30"
  license "MIT"

  depends_on macos: :ventura

  def install
    # scripts/build.sh also starts AppKit, which needs a graphical session outside the build sandbox.
    system "xcrun", "swiftc", "-O", "-o", "zmk-layer-menubar", *Dir["Sources/*.swift"],
           "-framework", "AppKit", "-framework", "IOKit", "-framework", "Carbon"
    libexec.install "zmk-layer-menubar"
    libexec.install "examples/toucan2/layouts.json" => "default-layouts.json" if File.exist?("examples/toucan2/layouts.json")
    bin.install_symlink libexec/"zmk-layer-menubar"
  end

  service do
    run opt_bin/"zmk-layer-menubar"
    run_at_load true
    keep_alive false
  end

  test do
    # The full --self-test initializes AppKit and cannot run in Homebrew's sandbox.
    libraries = shell_output("otool -L #{bin}/zmk-layer-menubar")
    assert_match "AppKit.framework", libraries
    assert_match "IOKit.framework", libraries
  end
end
