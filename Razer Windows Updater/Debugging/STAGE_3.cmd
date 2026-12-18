@echo off
call "%~dp0..\RUN_WORKFLOW.cmd" stage3
exit /b %ERRORLEVEL%
