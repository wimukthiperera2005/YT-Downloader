@echo off
setlocal
cd /d "%~dp0"
title YT-DLP Full-Screen Downloader
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0YT-DLP-TUI-Windows11.ps1"
if errorlevel 1 (
    echo.
    echo The downloader closed with an error.
    pause
)
endlocal
