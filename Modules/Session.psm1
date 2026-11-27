# Session.psm1 - Instalaciones temporales y sesión desechable en Windows Sandbox.
#  - Sesión temporal: lo que se instala con la casilla activada (y no estaba antes) se anota en
#    Config\sesion-temporal.json en cuanto termina cada instalación, y se desinstala al cerrar Eureka_CyberKit.
#    Si la aplicación se cierra de golpe, el registro sobrevive y se ofrece limpiar al abrirla de nuevo.
#  - Sandbox: abre Eureka_CyberKit dentro de Windows Sandbox; todo lo que se instale allí desaparece al cerrarlo.

function Get-CkTempFile { Join-Path (Get-CkFolder Config) 'sesion-temporal.json' }

function Get-CkTempItems {
    $f = Get-CkTempFile
    if (-not (Test-Path $f)) { return @() }
    try { return @((Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json).items | Where-Object { $_ -and $_.id }) } catch { return @() }
}

function Save-CkTempItems([object[]]$Items) {
    $f = Get-CkTempFile
    $m = [Threading.Mutex]::new($false, 'Local\Eureka_CyberKit_temp')
    [void]$m.WaitOne(5000)
    try {
        if (-not $Items -or @($Items).Count -eq 0) { Remove-Item $f -Force -ErrorAction SilentlyContinue; return }
        ([pscustomobject]@{ updated = (Get-Date).ToString('s'); items = @($Items) } | ConvertTo-Json -Depth 4) | Set-Content $f -Encoding UTF8
    }
    finally { $m.ReleaseMutex(); $m.Dispose() }
}

function Test-CkTempEligible {
    <# Qué se puede instalar de forma temporal: paquetes de winget/Store, módulos de PowerShell y las descargas al kit
       que hace el modo instalable cuando no hay instalador. WSL/Kali, características de Windows y recetas no. #>
    param([Parameter(Mandatory)]$Tool)
    $i = $Tool.install
    if ($i -and $i.type -in 'winget', 'msstore', 'psgallery') { return $true }
    if ((-not $i -or $i.type -eq 'page') -and $Tool.portable -and $Tool.portable.type -ne 'page') { return $true }
    return $false
}

function Test-CkTempPermanent {
    <# Lo que sí cambia el equipo y no puede deshacerse al cerrar (para avisar antes): no incluye webs ni la revisión. #>
    param([Parameter(Mandatory)]$Tool)
    if (Test-CkTempEligible $Tool) { return $false }
    $i = $Tool.install
    if (-not $i -or $i.type -eq 'page') { return $false }
    if ($i.type -eq 'recipe' -and $i.recipe -eq 'security-check') { return $false }
    return $true
}

function Add-CkTempItem {
    param([Parameter(Mandatory)]$Tool, [string]$Destination)
    $i = $Tool.install
    $kind = if ($i -and $i.type -in 'winget', 'msstore', 'psgallery') { 'install' } else { 'portable' }
    $items = @(Get-CkTempItems | Where-Object { $_.id -ne $Tool.id })
    $items += [pscustomobject]@{ id = $Tool.id; name = $Tool.name; kind = $kind; destination = $(if ($kind -eq 'portable') { $Destination } else { '' }); added = (Get-Date).ToString('s') }
    Save-CkTempItems $items
}

function Get-CkTempEstimate {
    <# Segundos estimados para quitar un elemento (historial de desinstalaciones o 30 s; 3 s para el kit). #>
    param($Item)
    if ($Item.kind -eq 'portable') { return 3 }
    $p = Get-CkPerf
    $d = $p.Durations["uninstall:$($Item.id)"]
    if ($d) { return [double]$d }
    return 30
}

function Invoke-CkTempCleanup {
    <# Desinstala o borra todo lo anotado como temporal. Devuelve los resultados; lo que falla queda anotado. #>
    param([Parameter(Mandatory)]$Catalog, [switch]$Simulate)
    $items = @(Get-CkTempItems)
    if (-not $items) { Write-CkLog 'No hay instalaciones temporales pendientes.'; return @() }
    $total = ($items | ForEach-Object { Get-CkTempEstimate $_ } | Measure-Object -Sum).Sum
    Write-CkLog ("Eliminando {0} instalación(es) temporal(es), tiempo estimado {1}…" -f $items.Count, (Format-CkDuration $total))
    $res = @(); $n = 0
    foreach ($it in $items) {
        if (Test-CkCancel) { Write-CkLog 'Limpieza interrumpida: lo que falta se ofrecerá al abrir de nuevo.' WARN; break }
        $n++
        $t = $Catalog.ById[$it.id]
        if (-not $t) { Remove-CkTempOne $it.id; continue }
        $rest = ($items | Select-Object -Skip ($n - 1) | ForEach-Object { Get-CkTempEstimate $_ } | Measure-Object -Sum).Sum
        Set-CkOverall ([int](100 * ($n - 1) / $items.Count)) ("Eliminando {0} de {1}: {2} · todo en {3}" -f $n, $items.Count, $t.name, (Format-CkDuration $rest))
        Set-CkEta ([int](Get-CkTempEstimate $it))
        Set-CkOverallSpan (100.0 * ($n - 1) / $items.Count) (100.0 / $items.Count)   # la barra general avanza también dentro de cada programa
        $t0 = [DateTime]::UtcNow
        if ($Simulate) { Write-CkLog "[simulación] quitar $($t.name) ($($it.kind))"; $res += New-CkResult $t 'Simulada' 'temporal'; continue }
        try {
            if ($it.kind -eq 'portable') {
                Remove-CkPortable -Destination $it.destination -Id $it.id
                Write-CkLog "$($t.name): borrada del kit (temporal)." OK
                $r = New-CkResult $t 'OK' 'borrada del kit'
            }
            else { $r = Uninstall-CkTool -Tool $t }
        }
        catch { $r = New-CkResult $t 'Error' $_.Exception.Message; Write-CkLog "$($t.name): $($_.Exception.Message)" ERROR }
        $okUninstall = $r.Status -eq 'OK' -or ($r.Message -match 'no se encuentra|No installed package|no está instalad')
        if ($okUninstall) {
            Remove-CkTempOne $it.id
            if ($it.kind -eq 'install') { Save-CkPerf -Key "uninstall:$($it.id)" -Seconds ([DateTime]::UtcNow - $t0).TotalSeconds }
        }
        $res += $r
    }
    Set-CkEta -1; Set-CkOverallSpan 0 0
    if ($Simulate) { Write-CkLog ("[simulación] Se quitarían {0} instalación(es) temporal(es); el registro no cambia." -f @($res).Count) OK; return $res }
    $left = @(Get-CkTempItems).Count
    Write-CkLog ("Limpieza terminada: {0} eliminadas{1}." -f @($res | Where-Object Status -in 'OK', 'Simulada').Count, $(if ($left) { ", $left pendientes (se ofrecerán al abrir de nuevo)" } else { '' })) $(if ($left) { 'WARN' } else { 'OK' })
    return $res
}

function Remove-CkTempOne([string]$Id) { Save-CkTempItems @(Get-CkTempItems | Where-Object { $_.id -ne $Id }) }

function Clear-CkTempItems { Save-CkTempItems @() }

# ------------------------------------------------------------------ Windows Sandbox

function Test-CkSandboxAvailable { Test-Path (Join-Path $env:SystemRoot 'System32\WindowsSandbox.exe') }

function New-CkSandboxSession {
    <# Crea el .wsb que abre Eureka_CyberKit dentro de Windows Sandbox: el programa en solo lectura, con red (para
       descargar), una carpeta «Intercambio» con escritura para sacar informes, y winget preparado al arrancar
       (el Sandbox no lo trae). Devuelve la ruta del .wsb. #>
    $root = Get-CkRoot
    $dir = Join-Path (Get-CkDataRoot) 'Recetas\Sandbox-sesion'
    $swap = Join-Path (Get-CkDataRoot) 'Sandbox-intercambio'
    foreach ($d in $dir, $swap) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }
    # Copia del programa (unos cientos de KB): la versión portable se ejecuta desde una carpeta temporal que se
    # borra al cerrar, y el Sandbox debe seguir funcionando aunque cierres Eureka_CyberKit en tu equipo.
    $prog = Join-Path $dir 'programa'
    Remove-CkTree $prog
    $rc = Join-Path $env:SystemRoot 'System32\robocopy.exe'
    & $rc $root $prog /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XD Config Registros Kit Exportaciones Recetas Dist Tests '.git' 'Build' 'Eureka_CyberKit_Datos' 'Sandbox-intercambio' /XF '*.log' 'instalado.txt' 2>&1 | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "No se pudo preparar la copia del programa para el Sandbox (robocopy $LASTEXITCODE)." }
    $root = $prog
    $boot = @'
# Arranque de Eureka_CyberKit dentro de Windows Sandbox (generado por Eureka_CyberKit)
$Host.UI.RawUI.WindowTitle = 'Eureka_CyberKit · preparando el Sandbox'
try { Start-Transcript -Path ('C:\Intercambio\arranque-sandbox-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss')) | Out-Null } catch { }
$env:CFG_DATA = 'C:\CyberKitDatos'
New-Item -ItemType Directory -Path $env:CFG_DATA -Force | Out-Null
Write-Host 'Eureka_CyberKit en Windows Sandbox: todo lo que instales aquí desaparece al cerrar esta ventana.' -ForegroundColor Cyan
Write-Host 'Las carpetas C:\Intercambio (escritura) y C:\CyberKit (programa, solo lectura) vienen de tu equipo.' -ForegroundColor Cyan
if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
    Write-Host 'Preparando winget (el Sandbox no lo incluye; tarda 1-3 minutos)...' -ForegroundColor Yellow
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
        Install-Module -Name Microsoft.WinGet.Client -Force -Repository PSGallery | Out-Null
        Repair-WinGetPackageManager -AllUsers -Latest | Out-Null
        Write-Host 'winget listo.' -ForegroundColor Green
    }
    catch { Write-Host "No se pudo preparar winget: $($_.Exception.Message). El modo portable funciona igualmente." -ForegroundColor Red }
}
'{ "AskProfile": true, "AutoUpdate": false }' | Set-Content (Join-Path (New-Item -ItemType Directory -Path "$env:CFG_DATA\Config" -Force).FullName 'preferencias.json') -Encoding UTF8
Write-Host ('winget: ' + $(if (Get-Command winget.exe -ErrorAction SilentlyContinue) { (& winget.exe --version) } else { 'no disponible' }))
Write-Host 'Abriendo Eureka_CyberKit…'
try { Stop-Transcript | Out-Null } catch { }
& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -STA -File 'C:\CyberKit\Eureka_CyberKit.ps1'
'@
    Set-Content -Path (Join-Path $dir 'arranque.ps1') -Value $boot -Encoding UTF8
    $enc = { param($s) [Security.SecurityElement]::Escape($s) }
    $wsb = @"
<Configuration>
  <Networking>Enable</Networking>
  <ClipboardRedirection>Enable</ClipboardRedirection>
  <AudioInput>Disable</AudioInput>
  <VideoInput>Disable</VideoInput>
  <PrinterRedirection>Disable</PrinterRedirection>
  <MemoryInMB>4096</MemoryInMB>
  <MappedFolders>
    <MappedFolder><HostFolder>$(& $enc $root)</HostFolder><SandboxFolder>C:\CyberKit</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder>
    <MappedFolder><HostFolder>$(& $enc $dir)</HostFolder><SandboxFolder>C:\CyberKitArranque</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder>
    <MappedFolder><HostFolder>$(& $enc $swap)</HostFolder><SandboxFolder>C:\Intercambio</SandboxFolder><ReadOnly>false</ReadOnly></MappedFolder>
  </MappedFolders>
  <LogonCommand><Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\CyberKitArranque\arranque.ps1</Command></LogonCommand>
</Configuration>
"@
    $f = Join-Path $dir 'Eureka_CyberKit-Sandbox.wsb'
    Set-Content -Path $f -Value $wsb -Encoding UTF8
    return [pscustomobject]@{ Wsb = $f; Exchange = $swap; Boot = (Join-Path $dir 'arranque.ps1') }
}

Export-ModuleMember -Function Test-CkTempPermanent, Get-CkTempItems, Save-CkTempItems, Test-CkTempEligible, Add-CkTempItem, Get-CkTempEstimate, Invoke-CkTempCleanup, Remove-CkTempOne, Clear-CkTempItems, Test-CkSandboxAvailable, New-CkSandboxSession
