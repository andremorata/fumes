cask "fumes" do
  version "VERSION"
  sha256 "SHA256"

  url "https://github.com/andremorata/fumes/releases/download/v#{version}/fumes-#{version}.zip"
  name "Fumes"
  desc "Menu bar usage tracker for Claude Code, Codex and Gemini"
  homepage "https://github.com/andremorata/fumes"

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Fumes.app"

  zap trash: [
    "~/Library/Application Support/Fumes",
    "~/Library/Preferences/com.andremorata.fumes.plist",
  ]
end
