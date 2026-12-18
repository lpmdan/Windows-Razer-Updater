@echo off
setlocal EnableExtensions DisableDelayedExpansion
title RAZER  //  USB maintenance
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "MODE=Menu"
if /i "%~1"=="check" set "MODE=Check"
if /i "%~1"=="refresh" set "MODE=Refresh"
if /i "%~1"=="verify" set "MODE=Verify"
if /i "%~1"=="demo" set "MODE=Demo"
if not "%~1"=="" if "%MODE%"=="Menu" (
    echo Usage: UPDATE_USB.cmd [check ^| refresh ^| verify ^| demo]
    exit /b 2
)
"%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0MAINTENANCE\Update-Usb.ps1" -Mode %MODE%
set "RC=%ERRORLEVEL%"
if "%MODE%"=="Menu" (
    echo.
    echo Press a key to return to the prompt.
    pause >nul
)
exit /b %RC%
