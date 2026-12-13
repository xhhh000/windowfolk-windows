@echo off
rem Launch the ported Windowfolk (Swift build), NOT the early PowerShell prototype.
rem Arguments are passed through, e.g.:  run-app.cmd --probe
setlocal
cd /d "%~dp0"

set "EXE=%~dp0windowfolk-upstream\.build\out\Products\Debug-windows-x86_64\WindowfolkWin.exe"
if not exist "%EXE%" (
    echo [ERROR] executable not found:
    echo         %EXE%
    echo.
    echo Build it first, in Git Bash:
    echo         source ./swift-env.sh
    echo         cd windowfolk-upstream ^&^& swift build
    pause
    exit /b 1
)

rem Artwork is not copied into .build; point the app at it,
rem otherwise every sprite falls back to a placeholder.
set "WINDOWFOLK_ASSETS=%~dp0windowfolk-upstream\Assets"

"%EXE%" %*
