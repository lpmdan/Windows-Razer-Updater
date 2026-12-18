@echo off
call "%~dp0..\RUN_WORKFLOW.cmd" stage2
exit /b %ERRORLEVEL%
