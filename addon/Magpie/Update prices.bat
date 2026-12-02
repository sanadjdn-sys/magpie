@echo off
rem Downloads the newest Magpie price file into this folder.
rem It only downloads one file. It does not touch the game or read anything from it.
rem Run it before you log in, or type /reload in game afterwards.
rem "Install auto-update.bat" runs it every hour for you, with the word task.
setlocal
cd /d "%~dp0"
set "REPO=sanadjdn-sys/magpie"
del /q AppData.new 2>nul

curl -fsSL -o AppData.new "https://raw.githubusercontent.com/%REPO%/data/AppData.lua" 2>nul
if errorlevel 1 (
  where gh >nul 2>nul
  if not errorlevel 1 gh api -H "Accept: application/vnd.github.raw" "repos/%REPO%/contents/AppData.lua?ref=data" > AppData.new 2>nul
)

findstr /c:"MagpieAppData" AppData.new >nul 2>nul
if errorlevel 1 (
  del /q AppData.new 2>nul
  echo Could not download the price file. Your old prices are untouched.
  echo If the Magpie repository is private, install the GitHub CLI and run: gh auth login
  if "%~1"=="" pause
  if /i "%~1"=="task" exit 1
  exit /b 1
)
move /y AppData.new AppData.lua >nul
echo Prices updated. Type /reload in game if you are already logged in.
if "%~1"=="" timeout /t 5 >nul
rem The hourly task opens its own minimised window, which must close itself.
if /i "%~1"=="task" exit 0
