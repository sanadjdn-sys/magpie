@echo off
rem Sets up Windows to run "Update prices.bat" every hour and each time you
rem sign in, so the newest prices and the newest Magpie version are already
rem there when you log in to the game or type /reload.
rem Run this once. Run it again if you move the game folder.
rem It only downloads Magpie's own files. It does not touch the game.
setlocal
cd /d "%~dp0"
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Magpie update.bat"

schtasks /create /f /tn "Magpie price update" /sc hourly /mo 1 /st 00:35 /tr "cmd /c start \"Magpie\" /min \"%~dp0Update prices.bat\" task"
if errorlevel 1 (
  echo Could not create the scheduled task. You can still double-click "Update prices.bat".
  pause
  exit /b 1
)

rem A one-line launcher in your Startup folder covers the moment you sign in.
> "%STARTUP%" echo @start "Magpie" /min "%~dp0Update prices.bat" task
if not exist "%STARTUP%" echo Could not add the sign-in update. The hourly update still works.

rem A desktop shortcut for updating on demand.
powershell -NoProfile -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Desktop')+'\Update Magpie.lnk');$s.TargetPath='%~dp0Update prices.bat';$s.WorkingDirectory='%~dp0';$s.IconLocation='%~dp0Media\icon.ico';$s.Save()" >nul 2>nul

echo.
echo Done. Magpie and its prices now update at sign-in and every hour.
echo Fetching the newest version and prices now...
call "%~dp0Update prices.bat" quiet
echo To update on demand, double-click "Update Magpie" on your desktop.
echo To stop the updates, run "Remove auto-update.bat".
pause
