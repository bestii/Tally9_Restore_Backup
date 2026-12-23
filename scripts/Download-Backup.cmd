@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0TallySync.ps1" -Operation Download %*
set "TALLY_SYNC_EXIT=%ERRORLEVEL%"
pause
exit /b %TALLY_SYNC_EXIT%
