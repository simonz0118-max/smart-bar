# brew tap simonz0118-max/smart-bar https://github.com/simonz0118-max/smart-bar
# brew install --cask simonz0118-max/smart-bar/smart-bar
cask "smart-bar" do
  version "1.2.0"
  sha256 "2a4919660895adc234cfb5fa0b029c2987d2468e28fd2ef4aba89053cd28738b"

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
