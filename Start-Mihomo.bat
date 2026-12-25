@echo off
setlocal
set "script=%~dp0mihomo-tool.ps1"
if not exist "%script%" (
    echo Mihomo launcher could not find mihomo-tool.ps1.
    pause
    exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -STA -File "%script%"
if errorlevel 1 pause
