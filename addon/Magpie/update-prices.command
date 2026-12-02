#!/bin/sh
# Updates Magpie in this folder (macOS): the addon's own files, then the price file.
# It only downloads files from the Magpie repository on GitHub. It does not
# touch the game or read anything from it.
cd "$(dirname "$0")" || exit 1
REPO="sanadjdn-sys/magpie"
TMPD="${TMPDIR:-/tmp}/magpie-update"
NEW="$TMPD/magpie-release/addon/Magpie"

rm -rf "$TMPD" && mkdir -p "$TMPD"
if curl -fsSL -o "$TMPD/release.zip" "https://github.com/$REPO/archive/refs/heads/release.zip" 2>/dev/null &&
   unzip -q "$TMPD/release.zip" -d "$TMPD" 2>/dev/null && [ -f "$NEW/Code/Magpie.toc" ]; then
  # The addon's code lives in Code, its data in Data and its icons in Media.
  mkdir -p Code Data Media
  cp -f "$NEW"/Code/*.lua Code/
  cp -f "$NEW"/Media/* Media/
  for file in "$NEW"/Data/*.lua; do
    [ "$(basename "$file")" = "AppData.lua" ] || cp -f "$file" Data/
  done
  # Keep the prices an older, untidy install already had, then clear its loose files.
  [ -f AppData.lua ] && [ ! -f Data/AppData.lua ] && mv -f AppData.lua Data/AppData.lua
  [ -f Data/AppData.lua ] || cp -f "$NEW/Data/AppData.lua" Data/AppData.lua
  cp -f "$NEW/Code/Magpie.toc" Magpie.toc
  rm -f ./*.lua ./*.tga ./*.ico
  echo "Addon files are up to date."
else
  echo "Could not check for a new addon version. Carrying on with prices."
fi

rm -f AppData.new
curl -fsSL -o AppData.new "https://raw.githubusercontent.com/$REPO/data/AppData.lua" 2>/dev/null
if grep -q "MagpieAppData" AppData.new 2>/dev/null; then
  mv -f AppData.new Data/AppData.lua
  echo "Prices updated. Type /reload in game if you are already logged in."
else
  rm -f AppData.new
  echo "Could not download the price file. Your old prices are untouched."
  exit 1
fi
