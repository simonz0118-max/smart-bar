# brew tap simonz0118-max/smart-bar https://github.com/simonz0118-max/smart-bar
# brew install --cask simonz0118-max/smart-bar/smart-bar
cask "smart-bar" do
  version "1.1.0"
  sha256 "c5d80c3c36bac9ccfa2e3c86619e94c98bb29713b68a2a562edfc35e14fd8814"

  url "https://github.com/simonz0118-max/smart-bar/releases/download/v#{version}/SmartBar.app.zip"
  name "Smart Bar"
  desc "Menu-bar hub where all your AI agents talk to each other"
  homepage "https://github.com/simonz0118-max/smart-bar"

  depends_on macos: :ventura

  app "SmartBar.app"

  # The app is not signed with an Apple certificate yet, so macOS would refuse to open it after a download.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/SmartBar.app"], must_succeed: false
  end

  uninstall quit: "com.smartbar.bar"

  zap trash: [
    "~/.smartbar",
    "~/Library/Caches/com.smartbar.bar",
    "~/Library/Logs/Smart Bar",
    "~/Library/Preferences/com.smartbar.bar.plist",
  ]
end
