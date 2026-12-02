@echo off
rem Updates Magpie in this folder: the addon's own files, then the price file.
rem It only downloads files from the Magpie repository on GitHub. It does not
rem touch the game or read anything from it.
rem Run it before you log in, or type /reload in game afterwards.
rem "Install auto-update.bat" runs it every hour for you, with the word task.
setlocal
cd /d "%~dp0"
set "REPO=sanadjdn-sys/magpie"
set "TMPD=%TEMP%\magpie-update"
set "NEW=%TMPD%\magpie-release\addon\Magpie"

rem --- Addon files, from the release branch. AppData.lua is left alone here. ---
rmdir /s /q "%TMPD%" 2>nul
mkdir "%TMPD%" 2>nul
curl -fsSL -o "%TMPD%\release.zip" "https://github.com/%REPO%/archive/refs/heads/release.zip" 2>nul
if exist "%TMPD%\release.zip" tar -xf "%TMPD%\release.zip" -C "%TMPD%" 2>nul
if exist "%NEW%\Magpie.toc" robocopy "%NEW%" . *.lua *.toc *.tga *.ico /XF AppData.lua /NJH /NJS /NFL /NDL /NP >nul
if exist "%NEW%\Magpie.toc" (echo Addon files are up to date.) else (echo Could not check for a new addon version. Carrying on with prices.)

rem --- Price file, from the data branch. ---
del /q AppData.new 2>nul
curl -fsSL -o AppData.new "https://raw.githubusercontent.com/%REPO%/data/AppData.lua" 2>nul
findstr /c:"MagpieAppData" AppData.new >nul 2>nul
if errorlevel 1 (
  del /q AppData.new 2>nul
  echo Could not download the price file. Your old prices are untouched.
  if "%~1"=="" pause
  if /i "%~1"=="task" exit 1
  exit /b 1
)
move /y AppData.new AppData.lua >nul
echo Prices updated. Type /reload in game if you are already logged in.
if "%~1"=="" timeout /t 5 >nul
rem Give the desktop shortcut Magpie's icon if it has not got it yet.
if exist icon.ico powershell -NoProfile -Command "$p=[Environment]::GetFolderPath('Desktop')+'\Update Magpie.lnk';if(Test-Path $p){$s=(New-Object -ComObject WScript.Shell).CreateShortcut($p);if($s.IconLocation -notlike '*icon.ico*'){$s.IconLocation='%~dp0icon.ico';$s.Save()}}" >nul 2>nul
rem Last line on purpose: it may replace this very file, so nothing can follow it.
copy /y "%NEW%\*.bat" . >nul 2>nul & if /i "%~1"=="task" (exit 0) else (exit /b 0)
