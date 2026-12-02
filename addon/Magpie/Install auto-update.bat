@echo off
rem Sets up a Windows scheduled task that runs "Update prices.bat" every hour,
rem so the newest prices and the newest Magpie version are already there when
rem you log in or type /reload.
rem Run this once. Run it again if you move the game folder.
rem The task only downloads Magpie's own files. It does not touch the game.
setlocal
cd /d "%~dp0"
schtasks /create /f /tn "Magpie price update" /sc hourly /mo 1 /st 00:35 /tr "cmd /c start \"Magpie\" /min \"%~dp0Update prices.bat\" task"
if errorlevel 1 (
  echo Could not create the scheduled task. You can still double-click "Update prices.bat".
  pause
  exit /b 1
)
echo.
echo Done. Magpie and its prices now update every hour while this PC is on.
echo Fetching the newest prices now...
call "%~dp0Update prices.bat" quiet
echo To stop the hourly update, run "Remove auto-update.bat".
pause
