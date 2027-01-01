# Homebrew formula stub for the hub CLI.
# After the first tagged release, fill in the sha256 and publish to a tap:
#   brew tap simonz0118-max/smart-bar https://github.com/simonz0118-max/smart-bar
#   brew install smartbar
class Smartbar < Formula
  desc "Message hub and CLI for the Smart Bar agent dock"
  homepage "https://github.com/simonz0118-max/smart-bar"
  url "https://github.com/simonz0118-max/smart-bar/archive/refs/tags/v1.0.0.tar.gz"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"
  license "MIT"

  depends_on "python@3.12"

  def install
    cd "hub" do
      system "python3", "-m", "pip", "install", "--prefix=#{prefix}", ".[avatars]"
    end
  end

  def caveats
    <<~EOS
      smartbar init
      smartbar serve
      The hub binds 127.0.0.1 by default.
    EOS
  end

  test do
    assert_match "smartbar", shell_output("#{bin}/smartbar --help")
  end
end
