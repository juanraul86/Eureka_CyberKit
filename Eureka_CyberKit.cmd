@echo off
rem ============================================================
rem  Eureka_CyberKit - lanzador (no necesita administrador)
rem  Doble clic: interfaz grafica.
rem  Con parametros: se pasan a Eureka_CyberKit.ps1, por ejemplo
rem     Eureka_CyberKit.cmd -SinInterfaz -Listar
rem     Eureka_CyberKit.cmd -SinInterfaz -Perfil malware -Modo Portable -Destino E:\Kit
rem  Los programas del sistema se llaman con su ruta completa para que
rem  un archivo con el mismo nombre en esta carpeta nunca se ejecute.
rem ============================================================
setlocal
set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
rem  Directiva de ejecucion solo para este proceso (variable documentada), sin «-ExecutionPolicy Bypass» en la orden
set "PSExecutionPolicyPreference=Bypass"
cd /d "%SystemRoot%\System32"
if "%~1"=="" (
    "%PSEXE%" -NoProfile -STA -File "%~dp0Eureka_CyberKit.ps1" -OcultarConsola
) else (
    "%PSEXE%" -NoProfile -STA -File "%~dp0Eureka_CyberKit.ps1" %*
)
exit /b %errorlevel%
