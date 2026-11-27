@echo off
rem Eureka_CyberKit - asistente para crear el USB de arranque (WindowsPE). Pide permiso de administrador.
cd /d "%~dp0"
set S=%~dp0Eureka_CyberKit\USB\Crear-USB-WindowsPE.ps1
if not exist "%S%" set S=%~dp0USB\Crear-USB-WindowsPE.ps1
if not exist "%S%" set S=%~dp0Crear-USB-WindowsPE.ps1
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-NoExit','-File','%S%'"
