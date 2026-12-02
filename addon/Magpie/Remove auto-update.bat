@echo off
rem Removes the hourly price update task created by "Install auto-update.bat".
schtasks /delete /f /tn "Magpie price update"
pause
