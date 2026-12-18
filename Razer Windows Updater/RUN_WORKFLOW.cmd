@echo off
setlocal EnableExtensions DisableDelayedExpansion
title RAZER  //  Windows upgrade bench
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "ENGINE=%~dp0ENGINE\Razer-4StepWorkflow.ps1"
set "RC=2"
set "MODE="
if /i "%~1"=="manual" set "MODE=-Manual"
if /i "%~1"=="iso" set "MODE=-IsoOnly"
if /i "%~1"=="status" set "MODE=-Status"
if /i "%~1"=="demo" set "MODE=-Demo"
for %%S in (1 2 3 4) do if /i "%~1"=="stage%%S" set "MODE=-Stage %%S"
if not "%~1"=="" if not defined MODE (
    echo Usage: RUN_WORKFLOW.cmd [manual ^| iso ^| status ^| demo ^| stage1 ^| stage2 ^| stage3 ^| stage4]
    goto finish
)
if not exist "%PS%" (
    echo STOP - Native Windows PowerShell was not found.
    goto finish
)
if not exist "%ENGINE%" (
    echo STOP - Copy the complete ENGINE folder to this drive.
    goto finish
)
"%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%ENGINE%" %MODE%
set "RC=%ERRORLEVEL%"
:finish
echo.
echo Press a key to return to the prompt.
pause >nul
exit /b %RC%
