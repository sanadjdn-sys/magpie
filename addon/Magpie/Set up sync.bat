@echo off
rem Keeps Magpie's saved data (profit, purchases, sales, lists and settings)
rem the same on every PC you play your WoW account from, through a cloud
rem folder such as OneDrive or Dropbox that is on each PC.
rem Run this once on each PC, with the game closed. Start on the PC whose
rem Magpie history you want to keep: on later PCs the cloud copy wins.
rem It only copies Magpie's own saved file as a whole. It never reads it and
rem never touches the game. To stop syncing, delete "Sync folder.txt".
setlocal
cd /d "%~dp0"

set "GUESS="
if defined OneDriveConsumer if exist "%OneDriveConsumer%" set "GUESS=%OneDriveConsumer%"
if not defined GUESS if defined OneDrive if exist "%OneDrive%" set "GUESS=%OneDrive%"
if not defined GUESS if exist "%USERPROFILE%\Dropbox" set "GUESS=%USERPROFILE%\Dropbox"
if not defined GUESS if exist "%USERPROFILE%\Google Drive" set "GUESS=%USERPROFILE%\Google Drive"
if not defined GUESS if exist "G:\My Drive" set "GUESS=G:\My Drive"

echo Magpie will keep its saved data in a "Magpie sync" folder inside a cloud folder.
if defined GUESS echo Found: %GUESS%
if defined GUESS (set /p "CHOICE=Press Enter to use it, or type another folder: ") else (set /p "CHOICE=Type the cloud folder to use, e.g. C:\Users\you\OneDrive: ")
if not defined CHOICE set "CHOICE=%GUESS%"
if not defined CHOICE (
  echo No folder given. Nothing was changed.
  pause
  exit /b 1
)
set "CHOICE=%CHOICE:"=%"
if not exist "%CHOICE%\" (
  echo "%CHOICE%" was not found. Nothing was changed.
  pause
  exit /b 1
)
> "Sync folder.txt" echo %CHOICE%

if not exist "Code\Sync.ps1" (
  echo Saved. Run "Update prices.bat" once to fetch the sync step.
  pause
  exit /b 0
)
powershell -NoProfile -ExecutionPolicy Bypass -File "Code\Sync.ps1" -AddonDir "%CD%" -PreferCloud
echo.
echo Done. Magpie's data now syncs every time Magpie updates: at sign-in, every
echo hour, and when you double-click "Update Magpie". Quit the game and
echo double-click "Update Magpie" before switching PCs, so the other PC gets
echo your newest profit.
pause
