# Eureka_CyberKit - funciones comunes para crear los USB de arranque (Windows PE y Kali Live).
# Regla de oro: solo se ofrece un disco si está en bus USB, no es el de arranque ni el del sistema y el usuario
# escribe su número y la palabra BORRAR. Nunca se toca un disco interno.

$script:KaliBase = 'https://cdimage.kali.org/current/'
$script:KaliKeyUrl = 'https://archive.kali.org/archive-key.asc'
$script:KaliFingerprint = '827C8569F2518CC677FECA1AED65462EC8D5E4C5'
$script:AdkBootEx = [version]'10.1.26100.2454'

function Test-CkAdmin { ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }

function Get-CkUsbDisks {
    <# Discos aptos: bus USB, no de arranque ni de sistema. -AllowVirtual (solo pruebas) admite además discos VHD. #>
    param([switch]$AllowVirtual)
    $bus = @('USB') + $(if ($AllowVirtual) { @('File Backed Virtual') } else { @() })
    @(Get-Disk | Where-Object { [string]$_.BusType -in $bus -and -not $_.IsBoot -and -not $_.IsSystem -and $_.Size -gt 0 } | ForEach-Object {
            [pscustomobject]@{ Number = $_.Number; Name = $_.FriendlyName; Bus = [string]$_.BusType; SizeGB = [Math]::Round($_.Size / 1GB, 1); Size = [long]$_.Size; Serial = "$($_.SerialNumber)".Trim()
                Volumes = ((Get-Partition -DiskNumber $_.Number -ErrorAction SilentlyContinue | Get-Volume -ErrorAction SilentlyContinue | ForEach-Object { "$($_.DriveLetter): $($_.FileSystemLabel)".Trim() }) -join ', ') }
        })
}

function Select-CkUsbDisk {
    <# Pide el disco por consola con doble confirmación. Devuelve el objeto de Get-CkUsbDisks o $null. #>
    param([long]$MinBytes = 8GB, [int]$Number = -1, [switch]$AllowVirtual, [switch]$Force)
    $disks = @(Get-CkUsbDisks -AllowVirtual:$AllowVirtual)
    if (-not $disks) { Write-Host 'No hay ninguna memoria USB conectada (los discos internos nunca se ofrecen).' -ForegroundColor Yellow; return $null }
    Write-Host ''
    Write-Host 'Memorias USB disponibles:' -ForegroundColor Cyan
    $disks | Format-Table Number, Name, SizeGB, Volumes -AutoSize | Out-String | Write-Host
    if ($Number -lt 0) { $Number = [int](Read-Host 'Número del disco USB que se va a BORRAR por completo') }
    $d = $disks | Where-Object Number -eq $Number
    if (-not $d) { Write-Host "El disco $Number no es una memoria USB apta. No se toca nada." -ForegroundColor Red; return $null }
    if ($d.Size -lt $MinBytes) { Write-Host ("{0} tiene {1} GB y hacen falta al menos {2} GB." -f $d.Name, $d.SizeGB, [Math]::Round($MinBytes / 1GB)) -ForegroundColor Red; return $null }
    if (-not $Force) {
        Write-Host ("Se borrará TODO el contenido de: disco {0} · {1} · {2} GB · {3}" -f $d.Number, $d.Name, $d.SizeGB, $(if ($d.Volumes) { $d.Volumes } else { 'sin volúmenes' })) -ForegroundColor Yellow
        if ((Read-Host 'Escribe BORRAR para continuar') -cne 'BORRAR') { Write-Host 'Cancelado. No se ha tocado nada.'; return $null }
    }
    return $d
}

function Clear-CkUsbDisk([Parameter(Mandatory)]$Disk) {
    # Doble comprobación justo antes de borrar: si algo cambió (otro disco con ese número), se aborta.
    $now = Get-Disk -Number $Disk.Number
    if ([string]$now.BusType -notin 'USB', 'File Backed Virtual' -or $now.IsBoot -or $now.IsSystem -or $now.Size -ne $Disk.Size) { throw "El disco $($Disk.Number) ya no es la memoria elegida. Se aborta sin tocar nada." }
    if ($now.IsReadOnly) { Set-Disk -Number $Disk.Number -IsReadOnly $false }
    if ($now.PartitionStyle -ne 'RAW') { Clear-Disk -Number $Disk.Number -RemoveData -RemoveOEM -Confirm:$false }
}

# ------------------------------------------------------------------ escritura en bruto (imagen ISO híbrida → disco)

function Initialize-CkRawIo {
    if ('CyberKit.RawDisk' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
namespace CyberKit {
  public static class RawDisk {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    public static FileStream Open(int disk, bool write) {
      SafeFileHandle h = CreateFile(@"\\.\PhysicalDrive" + disk, write ? 0xC0000000u : 0x80000000u, 3u, IntPtr.Zero, 3u, write ? 0x80000000u : 0u, IntPtr.Zero);
      if (h.IsInvalid) throw new IOException("No se pudo abrir el disco " + disk + " (error " + Marshal.GetLastWin32Error() + "). ¿Ejecutas como administrador?");
      return new FileStream(h, write ? FileAccess.ReadWrite : FileAccess.Read, 1, false);
    }
  }
}
'@
}

function Write-CkRawImage {
    <# Copia la imagen sector a sector (como dd) y la verifica leyéndola de vuelta. -Target puede ser un número de
       disco o, para pruebas, la ruta de un archivo .img. Devuelve la huella SHA-256 leída del destino. #>
    param([Parameter(Mandatory)][string]$Image, [Parameter(Mandatory)]$Target, [switch]$NoVerify)
    # Salvaguarda: un destino vacío nunca se convierte en "disco 0" y un número de disco solo se acepta si es una
    # memoria USB (o un VHD de pruebas) que no sea de arranque ni de sistema. Se comprueba aquí, justo antes de abrirlo.
    if ($null -eq $Target -or "$Target".Trim() -eq '') { throw 'No se ha indicado el destino de la escritura. No se toca nada.' }
    if ($Target -is [int] -or "$Target" -match '^\d+$') {
        $d = Get-Disk -Number ([int]"$Target") -ErrorAction SilentlyContinue
        if (-not $d) { throw "El disco $Target no existe. No se toca nada." }
        if ([string]$d.BusType -notin 'USB', 'File Backed Virtual' -or $d.IsBoot -or $d.IsSystem) {
            throw "El disco $Target ($($d.FriendlyName), bus $($d.BusType)) no es una memoria USB apta. Se rechaza la escritura en bruto."
        }
    }
    Initialize-CkRawIo
    $len = (Get-Item $Image).Length
    $chunk = 4MB
    $buf = New-Object byte[] $chunk
    $open = { param($w) if ($Target -is [int] -or "$Target" -match '^\d+$') { [CyberKit.RawDisk]::Open([int]$Target, $w) } else { if ($w) { [IO.File]::Open($Target, 'OpenOrCreate', 'ReadWrite') } else { [IO.File]::OpenRead($Target) } } }
    $src = [IO.File]::OpenRead($Image); $dst = & $open $true
    $t0 = [DateTime]::UtcNow; $done = 0L
    try {
        while (($n = $src.Read($buf, 0, $chunk)) -gt 0) {
            $w = $n; if ($w % 512) { [Array]::Clear($buf, $n, 512 - ($n % 512)); $w = $n + 512 - ($n % 512) }
            $dst.Write($buf, 0, $w); $done += $n
            $s = ([DateTime]::UtcNow - $t0).TotalSeconds
            Write-Progress -Activity 'Escribiendo la imagen en la memoria USB' -Status ('{0:N0} de {1:N0} MB' -f ($done / 1MB), ($len / 1MB)) -PercentComplete ([int](100 * $done / $len)) -SecondsRemaining $(if ($done -and $s -gt 2) { [int](($len - $done) * $s / $done) } else { -1 })
        }
        $dst.Flush()
    }
    finally { $src.Dispose(); $dst.Dispose(); Write-Progress -Activity 'Escribiendo la imagen en la memoria USB' -Completed }
    if ($NoVerify) { return $null }
    # Verificación: se leen exactamente $len bytes del destino y se compara la huella con la de la imagen
    $sha = [Security.Cryptography.SHA256]::Create(); $rd = & $open $false; $left = $len
    try {
        while ($left -gt 0) {
            $want = [int][Math]::Min($chunk, $left); $aligned = $want; if ($aligned % 512) { $aligned += 512 - ($aligned % 512) }
            $n = $rd.Read($buf, 0, $aligned); if ($n -le 0) { break }
            $use = [int][Math]::Min($n, $left); [void]$sha.TransformBlock($buf, 0, $use, $null, 0); $left -= $use
            Write-Progress -Activity 'Verificando lo escrito' -PercentComplete ([int](100 * ($len - $left) / $len))
        }
        [void]$sha.TransformFinalBlock($buf, 0, 0)
    }
    finally { $rd.Dispose(); Write-Progress -Activity 'Verificando lo escrito' -Completed }
    return ([BitConverter]::ToString($sha.Hash) -replace '-', '').ToLowerInvariant()
}

# ------------------------------------------------------------------ Kali

function Get-CkKaliRelease {
    <# Última imagen Live oficial: nombre, URL y SHA-256 publicados en cdimage.kali.org/current. #>
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $sums = (Invoke-WebRequest "$($script:KaliBase)SHA256SUMS" -UseBasicParsing -TimeoutSec 60).Content
    if ($sums -is [byte[]]) { $sums = [Text.Encoding]::UTF8.GetString($sums) }
    $m = [regex]::Match($sums, '(?m)^([0-9a-f]{64})\s+\*?(kali-linux-(\d{4}\.\d+[a-z]?)-live-amd64\.iso)\s*$')
    if (-not $m.Success) { throw 'No se encuentra la imagen Live amd64 en el índice oficial de Kali.' }
    [pscustomobject]@{ File = $m.Groups[2].Value; Version = $m.Groups[3].Value; Sha256 = $m.Groups[1].Value; Url = "$($script:KaliBase)$($m.Groups[2].Value)"; Sums = $sums }
}

function Get-CkGpgPath {
    foreach ($p in @((Get-Command gpg.exe -ErrorAction SilentlyContinue).Source, "${env:ProgramFiles(x86)}\GnuPG\bin\gpg.exe", "$env:ProgramFiles\GnuPG\bin\gpg.exe", "$env:ProgramFiles\Git\usr\bin\gpg.exe")) { if ($p -and (Test-Path $p)) { return $p } }
    return $null
}

function Test-CkKaliSignature {
    <# Verifica con GnuPG que SHA256SUMS está firmado por la clave oficial de Kali. Devuelve 'OK', 'SinGpg' o lanza error. #>
    param([Parameter(Mandatory)][string]$Folder)
    $gpg = Get-CkGpgPath
    if (-not $gpg) { return 'SinGpg' }
    $ErrorActionPreference = 'Continue'   # gpg escribe avisos en stderr («keybox created»): no son errores; el resultado se juzga por VALIDSIG
    $home0 = Join-Path $Folder 'gnupg'; New-Item -ItemType Directory -Path $home0 -Force | Out-Null
    Invoke-WebRequest "$($script:KaliBase)SHA256SUMS" -OutFile (Join-Path $Folder 'SHA256SUMS') -UseBasicParsing
    Invoke-WebRequest "$($script:KaliBase)SHA256SUMS.gpg" -OutFile (Join-Path $Folder 'SHA256SUMS.gpg') -UseBasicParsing
    Invoke-WebRequest $script:KaliKeyUrl -OutFile (Join-Path $Folder 'archive-key.asc') -UseBasicParsing
    # Git trae un gpg de MSYS que entiende rutas /c/...; el de Gpg4win, rutas de Windows. Se trabaja con rutas relativas.
    Push-Location $Folder
    try {
        $env:GNUPGHOME = $null
        $o = & $gpg --homedir gnupg --batch --import archive-key.asc 2>&1
        $fp = (& $gpg --homedir gnupg --batch --with-colons --fingerprint 2>&1 | Where-Object { "$_" -like 'fpr:*' } | ForEach-Object { ("$_" -split ':')[9] })
        if (@($fp) -notcontains $script:KaliFingerprint) { throw "La clave descargada no tiene la huella oficial de Kali ($($script:KaliFingerprint)). No se continúa." }
        $v = & $gpg --homedir gnupg --batch --status-fd 1 --verify SHA256SUMS.gpg SHA256SUMS 2>&1
        if (-not (@($v) -match "VALIDSIG $($script:KaliFingerprint)")) { throw "La firma de SHA256SUMS no es válida: $((@($v) | Select-Object -Last 3) -join ' · ')" }
        return 'OK'
    }
    finally { Pop-Location; Remove-Item $home0 -Recurse -Force -ErrorAction SilentlyContinue }
}

function Save-CkLargeFile([string]$Url, [string]$Path) {
    <# Descarga con un trabajo BITS que sobrevive a cortes y reinicios: si se vuelve a lanzar, continúa el mismo
       trabajo donde se quedó. Sin BITS, descarga directa. #>
    try { Import-Module BitsTransfer -ErrorAction Stop } catch { Write-Host 'BITS no disponible: descarga directa…' -ForegroundColor DarkGray; $ProgressPreference = 'SilentlyContinue'; Invoke-WebRequest $Url -OutFile $Path -UseBasicParsing; return }
    $job = Get-BitsTransfer -Name 'Eureka_CyberKit' -ErrorAction SilentlyContinue | Where-Object { @($_.FileList | ForEach-Object LocalName) -contains $Path } | Select-Object -First 1
    if ($job) { Write-Host 'Continuando la descarga anterior…'; if ($job.JobState -in 'Suspended', 'Error', 'TransientError') { Resume-BitsTransfer -BitsJob $job -Asynchronous | Out-Null } }
    else { $job = Start-BitsTransfer -Source $Url -Destination $Path -DisplayName 'Eureka_CyberKit' -Description (Split-Path $Url -Leaf) -Asynchronous }
    $t0 = Get-Date; $b0 = $job.BytesTransferred
    while ($job.JobState -in 'Queued', 'Connecting', 'Transferring', 'TransientError', 'Suspended') {
        if ($job.JobState -eq 'Suspended') { Resume-BitsTransfer -BitsJob $job -Asynchronous | Out-Null }
        $tot = [double]$job.BytesTotal; $got = [double]$job.BytesTransferred; $s = ((Get-Date) - $t0).TotalSeconds
        if ($tot -gt 0 -and $tot -lt [uint64]::MaxValue) {
            $rate = if ($s -gt 3) { ($got - $b0) / $s } else { 0 }
            Write-Progress -Activity "Descargando $(Split-Path $Url -Leaf)" -Status ('{0:N0} de {1:N0} MB' -f ($got / 1MB), ($tot / 1MB)) -PercentComplete ([int](100 * $got / $tot)) -SecondsRemaining $(if ($rate -gt 0) { [int](($tot - $got) / $rate) } else { -1 })
        }
        Start-Sleep -Seconds 2
    }
    Write-Progress -Activity "Descargando $(Split-Path $Url -Leaf)" -Completed
    if ($job.JobState -eq 'Transferred') { Complete-BitsTransfer -BitsJob $job; return }
    $err = "$($job.ErrorDescription)".Trim()
    throw "La descarga no terminó ($($job.JobState)). $err Vuelve a lanzar el asistente para continuar."
}
# ------------------------------------------------------------------ Windows PE

function Get-CkAdk {
    <# Ubicación y versión del Windows ADK y su complemento WinPE. #>
    $root = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Assessment and Deployment Kit'
    $pe = Join-Path $root 'Windows Preinstallation Environment'
    $ver = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match '^Windows Assessment and Deployment Kit' -and $_.DisplayName -notmatch 'Preinstallation' } | Select-Object -First 1 -ExpandProperty DisplayVersion
    [pscustomobject]@{
        Root = $root; PE = $pe; Present = (Test-Path (Join-Path $root 'Deployment Tools\DandISetEnv.bat')); PEPresent = (Test-Path (Join-Path $pe 'copype.cmd'))
        Version = $(if ($ver) { [version]$ver } else { $null }); BootEx = [bool]($ver -and [version]$ver -ge $script:AdkBootEx)
        Env = Join-Path $root 'Deployment Tools\DandISetEnv.bat'; OCs = Join-Path $pe 'amd64\WinPE_OCs'
    }
}

function Get-CkKaliPartScript {
    <# Script bash (para Kali en WSL) que añade tras la ISO escrita: persistence (ext4 con persistence.conf «/ union») y
       CK_KIT (exFAT). Usa fdisk como la guía oficial de Kali, porque parted no admite la tabla híbrida de la ISO.
       -DiskSize localiza la memoria por su tamaño exacto; -Device (pruebas) indica el dispositivo directamente. #>
    param([int]$PersistGB = 8, [long]$DiskSize = 0, [string]$Device = '')
    $find = if ($Device) { "dev='$Device'" } else { "dev=`$(lsblk -bdnpo NAME,SIZE | awk '`$2==$DiskSize{print `$1}' | tail -n1)" }
    $s = @"
set -e
$find
[ -n "`$dev" ] || { echo 'CK-ERROR: no se encuentra la memoria en WSL'; exit 3; }
pp() { case "`$dev" in *[0-9]) echo "`${dev}p`$1";; *) echo "`${dev}`$1";; esac; }
command -v mkfs.exfat >/dev/null && command -v mkfs.ext4 >/dev/null && command -v fdisk >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -q exfatprogs e2fsprogs fdisk >/dev/null
before=`$(lsblk -nlpo NAME "`$dev" | tail -n +2 | wc -l)
if [ $PersistGB -gt 0 ]; then printf 'n\np\n\n\n+$($PersistGB)G\nw\n' | fdisk -w never "`$dev" >/dev/null 2>&1 || true; fi
printf 'n\np\n\n\n\nw\n' | fdisk -w never "`$dev" >/dev/null 2>&1 || true
# Tipo 07 para la partición de datos: Windows no asigna letra a las de tipo 83 (Linux)
last=`$(fdisk -l "`$dev" | grep -c '^/dev')
printf 't\n%s\n7\nw\n' "`$last" | fdisk -w never "`$dev" >/dev/null 2>&1 || true
partprobe "`$dev" 2>/dev/null || blockdev --rereadpt "`$dev" 2>/dev/null || true; sleep 2
n=`$(lsblk -nlpo NAME "`$dev" | tail -n +2 | wc -l)
if [ $PersistGB -gt 0 ]; then
  [ -b "`$(pp 3)" ] && [ -b "`$(pp 4)" ] || { echo "CK-ERROR: fdisk no creó las particiones 3 y 4 (había `$before)"; exit 4; }
  mkfs.ext4 -q -F -L persistence "`$(pp 3)"
  mkdir -p /mnt/ckp && mount "`$(pp 3)" /mnt/ckp && echo '/ union' > /mnt/ckp/persistence.conf && umount /mnt/ckp
  mkfs.exfat -L CK_KIT "`$(pp 4)" >/dev/null
else
  [ -b "`$(pp 3)" ] || { echo "CK-ERROR: fdisk no creó la partición 3 (había `$before)"; exit 4; }
  mkfs.exfat -L CK_KIT "`$(pp 3)" >/dev/null
fi
echo "CK-OK `$n"
"@
    return $s.Replace("`r`n", "`n")
}

Export-ModuleMember -Function Get-CkKaliPartScript, Test-CkAdmin, Get-CkUsbDisks, Select-CkUsbDisk, Clear-CkUsbDisk, Initialize-CkRawIo, Write-CkRawImage, Get-CkKaliRelease, Get-CkGpgPath, Test-CkKaliSignature, Save-CkLargeFile, Get-CkAdk
