@echo off
call "%~dp0..\RUN_WORKFLOW.cmd" status
exit /b %ERRORLEVEL%
