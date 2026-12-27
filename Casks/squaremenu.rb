# frozen_string_literal: true

# Homebrew cask. Version and sha256 are updated by .github/workflows/release.yml on every release.
#   brew tap aliksend/squaremenu https://github.com/aliksend/squaremenu
#   brew install --cask squaremenu
cask "squaremenu" do
  version "0.1.0"
  sha256 "ed745e9976be6a9b729eae79b1187dfaa67f2932ceb0a6e023f0f816f3a08a3c"

  url "https://github.com/aliksend/squaremenu/releases/download/v#{version}/SquareMenu-#{version}.zip"
  name "SquareMenu"
  desc "Numpad-driven 3x3 launcher menu"
  homepage "https://github.com/aliksend/squaremenu"

  depends_on macos: ">= :sonoma"

  app "SquareMenu.app"

  uninstall quit: "dev.squaremenu.SquareMenu"

  zap trash: "~/.config/squaremenu"

  caveats <<~EOS
    Remove SquareMenu from quarantine after install and after each upgrade:
    macOS blocks downloaded apps that aren't notarized by Apple.
      xattr -dr com.apple.quarantine "#{appdir}/SquareMenu.app"
  EOS
end
