@echo off
rem Removes the hourly and sign-in updates set up by "Install auto-update.bat".
schtasks /delete /f /tn "Magpie price update"
del /q "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Magpie update.bat" 2>nul
del /q "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Magpie update.vbs" 2>nul
del /q "%USERPROFILE%\Desktop\Update Magpie.lnk" 2>nul
pause
