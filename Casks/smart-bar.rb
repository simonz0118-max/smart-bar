# Homebrew cask stub for the macOS bar app.
cask "smart-bar" do
  version "1.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/simonz0118-max/smart-bar/releases/download/v#{version}/SmartBar.app.zip"
  name "Smart Bar"
  desc "Floating macOS dock that shows live AI agent status"
  homepage "https://github.com/simonz0118-max/smart-bar"

  depends_on macos: ">= :ventura"

  app "SmartBar.app"

  caveats <<~EOS
    Start the hub first:
      smartbar init && smartbar serve
    The bar reads ~/.smartbar/bar.json and ~/.smartbar/operator.token.
  EOS
end
