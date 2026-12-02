#!/bin/sh
# Downloads the newest Magpie price file into this folder (macOS).
# It only downloads one file. It does not touch the game or read anything from it.
cd "$(dirname "$0")" || exit 1
REPO="sanadjdn-sys/magpie"
rm -f AppData.new
curl -fsSL -o AppData.new "https://raw.githubusercontent.com/$REPO/data/AppData.lua" 2>/dev/null ||
  { command -v gh >/dev/null 2>&1 &&
    gh api -H "Accept: application/vnd.github.raw" "repos/$REPO/contents/AppData.lua?ref=data" > AppData.new 2>/dev/null; }
if grep -q "MagpieAppData" AppData.new 2>/dev/null; then
  mv -f AppData.new AppData.lua
  echo "Prices updated. Type /reload in game if you are already logged in."
else
  rm -f AppData.new
  echo "Could not download the price file. Your old prices are untouched."
  echo "If the Magpie repository is private, install the GitHub CLI and run: gh auth login"
  exit 1
fi
