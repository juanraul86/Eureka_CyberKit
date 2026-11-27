@echo off
rem Eureka_CyberKit - asistente para crear el USB de arranque (KaliLive). Pide permiso de administrador.
cd /d "%~dp0"
set S=%~dp0Eureka_CyberKit\USB\Crear-USB-KaliLive.ps1
if not exist "%S%" set S=%~dp0USB\Crear-USB-KaliLive.ps1
if not exist "%S%" set S=%~dp0Crear-USB-KaliLive.ps1
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-NoExit','-File','%S%'"
