<#
.SYNOPSIS
    Crea la memoria USB de arranque con Kali Linux Live (oficial) y persistencia, más el kit de Eureka_CyberKit.
.DESCRIPTION
    1. Descarga la última imagen Live oficial de cdimage.kali.org (reanudable) y la verifica:
       firma GPG de SHA256SUMS con la clave oficial de Kali (huella 827C…C4C5) y huella SHA-256 de la ISO.
    2. La escribe sector a sector en la memoria USB y vuelve a leerla para comprobar que es idéntica.
    3. Con Kali en WSL (lo instala Eureka_CyberKit) añade dos particiones en el espacio libre:
         persistence (ext4)   tus cambios en Kali se conservan entre arranques (menú «Live USB Persistence»)
         CK_KIT      (exFAT)  el kit portable de Windows y la carpeta Evidencias, legible desde Windows y Kali
       Sin WSL deja la memoria lista sin persistencia y explica cómo añadirla desde el propio Kali.
    Arranque: el modo «Live (forensic mode)» de Kali no monta discos ni usa la swap del equipo.
    Arranque seguro: Kali arranca con shim firmado en la mayoría de equipos; si no, desactívalo en la BIOS
    (ten a mano la clave de recuperación de BitLocker: algunos equipos la pedirán al volver).
.PARAMETER Disco
    Número del disco USB (si no se indica, se pregunta). Solo se aceptan discos en bus USB.
.PARAMETER PersistenciaGB
    Tamaño de la partición de persistencia (0 = sin persistencia). Por defecto 8 GB.
.PARAMETER SoloDescargar
    Descarga y verifica la ISO sin tocar ninguna memoria.
.EXAMPLE
    .\Crear-USB-KaliLive.ps1 -SoloDescargar
.EXAMPLE
    .\Crear-USB-KaliLive.ps1 -Disco 4 -PersistenciaGB 16 -Kit E:\KitRed
#>
[CmdletBinding()]
param(
    [int]$Disco = -1,
    [int]$PersistenciaGB = 8,
    [string]$Kit,
    [switch]$SoloDescargar,
    [string]$Iso,              # usar una ISO ya descargada (se verifica igualmente contra SHA256SUMS)
    [switch]$PermitirVirtual   # solo pruebas: admite discos VHD
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
foreach ($m in 'Core', 'Usb', 'Recipes') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
$Host.UI.RawUI.WindowTitle = 'Eureka_CyberKit · USB de arranque con Kali Live'
function Step([string]$T) { Write-Host ''; Write-Host "== $T" -ForegroundColor Cyan }
if (-not $Kit) { $Kit = (Get-CkPrefs).Destination }
if (-not $SoloDescargar -and -not (Test-CkAdmin)) { Write-Host 'Para escribir en la memoria USB hace falta ejecutarlo como administrador (para solo descargar, usa -SoloDescargar).' -ForegroundColor Red; exit 1 }

# 1. Versión oficial y firma
Step 'Consultando la última versión oficial de Kali Live'
$rel = Get-CkKaliRelease
Write-Host "Kali $($rel.Version): $($rel.File)"
$cache = Join-Path (Get-CkFolder Exportaciones) 'Kali'; New-Item -ItemType Directory -Path $cache -Force | Out-Null
Step 'Verificando la firma GPG del índice de huellas'
$sig = Test-CkKaliSignature -Folder $cache
if ($sig -eq 'OK') { Write-Host 'Firma válida: SHA256SUMS está firmado por la clave oficial de Kali.' -ForegroundColor Green }
else { Write-Host 'No hay GnuPG en el equipo (Gpg4win o Git para Windows): solo se comprobará la huella SHA-256 publicada por HTTPS.' -ForegroundColor Yellow }
# Con firma válida, la huella buena es la del SHA256SUMS firmado (no la consultada antes)
if ($sig -eq 'OK') {
    $signed = Get-Content (Join-Path $cache 'SHA256SUMS') -Raw
    $mm = [regex]::Match($signed, "(?m)^([0-9a-f]{64})\s+\*?$([regex]::Escape($rel.File))\s*$")
    if (-not $mm.Success) { throw 'La ISO no figura en el SHA256SUMS firmado.' }
    $rel.Sha256 = $mm.Groups[1].Value
}

# 2. Descarga
if (-not $Iso) { $Iso = Join-Path $cache $rel.File }
if (Test-Path $Iso) { Write-Host "Ya descargada: $Iso" }
else {
    Step "Descargando $($rel.File) (unos 4 GB; si se corta, vuelve a lanzarlo y continúa)"
    Save-CkLargeFile -Url $rel.Url -Path $Iso
}
Step 'Comprobando la huella SHA-256 de la ISO'
$h = (Get-FileHash $Iso -Algorithm SHA256).Hash.ToLowerInvariant()
if ($h -ne $rel.Sha256) { Remove-Item $Iso -Force; throw "La huella no coincide (esperada $($rel.Sha256), obtenida $h). Se ha borrado la descarga." }
Write-Host "Huella correcta: $h" -ForegroundColor Green
if ($SoloDescargar) { exit 0 }

# 3. Memoria USB
Step 'Eligiendo la memoria USB'
$isoLen = (Get-Item $Iso).Length
$need = $isoLen + [long]$PersistenciaGB * 1GB + 1GB
$d = Select-CkUsbDisk -Number $Disco -MinBytes ([Math]::Max(8GB, $need)) -AllowVirtual:$PermitirVirtual
if (-not $d) { exit 1 }
Clear-CkUsbDisk $d
Step 'Escribiendo Kali en la memoria y verificando'
$back = Write-CkRawImage -Image $Iso -Target $d.Number
if ($back -ne $h) { throw "Lo leído de la memoria no coincide con la ISO ($back). Prueba otra memoria o puerto." }
Write-Host 'Escritura verificada: la memoria contiene exactamente la ISO oficial.' -ForegroundColor Green
Update-HostStorageCache

# 4. Persistencia y partición de datos (desde Kali en WSL, que sabe crear ext4)
$wsl = Join-Path $env:SystemRoot 'System32\wsl.exe'
$hasKali = (Test-Path $wsl) -and ((Get-CkWslDistros) -contains 'kali-linux')
if (-not $hasKali) {
    Write-Host ''
    Write-Host 'Sin Kali en WSL no se pueden crear particiones ext4 desde Windows. La memoria ya arranca Kali Live.' -ForegroundColor Yellow
    Write-Host 'Para añadir persistencia: instala «Kali Linux en WSL» desde Eureka_CyberKit y vuelve a lanzar este asistente,' -ForegroundColor Yellow
    Write-Host 'o sigue la guía oficial desde el propio Kali: https://www.kali.org/docs/usb/usb-persistence/' -ForegroundColor Yellow
    exit 0
}
Step 'Creando la persistencia y la partición CK_KIT (Kali en WSL)'
$phys = "\\.\PHYSICALDRIVE$($d.Number)"
& $wsl --mount $phys --bare | Out-Host
if ($LASTEXITCODE -ne 0) { Write-Host 'WSL no pudo acceder a la memoria (necesita WSL 2 y administrador). La memoria arranca igualmente, sin persistencia.' -ForegroundColor Yellow; exit 0 }
try {
    $script = Get-CkKaliPartScript -PersistGB $PersistenciaGB -DiskSize $d.Size
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($script.Replace("`r`n", "`n")))
    $env:WSL_UTF8 = '1'
    $ErrorActionPreference = 'Continue'   # los avisos de mkfs/fdisk llegan por stderr; el resultado se juzga por CK-OK
    $o = & $wsl -d kali-linux -u root --exec bash -c "echo $b64 | base64 -d | bash" 2>&1
    $o | ForEach-Object { Write-Host "  $_" }
    if (-not (@($o) -match '^CK-OK')) { throw 'No se pudieron crear las particiones.' }
}
finally { & $wsl --unmount $phys | Out-Null }

# 5. Kit en CK_KIT
Update-HostStorageCache; Start-Sleep 3
$vol = Get-Partition -DiskNumber $d.Number | Get-Volume -ErrorAction SilentlyContinue | Where-Object FileSystemLabel -eq 'CK_KIT' | Select-Object -First 1
if ($vol -and -not $vol.DriveLetter) { Get-Partition -DiskNumber $d.Number | Where-Object { ($_ | Get-Volume -ErrorAction SilentlyContinue).FileSystemLabel -eq 'CK_KIT' } | Add-PartitionAccessPath -AssignDriveLetter; $vol = Get-Volume -FileSystemLabel CK_KIT }
if ($vol -and $vol.DriveLetter) {
    $data = "$($vol.DriveLetter):"
    Step "Copiando Eureka_CyberKit y el kit a $data"
    & robocopy.exe $root (Join-Path $data 'Eureka_CyberKit') /E /R:1 /W:1 /NFL /NDL /NJH /NJS /XD Config Registros Exportaciones Recetas Dist Tests .git Sandbox-intercambio /XF *.exe | Out-Null
    if ($Kit -and (Test-Path $Kit)) { & robocopy.exe $Kit (Join-Path $data 'Kit') /E /R:1 /W:1 /NFL /NDL /NJH /NJS | Out-Null }
    New-Item -ItemType Directory -Path (Join-Path $data 'Evidencias') -Force | Out-Null
    @"
Eureka_CyberKit · USB de arranque con Kali Live $($rel.Version)
Creado: $(Get-Date -Format 'dd/MM/yyyy HH:mm') · ISO oficial verificada (SHA-256 $h$(if ($sig -eq 'OK') { ', firma GPG de Kali válida' }))
Persistencia: $(if ($PersistenciaGB -gt 0) { "$PersistenciaGB GB (elige «Live USB Persistence» en el menú de arranque)" } else { 'no' })

Modos de arranque útiles:
  Live system (amd64)            uso normal (sin guardar cambios)
  Live USB Persistence           conserva tus cambios en la partición persistence
  Live system (forensic mode)    no monta discos ni usa la swap del equipo: para análisis
Credenciales de Kali Live: usuario kali / contraseña kali (cámbiala si usas persistencia).
"@ | Set-Content (Join-Path $data 'LEEME.txt') -Encoding UTF8
}
else { Write-Host 'No se pudo asignar letra a CK_KIT; copia el kit a mano cuando Windows la muestre.' -ForegroundColor Yellow }
Write-Host ''
Write-Host "Listo: memoria USB $($d.Name) con Kali Live $($rel.Version)$(if ($PersistenciaGB -gt 0) { " y $PersistenciaGB GB de persistencia" })." -ForegroundColor Green
