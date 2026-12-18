@echo off
setlocal EnableExtensions DisableDelayedExpansion
title RAZER  //  Windows and .NET updates
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "MODE="
if /i "%~1"=="status" set "MODE=-Status"
if /i "%~1"=="verify" set "MODE=-Verify"
if /i "%~1"=="demo" set "MODE=-Demo"
if not "%~1"=="" if not defined MODE (
    echo Usage: POST_UPDATES.cmd [status ^| verify ^| demo]
    exit /b 2
)
"%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0POST_UPDATES\Update-Windows.ps1" %MODE%
set "RC=%ERRORLEVEL%"
echo.
echo Press a key to return to the prompt.
pause >nul
exit /b %RC%
