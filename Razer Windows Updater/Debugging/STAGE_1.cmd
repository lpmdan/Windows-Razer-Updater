@echo off
call "%~dp0..\RUN_WORKFLOW.cmd" stage1
exit /b %ERRORLEVEL%
