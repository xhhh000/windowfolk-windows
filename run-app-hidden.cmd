@echo off
rem Start Windowfolk without leaving a console window on screen.
rem Double-click this one. To stop the app, use the tray icon -> Quit.
setlocal
cd /d "%~dp0"

set "EXE=%~dp0windowfolk-upstream\.build\out\Products\Debug-windows-x86_64\WindowfolkWin.exe"
if not exist "%EXE%" (
    echo [ERROR] executable not found:
    echo         %EXE%
    echo Build it first, in Git Bash:
    echo         source ./swift-env.sh
    echo         cd windowfolk-upstream ^&^& swift build
    pause
    exit /b 1
)

set "WINDOWFOLK_ASSETS=%~dp0windowfolk-upstream\Assets"
set "WF_EXE=%EXE%"

powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "Start-Process -FilePath $env:WF_EXE -WorkingDirectory (Split-Path $env:WF_EXE) -WindowStyle Hidden"
