<#
.SYNOPSIS
    Crea la memoria USB de arranque de Eureka_CyberKit con Windows PE (sin pasar por el Windows del equipo).
.DESCRIPTION
    Construye en ESTE equipo una imagen de Windows PE con PowerShell, WMI, almacenamiento y BitLocker, le añade el
    menú de Eureka_CyberKit y la escribe en una memoria USB con dos particiones:
      CK_ARRANQUE (FAT32, 2 GB)  arranque UEFI y BIOS
      CK_KIT      (NTFS, resto)  el programa, tu kit portable y la carpeta Evidencias
    Windows PE no se puede redistribuir: por eso cada usuario lo genera con el Windows ADK oficial de Microsoft.

    Seguridad forense: los discos internos arrancan DESCONECTADOS (directiva SAN «OfflineAll»); el menú permite
    conectarlos en solo lectura. Arranque seguro: con ADK 10.1.26100.2454 o posterior se usa el gestor de arranque
    firmado con la CA de 2023 (/bootex); el certificado de 2011 caducó en octubre de 2026.

    Necesita: administrador, Windows ADK + complemento WinPE (si faltan, se ofrecen con winget), 8 GB de USB.
.PARAMETER Disco
    Número del disco USB (si no se indica, se pregunta). Solo se aceptan discos en bus USB.
.PARAMETER SoloIso
    Solo genera la imagen ISO (para máquinas virtuales o Rufus); no toca ninguna memoria.
.PARAMETER Kit
    Carpeta del kit portable que se copiará a CK_KIT (por defecto, la de tus preferencias).
.EXAMPLE
    .\Crear-USB-WindowsPE.ps1 -SoloIso
.EXAMPLE
    .\Crear-USB-WindowsPE.ps1 -Disco 4 -Kit E:\KitBlue
#>
[CmdletBinding()]
param(
    [int]$Disco = -1,
    [switch]$SoloIso,
    [string]$Iso,
    [string]$Kit,
    [string]$Trabajo = (Join-Path $env:SystemDrive 'CK_WinPE'),
    [switch]$Forzar2011,
    [switch]$InstalarAdk,       # instala el ADK y Windows PE si faltan, sin preguntar
    [switch]$PermitirVirtual,  # solo pruebas: admite discos VHD
    [switch]$ConfirmadoPrueba  # solo pruebas y solo junto a -PermitirVirtual con un disco VHD: no pregunta BORRAR
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
foreach ($m in 'Core', 'Usb', 'Portable') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
$Host.UI.RawUI.WindowTitle = 'Eureka_CyberKit · USB de arranque con Windows PE'
function Step([string]$T) { Write-Host ''; Write-Host "== $T" -ForegroundColor Cyan }

if (-not (Test-CkAdmin)) { Write-Host 'Hace falta ejecutarlo como administrador (DISM y el formateo del USB lo exigen).' -ForegroundColor Red; exit 1 }
if (-not $Iso) { $Iso = Join-Path (Get-CkFolder Exportaciones) 'Eureka_CyberKit_WinPE.iso' }
if (-not $Kit) { $Kit = (Get-CkPrefs).Destination }

# 1. Windows ADK
Step 'Comprobando el Windows ADK'
$adk = Get-CkAdk
if (-not $adk.Present -or -not $adk.PEPresent) {
    Write-Host 'Falta el Windows ADK o su complemento Windows PE (descarga oficial de Microsoft, unos 4 GB).' -ForegroundColor Yellow
    if (-not $InstalarAdk -and (Read-Host '¿Instalarlos ahora con winget? (S/N)') -notmatch '^[sS]') { exit 1 }
    # Solo lo necesario (opciones oficiales de adksetup/adkwinpesetup): con las opciones por defecto de winget el ADK
    # falla con 0x80070057 en algunos equipos y además instala componentes que no hacen falta.
    foreach ($pk in @(@('Microsoft.WindowsADK', 'OptionId.DeploymentTools'), @('Microsoft.WindowsADK.WinPEAddon', 'OptionId.WindowsPreinstallationEnvironment'))) {
        $id = $pk[0]; Write-Host "Instalando $id…"
        & winget install --id $id --exact --source winget --accept-package-agreements --accept-source-agreements --disable-interactivity --override "/quiet /norestart /ceip off /features $($pk[1])"
        if ($LASTEXITCODE -ne 0) { Write-Host "No se pudo instalar $id (código $LASTEXITCODE)." -ForegroundColor Red; exit 1 }
    }
    $adk = Get-CkAdk
}
Write-Host ("ADK {0} · arranque {1}" -f $adk.Version, $(if ($adk.BootEx -and -not $Forzar2011) { 'firmado con la CA 2023 (/bootex)' } else { 'firmado con la CA 2011: puede NO arrancar con el arranque seguro actualizado; instala un ADK 10.1.26100.2454 o posterior' }))
$dism = Join-Path $adk.Root 'Deployment Tools\amd64\DISM\dism.exe'
if (-not (Test-Path $dism)) { $dism = 'dism.exe' }

# 2. Imagen base
Step 'Preparando la imagen base de Windows PE'
if (Test-Path $Trabajo) {
    if (Test-Path "$Trabajo\mount\Windows") { & $dism /Unmount-Image /MountDir:"$Trabajo\mount" /Discard | Out-Null }
    Remove-Item $Trabajo -Recurse -Force
}
cmd.exe /c "call `"$($adk.Env)`" >nul && copype amd64 `"$Trabajo`"" | Out-Host
if (-not (Test-Path "$Trabajo\media\sources\boot.wim")) { throw 'copype no generó la imagen base.' }

# 3. Componentes
Step 'Montando boot.wim y añadiendo componentes'
& $dism /Mount-Image /ImageFile:"$Trabajo\media\sources\boot.wim" /Index:1 /MountDir:"$Trabajo\mount" | Out-Host
if ($LASTEXITCODE -ne 0) { throw "DISM no pudo montar la imagen ($LASTEXITCODE)." }
$committed = $false
try {
    $lang = if (Test-Path (Join-Path $adk.OCs 'es-es')) { 'es-es' } else { 'en-us' }
    foreach ($p in 'WinPE-WMI', 'WinPE-NetFx', 'WinPE-Scripting', 'WinPE-PowerShell', 'WinPE-StorageWMI', 'WinPE-DismCmdlets', 'WinPE-EnhancedStorage', 'WinPE-SecureStartup') {
        foreach ($cab in @((Join-Path $adk.OCs "$p.cab"), (Join-Path $adk.OCs "$lang\$($p)_$lang.cab"))) {
            if (-not (Test-Path $cab)) { continue }
            Write-Host "  + $(Split-Path $cab -Leaf)"
            & $dism /Image:"$Trabajo\mount" /Add-Package /PackagePath:"$cab" /Quiet /NoRestart | Out-Null
            if ($LASTEXITCODE -notin 0, 3010) { throw "No se pudo añadir $(Split-Path $cab -Leaf) ($LASTEXITCODE)." }
        }
    }
    if ($lang -eq 'es-es' -and (Test-Path (Join-Path $adk.OCs 'es-es\lp.cab'))) {
        & $dism /Image:"$Trabajo\mount" /Add-Package /PackagePath:"$(Join-Path $adk.OCs 'es-es\lp.cab')" /Quiet /NoRestart | Out-Null
        & $dism /Image:"$Trabajo\mount" /Set-AllIntl:es-ES /Quiet | Out-Null
    }
    & $dism /Image:"$Trabajo\mount" /Set-InputLocale:0c0a:0000040a /Quiet | Out-Null   # teclado español

    # Menú de Eureka_CyberKit y arranque automático
    $pe = "$Trabajo\mount\CyberKit"; New-Item -ItemType Directory -Path $pe -Force | Out-Null
    Copy-Item (Join-Path $PSScriptRoot 'WinPE\Menu-CyberKit.ps1') $pe
    Copy-Item (Join-Path $PSScriptRoot 'WinPE\startnet.cmd') "$Trabajo\mount\Windows\System32\startnet.cmd" -Force

    # Directiva SAN «OfflineAll»: solo el disco de arranque queda en línea; los internos, desconectados
    & reg.exe load HKLM\CK_PE "$Trabajo\mount\Windows\System32\config\SYSTEM" | Out-Null
    try { & reg.exe add 'HKLM\CK_PE\ControlSet001\Services\partmgr\Parameters' /v SanPolicy /t REG_DWORD /d 3 /f | Out-Null }
    finally { [gc]::Collect(); Start-Sleep -Milliseconds 500; & reg.exe unload HKLM\CK_PE | Out-Null }

    Step 'Guardando la imagen'
    & $dism /Unmount-Image /MountDir:"$Trabajo\mount" /Commit | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "DISM no pudo guardar la imagen ($LASTEXITCODE)." }
    $committed = $true
}
finally { if (-not $committed) { & $dism /Unmount-Image /MountDir:"$Trabajo\mount" /Discard | Out-Null } }

# 4. ISO
Step 'Generando la imagen ISO'
if (Test-Path $Iso) { Remove-Item $Iso -Force }
$bootex = if ($adk.BootEx -and -not $Forzar2011) { ' /bootex' } else { '' }
# Arranque sin «Press any key to boot from CD or DVD»: sin la pregunta, el equipo (o la máquina virtual) arranca
# siempre Windows PE y no el Windows del disco por no pulsar a tiempo. MakeWinPEMedia usa fwfiles\efisys[_EX].bin,
# así que se sustituye por la versión «noprompt» que trae el propio ADK. copype NO copia las variantes «noprompt» a
# fwfiles: se toman de la carpeta Oscdimg del ADK. Sin ellas la ISO no arranca sola en una máquina virtual ni en un
# equipo donde nadie pulse una tecla («The boot loader failed», E-008), así que su ausencia es un error.
# Las versiones actuales del ADK guardan estos archivos en «bootbins» (antes «fwfiles»).
$oscDir = Join-Path (Split-Path $adk.Env -Parent) 'amd64\Oscdimg'
$bins = @('bootbins', 'fwfiles') | ForEach-Object { Join-Path $Trabajo $_ } | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $bins) { throw "copype no creó la carpeta de archivos de arranque (bootbins) en $Trabajo." }
foreach ($pair in @(@('efisys_noprompt_EX.bin', 'efisys_EX.bin'), @('efisys_noprompt.bin', 'efisys.bin'))) {
    $src = @((Join-Path $bins $pair[0]), (Join-Path $oscDir $pair[0])) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $src) { throw "No se encuentra $($pair[0]) en el ADK ($oscDir): sin él la ISO pediría pulsar una tecla para arrancar." }
    Copy-Item $src (Join-Path $bins $pair[1]) -Force
}
cmd.exe /c "call `"$($adk.Env)`" >nul && MakeWinPEMedia /ISO$bootex `"$Trabajo`" `"$Iso`"" | Out-Host
if (-not (Test-Path $Iso) -and $bootex) { cmd.exe /c "call `"$($adk.Env)`" >nul && MakeWinPEMedia /ISO `"$Trabajo`" `"$Iso`"$bootex" | Out-Host }   # orden alternativo de opciones
if (-not (Test-Path $Iso)) { throw 'MakeWinPEMedia no generó la ISO.' }
$isoHash = (Get-FileHash $Iso -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host ("ISO: {0} ({1:N0} MB) · SHA-256 {2}" -f $Iso, ((Get-Item $Iso).Length / 1MB), $isoHash) -ForegroundColor Green
if ($SoloIso) { Remove-Item $Trabajo -Recurse -Force -ErrorAction SilentlyContinue; exit 0 }

# 5. Memoria USB
Step 'Eligiendo la memoria USB'
$d = Select-CkUsbDisk -Number $Disco -MinBytes 7GB -AllowVirtual:$PermitirVirtual -Force:($PermitirVirtual -and $ConfirmadoPrueba -and (Get-Disk -Number $Disco -ErrorAction SilentlyContinue).BusType -eq 'File Backed Virtual')
if (-not $d) { exit 1 }
Clear-CkUsbDisk $d
if ((Get-Disk -Number $d.Number).PartitionStyle -eq 'RAW') { Initialize-Disk -Number $d.Number -PartitionStyle MBR }
$p1 = New-Partition -DiskNumber $d.Number -Size 2GB -IsActive -AssignDriveLetter
Format-Volume -Partition $p1 -FileSystem FAT32 -NewFileSystemLabel 'CK_ARRANQUE' -Confirm:$false | Out-Null
$p2 = New-Partition -DiskNumber $d.Number -UseMaximumSize -AssignDriveLetter
Format-Volume -Partition $p2 -FileSystem NTFS -NewFileSystemLabel 'CK_KIT' -Confirm:$false | Out-Null
$boot = "$((Get-Partition -DiskNumber $d.Number -PartitionNumber $p1.PartitionNumber).DriveLetter):"
$data = "$((Get-Partition -DiskNumber $d.Number -PartitionNumber $p2.PartitionNumber).DriveLetter):"

Step "Copiando el arranque a $boot"
$img = Mount-DiskImage -ImagePath $Iso -PassThru
try {
    $src = "$(($img | Get-Volume).DriveLetter):\"
    & robocopy.exe $src "$boot\" /E /R:1 /W:1 /NFL /NDL /NJH /NJS | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy falló copiando el arranque ($LASTEXITCODE)." }
}
finally { Dismount-DiskImage -ImagePath $Iso | Out-Null }
& (Join-Path $adk.Root 'Deployment Tools\amd64\BCDBoot\bootsect.exe') /nt60 $boot /force /mbr | Out-Null   # arranque BIOS clásico

Step "Copiando Eureka_CyberKit y el kit a $data"
$prog = Join-Path $data 'Eureka_CyberKit'
& robocopy.exe $root $prog /E /R:1 /W:1 /NFL /NDL /NJH /NJS /XD Config Registros Exportaciones Recetas Dist Tests .git Sandbox-intercambio /XF *.exe | Out-Null
if ($Kit -and (Test-Path $Kit)) { & robocopy.exe $Kit (Join-Path $data 'Kit') /E /R:1 /W:1 /NFL /NDL /NJH /NJS | Out-Null; Write-Host "Kit copiado desde $Kit" }
else { Write-Host 'No hay kit portable que copiar (puedes copiarlo luego a la carpeta Kit).' -ForegroundColor Yellow }
New-Item -ItemType Directory -Path (Join-Path $data 'Evidencias') -Force | Out-Null
@"
Eureka_CyberKit · USB de arranque con Windows PE
Creado: $(Get-Date -Format 'dd/MM/yyyy HH:mm') · ADK $($adk.Version) · arranque $(if ($bootex) { 'CA 2023' } else { 'CA 2011' })
ISO de origen: SHA-256 $isoHash

Arranca el equipo desde esta memoria (menú de arranque del fabricante: F12, F11, F8, Esc…).
Se abre el menú de Eureka_CyberKit. Los discos internos arrancan DESCONECTADOS y solo se conectan
en solo lectura desde el menú. Guarda lo que recojas en la carpeta Evidencias.
"@ | Set-Content (Join-Path $data 'LEEME.txt') -Encoding UTF8
Remove-Item $Trabajo -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host "Listo: memoria USB $($d.Name) preparada ($boot arranque, $data kit)." -ForegroundColor Green
