# Core.psm1 - Rutas, versión, registro de actividad y preferencias de Eureka_CyberKit.

$script:Root = Split-Path $PSScriptRoot -Parent
$script:Version = '1.6.0'
$script:LogQueue = $null
$script:Progress = $null

function Get-CkRoot { $script:Root }
function Get-CkVersion { $script:Version }

function Test-CkInstalled {
    <# La versión instalada (Eureka_CyberKit_Setup.exe) deja un archivo instalado.txt junto al código. #>
    Test-Path (Join-Path $script:Root 'instalado.txt')
}

function Get-CkDataRoot {
    <# Dónde se guardan preferencias, registros y el kit portable por defecto:
       - Ejecutable portable: junto al .exe (variable CFG_DATA que fija el lanzador).
       - Versión instalada: %LOCALAPPDATA%\Eureka_CyberKit (Archivos de programa del usuario no es para datos).
       - Carpeta descomprimida o clonada: la propia carpeta de la herramienta. #>
    $d = if ($env:CFG_DATA) { $env:CFG_DATA }
         elseif (Test-CkInstalled) { Join-Path $env:LOCALAPPDATA 'Eureka_CyberKit' }
         else { $script:Root }
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    return $d
}

function Get-CkFolder {
    param([ValidateSet('Config', 'Registros', 'Kit', 'Exportaciones')][string]$Name)
    $p = Join-Path (Get-CkDataRoot) $Name
    if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    return $p
}

function Test-CkAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-CkSha256([Parameter(Mandatory)][string]$Path) {
    <# SHA-256 en mayúsculas con .NET. No usa Get-FileHash: en Windows PowerShell 5.1 es una función de script del módulo
       Utility y, en los hilos de la interfaz, a veces no se encontraba («Get-FileHash no se reconoce»). #>
    $sha = [Security.Cryptography.SHA256]::Create()
    $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try { return ([BitConverter]::ToString($sha.ComputeHash($fs))).Replace('-', '') } finally { $fs.Dispose(); $sha.Dispose() }
}

function Get-CkJson([string]$Name) {
    Get-Content (Join-Path $script:Root "Catalog\$Name") -Raw -Encoding UTF8 | ConvertFrom-Json
}

# ------------------------------------------------------------------ registro de actividad

function Set-CkLogQueue {
    <# En la interfaz, el trabajo en segundo plano envía cada línea a esta cola (y el progreso a la tabla sincronizada). #>
    param($Queue, $Progress)
    $script:LogQueue = $Queue
    $script:Progress = $Progress
}

function Write-CkLog {
    param([string]$Message, [ValidateSet('INFO', 'OK', 'WARN', 'ERROR')][string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date).ToString('HH:mm:ss'), $Level, $Message
    # Con tareas en paralelo varias pueden escribir a la vez: se reintenta si el archivo está ocupado
    $lf = Join-Path (Get-CkFolder Registros) ("cyberkit-{0}.log" -f (Get-Date).ToString('yyyyMMdd'))
    for ($try = 0; $try -lt 5; $try++) { try { Add-Content -Path $lf -Value $line -Encoding UTF8 -ErrorAction Stop; break } catch { Start-Sleep -Milliseconds (20 + 30 * $try) } }
    if ($script:LogQueue) { $script:LogQueue.Enqueue($line); return }
    $color = switch ($Level) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'ERROR' { 'Red' } default { 'Gray' } }
    Write-Host $line -ForegroundColor $color
}

function Set-CkProgress {
    <# Progreso de la descarga actual (0-100, o -1 si no se conoce el tamaño). #>
    param([int]$Percent, [string]$Text)
    if ($script:Progress) { $script:Progress.Percent = $Percent; $script:Progress.Text = $Text }
    elseif ($Text) { Write-Progress -Id 1 -Activity 'Descarga' -Status $Text -PercentComplete ([Math]::Max(0, [Math]::Min(100, $Percent))) }
    else { Write-Progress -Id 1 -Activity 'Descarga' -Completed }
}

function Set-CkEta {
    <# Segundos que faltan para terminar el paso actual (estimación recalculada con el avance real). -1 = desconocido. #>
    param([int]$Seconds)
    if ($script:Progress) { $script:Progress.Eta = $Seconds; $script:Progress.EtaAt = [DateTime]::UtcNow }
}

function Format-CkDuration([double]$Seconds) {
    if ($Seconds -lt 0) { return 'calculando…' }
    $s = [int][Math]::Ceiling($Seconds)
    if ($s -lt 60) { return "$s s" }
    if ($s -lt 3600) { return ('{0} min {1:00} s' -f [int][Math]::Floor($s / 60), ($s % 60)) }
    return ('{0} h {1:00} min' -f [int][Math]::Floor($s / 3600), [int][Math]::Floor(($s % 3600) / 60))
}

# Historial de duraciones y velocidad media de descarga: mejora las estimaciones con cada uso
function Get-CkPerf {
    $p = Join-Path (Get-CkFolder Config) 'rendimiento.json'
    $d = @{ SpeedBps = 0.0; Durations = @{} }
    if (Test-Path $p) {
        try {
            $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
            $d.SpeedBps = [double]$j.SpeedBps
            foreach ($x in $j.Durations.PSObject.Properties) { $d.Durations[$x.Name] = [double]$x.Value }
        }
        catch { }
    }
    return $d
}

function Save-CkPerf {
    param([string]$Key, [double]$Seconds, [double]$SpeedBps = 0)
    try {
        $m = [Threading.Mutex]::new($false, 'Local\Eureka_CyberKit_perf')
        [void]$m.WaitOne(3000)
        try {
            $d = Get-CkPerf
            if ($Key -and $Seconds -gt 0) { $old = $d.Durations[$Key]; $d.Durations[$Key] = $(if ($old) { [Math]::Round(0.5 * $old + 0.5 * $Seconds, 1) } else { [Math]::Round($Seconds, 1) }) }
            if ($SpeedBps -gt 0) { $d.SpeedBps = $(if ($d.SpeedBps -gt 0) { 0.6 * $d.SpeedBps + 0.4 * $SpeedBps } else { $SpeedBps }) }
            ([pscustomobject]@{ SpeedBps = $d.SpeedBps; Durations = [pscustomobject]$d.Durations } | ConvertTo-Json -Depth 3) | Set-Content (Join-Path (Get-CkFolder Config) 'rendimiento.json') -Encoding UTF8
        }
        finally { $m.ReleaseMutex(); $m.Dispose() }
    }
    catch { }
}

function Set-CkOverall {
    <# Avance del lote completo (herramienta n de N). #>
    param([int]$Percent, [string]$Text)
    if ($script:Progress) { $script:Progress.Overall = $Percent; $script:Progress.Item = $Text }
    elseif ($Text) { Write-Progress -Activity 'Eureka_CyberKit' -Status $Text -PercentComplete ([Math]::Max(0, [Math]::Min(100, $Percent))) }
}

function Test-CkCancel {
    return [bool]($script:Progress -and $script:Progress.Cancel)
}

# ------------------------------------------------------------------ preferencias

$script:KitPath = $null
function Set-CkKitPath([string]$Path) { $script:KitPath = $Path }
function Get-CkKitPath {
    <# Carpeta del kit en uso: la elegida en esta sesión (interfaz o -Destino) o, si no, la de las preferencias. #>
    if ($script:KitPath) { return $script:KitPath }
    return (Get-CkPrefs).Destination
}

function Get-CkPrefs {
    $p = Join-Path (Get-CkFolder Config) 'preferencias.json'
    $def = [ordered]@{ Theme = 'System'; Mode = 'Install'; Destination = ''; Profile = 'blue'; Profiles = ''; Simulate = $false; AutoUpdate = $true; AskProfile = $true; Language = '' }
    if (Test-Path $p) {
        try {
            $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @($def.Keys)) { if ($j.PSObject.Properties[$k]) { $def[$k] = $j.$k } }
        }
        catch { }
    }
    if (-not $def.Destination) { $def.Destination = Get-CkFolder Kit }
    return [pscustomobject]$def
}

function Save-CkPrefs {
    param($Prefs)
    try { $Prefs | ConvertTo-Json -Depth 4 | Set-Content (Join-Path (Get-CkFolder Config) 'preferencias.json') -Encoding UTF8 } catch { }
}

function Set-CkOverallSpan {
    <# El paso actual ocupa de $Base a $Base+$Span en la barra general: así avanza también dentro de cada paso. #>
    param([double]$Base, [double]$Span)
    if ($script:Progress) { $script:Progress.OvBase = $Base; $script:Progress.OvSpan = $Span }
}

function Start-CkTimedProgress {
    <# Avance estimado por tiempo para pasos que no informan de su progreso (desinstaladores silenciosos, winget
       uninstall). Usa la duración aprendida ($Seconds); no pasa del 95 % hasta que el paso termina de verdad
       (Stop-CkTimedProgress pone el 100 %). En la interfaz va en un runspace; en consola, con Write-Progress. #>
    param([string]$Label, [double]$Seconds = 30)
    $Seconds = [Math]::Max(3, $Seconds)
    $st = [hashtable]::Synchronized(@{ Stop = $false; Label = $Label; Seconds = $Seconds; Start = [DateTime]::UtcNow; P = $script:Progress })
    if (-not $script:Progress) { return @{ State = $st; PS = $null } }
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
            param($s)
            while (-not $s.Stop) {
                $el = ([DateTime]::UtcNow - $s.Start).TotalSeconds
                $pct = [int][Math]::Min(95, 100 * $el / $s.Seconds)
                $p = $s.P
                $p.Percent = $pct
                $p.Text = $(if ($pct -ge 95) { "$($s.Label) · $pct % · terminando…" } else { "$($s.Label) · $pct %" })
                $p.Eta = [int][Math]::Max(1, $s.Seconds - $el); $p.EtaAt = [DateTime]::UtcNow
                if ($p.ContainsKey('OvSpan') -and $p.OvSpan -gt 0) { $p.Overall = [int]($p.OvBase + $p.OvSpan * $pct / 100) }
                Start-Sleep -Milliseconds 400
            }
        }).AddArgument($st)
    return @{ State = $st; PS = $ps; Handle = $ps.BeginInvoke() }
}

function Update-CkTimedProgress($Timer) {
    <# En consola (sin interfaz) se llama desde los bucles de espera para pintar la barra. #>
    if (-not $Timer -or $Timer.PS) { return }
    $s = $Timer.State; $el = ([DateTime]::UtcNow - $s.Start).TotalSeconds
    $pct = [int][Math]::Min(95, 100 * $el / $s.Seconds)
    Write-Progress -Id 1 -Activity $s.Label -Status $(if ($pct -ge 95) { "$pct % · terminando…" } else { "$pct % · queda $(Format-CkDuration ([Math]::Max(1, $s.Seconds - $el)))" }) -PercentComplete $pct
}

function Stop-CkTimedProgress($Timer, [switch]$Done) {
    if (-not $Timer) { return }
    $Timer.State.Stop = $true
    if ($Timer.PS) { try { [void]$Timer.PS.EndInvoke($Timer.Handle) } catch { }; $Timer.PS.Dispose() } else { Write-Progress -Id 1 -Activity $Timer.State.Label -Completed }
    $p = $Timer.State.P
    if ($p) {
        if ($Done) { $p.Percent = 100; $p.Text = "$($Timer.State.Label) · 100 %"; if ($p.ContainsKey('OvSpan') -and $p.OvSpan -gt 0) { $p.Overall = [int]($p.OvBase + $p.OvSpan) } }
        $p.Eta = -1
    }
}

Export-ModuleMember -Function *-Ck*
