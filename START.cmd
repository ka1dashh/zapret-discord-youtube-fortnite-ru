@echo off
setlocal
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"
chcp 65001 >nul
cd /d "%~dp0" || exit /b 1
if not exist "Launcher.ps1" (
 echo Распакуйте весь архив в одну папку.
 pause
 exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Launcher.ps1"
set "rc=%errorlevel%"
pause
exit /b %rc%
