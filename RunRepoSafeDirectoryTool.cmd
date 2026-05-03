@echo off
setlocal

set "SCRIPT_DIR=%~dp0"
if "%~1"=="" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%RepoSafeDirectoryTool.ps1"
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%RepoSafeDirectoryTool.ps1" -Repo "%~1"
)

endlocal
