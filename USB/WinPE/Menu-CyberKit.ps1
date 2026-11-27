<#
.SYNOPSIS
    Menú de Eureka_CyberKit dentro de Windows PE (USB de arranque).
.DESCRIPTION
    Pensado para respuesta a incidentes y análisis forense sin arrancar el Windows del equipo:
    - Los discos internos arrancan desconectados (directiva SAN OfflineAll) y se conectan en SOLO LECTURA.
    - Todo lo que haces queda anotado con fecha y hora en Evidencias\registro-<fecha>.txt (cadena de custodia).
#>
$ErrorActionPreference = 'Continue'
$Host.UI.RawUI.WindowTitle = 'Eureka_CyberKit · Windows PE'
$usb = Get-Volume -ErrorAction SilentlyContinue | Where-Object FileSystemLabel -eq 'CK_KIT' | Select-Object -First 1
$data = if ($usb -and $usb.DriveLetter) { "$($usb.DriveLetter):" } else { $null }
$kit = if ($data -and (Test-Path "$data\Kit")) { "$data\Kit" } else { $null }
$ev = if ($data) { "$data\Evidencias" } else { 'X:\Evidencias' }
New-Item -ItemType Directory -Path $ev -Force | Out-Null
$log = Join-Path $ev ("registro-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

function Log([string]$T) { $l = "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $T; Add-Content -Path $log -Value $l -Encoding UTF8 }
function Pause0 { [void](Read-Host 'Pulsa Intro para volver al menú') }
function Invoke-Diskpart([string[]]$Lines) { $f = Join-Path $env:TEMP 'ck-dp.txt'; $Lines | Set-Content $f -Encoding ASCII; diskpart.exe /s $f; Remove-Item $f -ErrorAction SilentlyContinue }

function Show-Disks {
    Get-Disk | Sort-Object Number | Format-Table Number, FriendlyName, BusType, @{ n = 'GB'; e = { [Math]::Round($_.Size / 1GB, 1) } }, OperationalStatus, IsReadOnly, @{ n = 'Arranque'; e = { if ($_.IsBoot) { 'sí' } } } -AutoSize | Out-Host
}

function Connect-Disk([bool]$Write) {
    Show-Disks
    $n = Read-Host 'Número del disco'
    if ($n -notmatch '^\d+$') { return }
    $d = Get-Disk -Number ([int]$n) -ErrorAction SilentlyContinue
    if (-not $d) { Write-Host 'No existe.' -ForegroundColor Red; return }
    if ($Write) {
        Write-Host 'Con escritura SOLO para el disco de destino de evidencias, nunca para el disco analizado.' -ForegroundColor Yellow
        if ((Read-Host 'Escribe ESCRIBIR para confirmar') -cne 'ESCRIBIR') { return }
        Invoke-Diskpart @("select disk $n", 'attributes disk clear readonly', 'online disk noerr')
        Log "Disco $n ($($d.FriendlyName), $([Math]::Round($d.Size/1GB,1)) GB, serie $($d.SerialNumber)) conectado CON ESCRITURA"
    }
    else {
        Invoke-Diskpart @("select disk $n", 'attributes disk set readonly', 'online disk noerr')
        Log "Disco $n ($($d.FriendlyName), $([Math]::Round($d.Size/1GB,1)) GB, serie $($d.SerialNumber)) conectado en SOLO LECTURA"
    }
    Start-Sleep 2
    Get-Partition -DiskNumber $n -ErrorAction SilentlyContinue | Get-Volume -ErrorAction SilentlyContinue | Format-Table DriveLetter, FileSystemLabel, FileSystem, @{ n = 'GB'; e = { [Math]::Round($_.Size / 1GB, 1) } } -AutoSize | Out-Host
    Write-Host 'Si un volumen está cifrado con BitLocker, usa la opción 4 para desbloquearlo.' -ForegroundColor DarkGray
}

function Get-KitTools {
    if (-not $kit) { return @() }
    $m = Join-Path $kit 'Eureka_CyberKit-portables.json'
    if (-not (Test-Path $m)) { return @() }
    @((Get-Content $m -Raw -Encoding UTF8 | ConvertFrom-Json).tools | Where-Object { $_.exe } | ForEach-Object {
            $p = @((Join-Path $kit $_.exe), (Join-Path (Join-Path $kit $_.id) $_.exe)) | Where-Object { Test-Path $_ } | Select-Object -First 1
            if ($p) { [pscustomobject]@{ Name = $_.name; Version = $_.version; Path = $p } }
        })
}

function Open-KitTool {
    $t = @(Get-KitTools)
    if (-not $t) { Write-Host 'No hay herramientas con ejecutable en la carpeta Kit de la memoria.' -ForegroundColor Yellow; return }
    for ($i = 0; $i -lt $t.Count; $i++) { Write-Host ("{0,3}. {1} {2}" -f ($i + 1), $t[$i].Name, $t[$i].Version) }
    Write-Host 'Nota: Windows PE no tiene escritorio completo; las herramientas de consola y muchas gráficas sencillas funcionan.' -ForegroundColor DarkGray
    $n = Read-Host 'Número'
    if ($n -match '^\d+$' -and [int]$n -ge 1 -and [int]$n -le $t.Count) { $x = $t[[int]$n - 1]; Log "Ejecutada $($x.Name) $($x.Version) ($($x.Path))"; Start-Process $x.Path -WorkingDirectory (Split-Path $x.Path) }
}

function Get-Hash {
    $p = Read-Host 'Ruta del archivo (o \\.\PhysicalDriveN para un disco completo)'
    if (-not $p) { return }
    Write-Host 'Calculando SHA-256… (un disco completo puede tardar mucho)'
    $t0 = Get-Date
    try {
        if ($p -match '^\\\\\.\\PhysicalDrive(\d+)$') {
            $mod = if ($data) { "$data\Eureka_CyberKit\Modules\Usb.psm1" } else { $null }
            if (-not ($mod -and (Test-Path $mod))) { throw 'Falta el módulo Usb.psm1 en la memoria.' }
            Import-Module $mod -Force -DisableNameChecking; Initialize-CkRawIo
            $s = [CyberKit.RawDisk]::Open([int]$Matches[1], $false); $sha = [Security.Cryptography.SHA256]::Create()
            try { $h = ([BitConverter]::ToString($sha.ComputeHash($s)) -replace '-', '') } finally { $s.Dispose() }
        }
        else { $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
        Write-Host "SHA-256: $h" -ForegroundColor Green
        Log "SHA-256 de $p = $h (tardó $([int]((Get-Date) - $t0).TotalSeconds) s)"
    }
    catch { Write-Host $_.Exception.Message -ForegroundColor Red }
}

function Unlock-BitLocker {
    manage-bde -status | Out-Host
    $v = Read-Host 'Letra del volumen cifrado (p. ej. D)'
    if ($v -notmatch '^[A-Za-z]$') { return }
    $k = Read-Host 'Clave de recuperación de 48 dígitos (no se guarda en el registro)'
    manage-bde -unlock "$($v):" -RecoveryPassword $k | Out-Host
    Log "Intento de desbloqueo BitLocker en $($v): (la clave no se anota)"
}

Log "Inicio de sesión en Windows PE · equipo $env:COMPUTERNAME · USB $data"
while ($true) {
    Clear-Host
    Write-Host '  ╔══════════════════════════════════════════════════════╗' -ForegroundColor Cyan
    Write-Host '  ║   Eureka_CyberKit · Windows PE (USB de arranque)     ║' -ForegroundColor Cyan
    Write-Host '  ╚══════════════════════════════════════════════════════╝' -ForegroundColor Cyan
    Write-Host "  Memoria: $(if ($data) { $data } else { 'no encontrada' })   Kit: $(@(Get-KitTools).Count) herramientas   Registro: $log"
    Write-Host ''
    Write-Host '   1. Herramientas del kit'
    Write-Host '   2. Ver discos'
    Write-Host '   3. Conectar un disco en SOLO LECTURA (para analizarlo)'
    Write-Host '   4. Desbloquear un volumen BitLocker'
    Write-Host '   5. Huella SHA-256 de un archivo o disco'
    Write-Host '   6. Conectar un disco CON ESCRITURA (destino de evidencias)'
    Write-Host '   7. Añadir una nota al registro'
    Write-Host '   8. PowerShell        9. Símbolo del sistema'
    Write-Host '   R. Reiniciar         A. Apagar'
    Write-Host ''
    switch ((Read-Host '  Opción').Trim().ToUpperInvariant()) {
        '1' { Open-KitTool; Pause0 }
        '2' { Show-Disks; Pause0 }
        '3' { Connect-Disk $false; Pause0 }
        '4' { Unlock-BitLocker; Pause0 }
        '5' { Get-Hash; Pause0 }
        '6' { Connect-Disk $true; Pause0 }
        '7' { $n = Read-Host 'Nota'; if ($n) { Log "NOTA: $n" } }
        '8' { Log 'Abre PowerShell'; Start-Process powershell.exe -ArgumentList '-NoExit', '-NoProfile' }
        '9' { Log 'Abre cmd'; Start-Process cmd.exe }
        'R' { Log 'Reinicio'; wpeutil reboot }
        'A' { Log 'Apagado'; wpeutil shutdown }
    }
}
