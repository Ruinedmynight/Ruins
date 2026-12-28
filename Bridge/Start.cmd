@echo off
setlocal
cd /d "%~dp0"
echo Ruins Bridge 1.0 - use only with trusted plugins on a private network.
set /p RUINS_IP=Enter your PC's private IPv4 address: 
powershell.exe -NoProfile -Command "if($env:RUINS_IP -notmatch '^\d{1,3}(\.\d{1,3}){3}$'){exit 1}; java '-Dfile.encoding=UTF-8' -jar RuinsBridge.jar $env:RUINS_IP"
pause
