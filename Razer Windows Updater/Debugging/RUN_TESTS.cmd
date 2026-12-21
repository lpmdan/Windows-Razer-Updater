@echo off
setlocal EnableExtensions DisableDelayedExpansion
title RAZER  //  Bench checks
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "LIVE="
if /i "%~1"=="live" set "LIVE=-Live"
if not "%~1"=="" if not defined LIVE (
    echo Usage: RUN_TESTS.cmd [live]
    exit /b 2
)
echo.
echo   ///  R A Z E R    /    BENCH CHECKS
echo   No Windows installation, servicing, cleanup or restart.
echo.
for %%T in (WORKFLOW FEATURE UPDATES SESSION STORE MAINTENANCE PROGRESS ONLINE ISO RECOVERY ACTIVATION) do (
    "%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0TEST_%%T.ps1"
    if errorlevel 1 goto failed
)
for %%T in (CATALOG TRANSFER) do (
    "%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0TEST_%%T.ps1" %LIVE%
    if errorlevel 1 goto failed
)
if defined LIVE (
    "%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0TEST_REFRESH_LIVE.ps1" -Live
    if errorlevel 1 goto failed
)
echo.
echo   PASS  All requested suites passed.
if "%~1"=="" pause
exit /b 0
:failed
echo.
echo   STOP  A test failed. Keep the message above for review.
if "%~1"=="" pause
exit /b 1
