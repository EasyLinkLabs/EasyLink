@echo off
setlocal
cd /d "%SystemRoot%\System32" || exit /b 1
where py.exe >nul 2>&1
if errorlevel 1 (
    python.exe -I "%~dp0android_signing.py" setup
) else (
    py.exe -3 -I "%~dp0android_signing.py" setup
)
set "status=%errorlevel%"
pause
exit /b %status%
