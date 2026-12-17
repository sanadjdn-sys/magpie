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

rem --- Addon files, from the release branch. The price file is left alone here. ---
rem The addon's code lives in Code, its data in Data and its icons in Media.
rmdir /s /q "%TMPD%" 2>nul
mkdir "%TMPD%" 2>nul
curl -fsSL -o "%TMPD%\release.zip" "https://github.com/%REPO%/archive/refs/heads/release.zip" 2>nul
if exist "%TMPD%\release.zip" tar -xf "%TMPD%\release.zip" -C "%TMPD%" 2>nul
if exist "%NEW%\Code\Magpie.toc" (
  robocopy "%NEW%\Code" Code *.lua *.vbs *.ps1 /NJH /NJS /NFL /NDL /NP >nul
  robocopy "%NEW%\Data" Data *.lua /XF AppData.lua /NJH /NJS /NFL /NDL /NP >nul
  robocopy "%NEW%\Media" Media /NJH /NJS /NFL /NDL /NP >nul
  rem Keep the prices an older, untidy install already had, then clear its loose files.
  if exist AppData.lua if not exist Data\AppData.lua move /y AppData.lua Data\AppData.lua >nul
  if not exist Data\AppData.lua copy /y "%NEW%\Data\AppData.lua" Data\AppData.lua >nul
  copy /y "%NEW%\Code\Magpie.toc" Magpie.toc >nul
  del /q *.lua *.tga *.ico 2>nul
)
if exist "%NEW%\Code\Magpie.toc" (echo Addon files are up to date.) else (echo Could not check for a new addon version. Carrying on with prices.)

rem --- Saved data, kept the same on each PC through a cloud folder. ---
rem Only once "Set up sync.bat" has been run. It copies Magpie.lua as a whole
rem and does nothing while the game is running.
if exist "Sync folder.txt" if exist "Code\Sync.ps1" powershell -NoProfile -ExecutionPolicy Bypass -File "Code\Sync.ps1" -AddonDir "%CD%"

rem --- Price file, from the data branch. ---
if not exist Data mkdir Data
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
move /y AppData.new Data\AppData.lua >nul
echo Prices updated. Type /reload in game if you are already logged in.
call :hidden
if "%~1"=="" timeout /t 5 >nul
rem Give the desktop shortcut Magpie's icon if it has not got it yet.
if exist Media\icon.ico powershell -NoProfile -Command "$p=[Environment]::GetFolderPath('Desktop')+'\Update Magpie.lnk';if(Test-Path $p){$s=(New-Object -ComObject WScript.Shell).CreateShortcut($p);if($s.IconLocation -notlike '*Media\icon.ico*'){$s.IconLocation='%~dp0Media\icon.ico';$s.Save()}}" >nul 2>nul
goto :hidden_end
rem Moves an install made before 0.8.2 to the hidden updates: the hourly task and
rem the sign-in launcher then run through "Code\Run hidden.vbs", with no window.
:hidden
if not exist "Code\Run hidden.vbs" exit /b 0
schtasks /query /tn "Magpie price update" >nul 2>nul || exit /b 0
schtasks /query /tn "Magpie price update" /v /fo list 2>nul | findstr /i /c:"wscript" >nul && exit /b 0
schtasks /create /f /tn "Magpie price update" /sc hourly /mo 1 /st 00:35 /tr "wscript.exe \"%~dp0Code\Run hidden.vbs\"" >nul 2>nul
set "STARTUPDIR=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
if not exist "%STARTUPDIR%\Magpie update.bat" exit /b 0
del /q "%STARTUPDIR%\Magpie update.bat" 2>nul
> "%STARTUPDIR%\Magpie update.vbs" echo CreateObject("WScript.Shell").Run """%~dp0Code\Run hidden.vbs""", 0, False
exit /b 0
:hidden_end
rem Last line on purpose: it may replace this very file, so nothing can follow it.
copy /y "%NEW%\*.bat" . >nul 2>nul & if /i "%~1"=="task" (exit 0) else (exit /b 0)
