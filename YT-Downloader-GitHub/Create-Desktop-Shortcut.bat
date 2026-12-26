@echo off
set "APPDIR=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $s=(New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'YT Downloader.lnk')); $s.TargetPath=$env:APPDIR+'Start-YT-DLP-Downloader.bat'; $s.WorkingDirectory=$env:APPDIR; $s.IconLocation=$env:APPDIR+'yt-downloader.ico'; $s.Save()"
if errorlevel 1 (echo Could not create the shortcut.) else (echo Shortcut created on your Desktop.)
pause
