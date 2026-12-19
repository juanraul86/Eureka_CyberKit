<#
.SYNOPSIS
    Genera las dos versiones de Eureka_CyberKit con el compilador de C# que incluye Windows (.NET Framework 4.x),
    sin descargar nada:
      ..\Eureka_CyberKit.exe                  lanzador que va junto a la carpeta (verifica la integridad del código)
      ..\Dist\Eureka_CyberKit_Portable.exe    VERSIÓN PORTABLE: un único archivo con todo dentro (USB, sin instalar)
      ..\Dist\Eureka_CyberKit_Setup.exe       VERSIÓN INSTALABLE: instalador por usuario, sin administrador
      ..\Dist\Eureka_CyberKit.zip             la carpeta completa comprimida
.NOTES
    Vuelve a ejecutarlo cada vez que cambies el catálogo, los módulos o la interfaz.
    Sin firma, Smart App Control puede bloquear los .exe: usa -CertificateThumbprint o Eureka_CyberKit.cmd.
#>
[CmdletBinding()]
param(
    [string]$CertificateThumbprint,
    [string]$TimestampServer = 'http://time.certum.pl'
)
$ErrorActionPreference = 'Stop'
$build = $PSScriptRoot
$root  = Split-Path $build -Parent
$dist  = Join-Path $root 'Dist'
$obj   = Join-Path $build 'obj'
foreach ($d in $dist, $obj) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null } }

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (-not (Test-Path $csc)) { throw 'No se encuentra csc.exe de .NET Framework 4.x.' }
$fx = Split-Path $csc

# ---------------------------------------------------------------- icono (escudo con candado sobre fondo verde azulado)
Add-Type -AssemblyName System.Drawing
$ico = Join-Path $obj 'cyberkit.ico'
function New-IconPng([int]$s) {
    $bmp = New-Object System.Drawing.Bitmap $s, $s
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $r = [math]::Max(2, [int]($s * 0.18)); $w = $s - 1
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc(0, 0, $r * 2, $r * 2, 180, 90); $path.AddArc($w - $r * 2, 0, $r * 2, $r * 2, 270, 90)
    $path.AddArc($w - $r * 2, $w - $r * 2, $r * 2, $r * 2, 0, 90); $path.AddArc(0, $w - $r * 2, $r * 2, $r * 2, 90, 90); $path.CloseFigure()
    $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(14, 116, 144))), $path)
    # Escudo
    $cx = $s * 0.5
    $sh = New-Object System.Drawing.Drawing2D.GraphicsPath
    $top = $s * 0.16; $bot = $s * 0.86; $hw = $s * 0.30
    $sh.AddLine([float]($cx - $hw), [float]($top + $s * 0.06), [float]$cx, [float]$top)
    $sh.AddLine([float]$cx, [float]$top, [float]($cx + $hw), [float]($top + $s * 0.06))
    $sh.AddBezier([float]($cx + $hw), [float]($top + $s * 0.06), [float]($cx + $hw), [float]($s * 0.62), [float]($cx + $hw * 0.5), [float]($s * 0.76), [float]$cx, [float]$bot)
    $sh.AddBezier([float]$cx, [float]$bot, [float]($cx - $hw * 0.5), [float]($s * 0.76), [float]($cx - $hw), [float]($s * 0.62), [float]($cx - $hw), [float]($top + $s * 0.06))
    $sh.CloseFigure()
    $g.FillPath([System.Drawing.Brushes]::White, $sh)
    # Candado
    $teal = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(14, 116, 144))
    $bw = $s * 0.24; $bh = $s * 0.18; $bx = $cx - $bw / 2; $by = $s * 0.47
    $g.FillRectangle($teal, [float]$bx, [float]$by, [float]$bw, [float]$bh)
    $pen = New-Object System.Drawing.Pen $teal, ([float][math]::Max(1.2, $s * 0.055))
    $aw = $bw * 0.62
    $g.DrawArc($pen, [float]($cx - $aw / 2), [float]($by - $aw * 0.62), [float]$aw, [float]($aw * 1.1), 180, 180)
    $g.DrawLine($pen, [float]($cx - $aw / 2), [float]($by - $aw * 0.07), [float]($cx - $aw / 2), [float]$by)
    $g.DrawLine($pen, [float]($cx + $aw / 2), [float]($by - $aw * 0.07), [float]($cx + $aw / 2), [float]$by)
    $g.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    return , $ms.ToArray()
}
$sizes = 16, 24, 32, 48, 64, 256
$pngs = @($sizes | ForEach-Object { , (New-IconPng $_) })
$fs = [IO.File]::Create($ico); $bw = New-Object IO.BinaryWriter $fs
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $b = if ($sz -ge 256) { 0 } else { $sz }
    $bw.Write([byte]$b); $bw.Write([byte]$b); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pngs[$i].Length); $bw.Write([uint32]$offset)
    $offset += $pngs[$i].Length
}
foreach ($p in $pngs) { $bw.Write($p) }
$bw.Close()
$uiIco = Join-Path $root 'UI\cyberkit.ico'
if (-not (Test-Path $uiIco) -or (Get-FileHash $ico).Hash -ne (Get-FileHash $uiIco).Hash) {
    try { Copy-Item $ico $uiIco -Force -ErrorAction Stop }
    catch { Write-Warning "No se pudo actualizar UI\cyberkit.ico (¿la app está abierta?). Se mantiene el actual." }
}

# ---------------------------------------------------------------- archivos del programa
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$skip = '^(\.git|\.github|winget|Tests|Build|Dist|Config|Registros|Kit|Exportaciones|Recetas|Sandbox-intercambio|Actualizaciones|Eureka_CyberKit_Datos|Docs\\capturas-temp)(\\|$)|\.exe$|\.log$|\.(bak|tmp)$|^(\.gitignore|instalado\.txt|index\.html|robots\.txt|sitemap\.xml)$|^Docs\\get\.ps1$'
$files = @(Get-ChildItem $root -Recurse -File -Force | Where-Object { $_.FullName.Substring($root.Length + 1) -notmatch $skip })
function New-CkZip([string]$Path, $Items, [string]$Prefix, [hashtable]$Extra = @{}) {
    if (Test-Path $Path) { Remove-Item $Path -Force }
    $zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        foreach ($f in $Items) {
            $rel = $Prefix + $f.FullName.Substring($root.Length + 1).Replace('\', '/')
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $rel, 'Optimal')
        }
        foreach ($k in $Extra.Keys) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $Extra[$k], $Prefix + $k, 'Optimal') }
    }
    finally { $zip.Dispose() }
}

# ---------------------------------------------------------------- 0) firma de los scripts (si hay certificado)
# Se firman ANTES de calcular la lista de integridad y de empaquetar: así el .exe, el portable, el instalador y los
# ZIP llevan los scripts firmados, y el lanzador puede exigir RemoteSigned en lugar de Bypass.
$cert = $null
if ($CertificateThumbprint) {
    $cert = Get-ChildItem Cert:\CurrentUser\My, Cert:\LocalMachine\My -CodeSigningCert | Where-Object { $_.Thumbprint -eq $CertificateThumbprint } | Select-Object -First 1
    if (-not $cert) { throw "No se encuentra el certificado de firma de código $CertificateThumbprint" }
    if ($cert.PublicKey.Oid.FriendlyName -ne 'RSA') { throw 'Smart App Control no admite firmas ECC: hace falta un certificado RSA.' }
    $toSign = @(Get-ChildItem $root -Recurse -File -Include *.ps1, *.psm1 | Where-Object { $_.FullName.Substring($root.Length + 1) -notmatch '^(Tests|Recetas|Sandbox-intercambio|Dist|Build\\obj)\\|^Docs\\get\.ps1$' })
    foreach ($s in $toSign) {
        $cur = Get-AuthenticodeSignature -FilePath $s.FullName
        if ($cur.Status -eq 'Valid' -and $cur.SignerCertificate.Thumbprint -eq $cert.Thumbprint) { continue }
        $sig = Set-AuthenticodeSignature -FilePath $s.FullName -Certificate $cert -TimestampServer $TimestampServer -HashAlgorithm SHA256
        if ($sig.Status -ne 'Valid') { throw "No se pudo firmar $($s.Name): $($sig.StatusMessage)" }
    }
    Write-Host ("Scripts firmados: {0}" -f $toSign.Count)
}

# ---------------------------------------------------------------- 1) lanzador con lista de integridad
$common = @('/nologo', '/optimize+', '/platform:anycpu', '/target:winexe', "/win32icon:$ico", "/win32manifest:$(Join-Path $build 'app.manifest')",
            "/r:$fx\System.Windows.Forms.dll", "/r:$fx\System.dll")
$codeSkip = '^(Build|Dist|Config|Registros|Kit|Exportaciones|Recetas|Sandbox-intercambio|Actualizaciones|Tests|\.git|\.github|Eureka_CyberKit_Datos)\\'
# Docs\get.ps1 es el arranque web de una línea: no va dentro del programa ni se firma (debe seguir en ASCII sin BOM)
$codeFiles = Get-ChildItem $root -Recurse -File -Force -Include *.ps1, *.psm1, *.xaml, *.cs, *.json, *.tsv | Where-Object { $_.FullName.Substring($root.Length + 1) -notmatch $codeSkip -and $_.FullName.Substring($root.Length + 1) -ne 'Docs\get.ps1' } | Sort-Object FullName
$manifest = Join-Path $obj 'manifest.txt'
$lines = foreach ($f in $codeFiles) { '{0} {1}' -f (Get-FileHash $f.FullName -Algorithm SHA256).Hash, $f.FullName.Substring($root.Length + 1).Replace('\', '/') }
[IO.File]::WriteAllLines($manifest, [string[]]$lines, (New-Object Text.UTF8Encoding $false))
Write-Host ("Lista de integridad: {0} archivos de código" -f @($lines).Count)
$launcher = Join-Path $root 'Eureka_CyberKit.exe'
& $csc @common "/resource:$manifest,manifest.txt" "/out:$launcher" (Join-Path $build 'Launcher.cs')
if ($LASTEXITCODE) { throw "Error compilando Eureka_CyberKit.exe ($LASTEXITCODE)" }

# ---------------------------------------------------------------- 2) versión portable (un solo archivo)
$payload = Join-Path $obj 'payload.zip'
New-CkZip $payload $files ''
Write-Host ("Carga portable: {0} archivos, {1:N2} MB" -f $files.Count, ((Get-Item $payload).Length / 1MB))
& $csc @common '/define:SINGLEFILE' "/resource:$manifest,manifest.txt" "/r:$fx\System.IO.Compression.dll" "/r:$fx\System.IO.Compression.FileSystem.dll" "/resource:$payload,payload.zip" "/out:$(Join-Path $dist 'Eureka_CyberKit_Portable.exe')" (Join-Path $build 'Launcher.cs')
if ($LASTEXITCODE) { throw "Error compilando Eureka_CyberKit_Portable.exe ($LASTEXITCODE)" }

# ---------------------------------------------------------------- firma (opcional, antes de empaquetar el instalador)
if ($cert) {
    foreach ($f in $launcher, (Join-Path $dist 'Eureka_CyberKit_Portable.exe')) {
        $sig = Set-AuthenticodeSignature -FilePath $f -Certificate $cert -TimestampServer $TimestampServer -HashAlgorithm SHA256
        Write-Host ("Firma de {0}: {1}" -f (Split-Path $f -Leaf), $sig.Status)
    }
}

# ---------------------------------------------------------------- 3) versión instalable (instalador por usuario)
$setupPayload = Join-Path $obj 'setup-payload.zip'
New-CkZip $setupPayload $files '' @{ 'Eureka_CyberKit.exe' = $launcher }
$setupExe = Join-Path $dist 'Eureka_CyberKit_Setup.exe'
& $csc @common '/define:SETUP' "/r:$fx\System.IO.Compression.dll" "/r:$fx\System.IO.Compression.FileSystem.dll" "/resource:$setupPayload,payload.zip" "/out:$setupExe" (Join-Path $build 'Launcher.cs')
if ($LASTEXITCODE) { throw "Error compilando Eureka_CyberKit_Setup.exe ($LASTEXITCODE)" }
if ($cert) { $sig = Set-AuthenticodeSignature -FilePath $setupExe -Certificate $cert -TimestampServer $TimestampServer -HashAlgorithm SHA256; Write-Host "Firma de Eureka_CyberKit_Setup.exe: $($sig.Status)" }
else { Write-Warning 'Ejecutables sin firmar: Smart App Control puede bloquearlos y SmartScreen mostrará un aviso. Usa -CertificateThumbprint para firmarlos, o Eureka_CyberKit.cmd.' }

# ---------------------------------------------------------------- ZIP de la carpeta (incluye Eureka_CyberKit.exe)
$files2 = @(Get-ChildItem $root -Recurse -File -Force | Where-Object { $_.FullName.Substring($root.Length + 1) -notmatch '^(\.git|Dist|Build\\obj|Config|Registros|Kit|Exportaciones|Recetas|Sandbox-intercambio|Actualizaciones|Eureka_CyberKit_Datos)(\\|$)|\.log$|\.(bak|tmp)$|^instalado\.txt$' })
New-CkZip (Join-Path $dist 'Eureka_CyberKit.zip') $files2 'Eureka_CyberKit/'

# ---------------------------------------------------------------- creadores de USB de arranque (Windows PE y Kali Live)
# Windows PE no se puede redistribuir y la ISO de Kali (~4 GB) supera el límite de GitHub: se publica el asistente que
# genera la memoria en el equipo del usuario a partir de las fuentes oficiales, con el programa completo.
foreach ($u in @(@('WindowsPE', 'Crear-USB-WindowsPE.cmd'), @('KaliLive', 'Crear-USB-KaliLive.cmd'))) {
    $zipU = Join-Path $dist "Eureka_CyberKit_USB_$($u[0]).zip"
    New-CkZip $zipU $files "Eureka_CyberKit_USB_$($u[0])/" @{ $u[1] = (Join-Path $root "USB\$($u[1])") }
}

# ---------------------------------------------------------------- manifiesto de publicación
$version = ([regex]::Match((Get-Content (Join-Path $root 'Modules\Core.psm1') -Raw), "\`$script:Version = '([\d.]+)'")).Groups[1].Value
$artifacts = @(Get-Item $launcher, (Join-Path $dist 'Eureka_CyberKit_Portable.exe'), $setupExe, (Join-Path $dist 'Eureka_CyberKit.zip'), (Join-Path $dist 'Eureka_CyberKit_USB_WindowsPE.zip'), (Join-Path $dist 'Eureka_CyberKit_USB_KaliLive.zip'))
$out = @(
    "Eureka_CyberKit $version - manifiesto de publicación",
    "Fecha de compilación: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz'))",
    "Firma de código: $(if ($cert) { "certificado $CertificateThumbprint" } else { 'SIN FIRMAR' })",
    '',
    'Artefactos (SHA-256):'
) + ($artifacts | ForEach-Object { '  {0}  {1,10:N0} bytes  {2}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash, $_.Length, $_.Name }) + @(
    '',
    "Contenido del programa ($($files.Count) archivos):"
) + ($files | Sort-Object FullName | ForEach-Object { '  ' + $_.FullName.Substring($root.Length + 1) })
$manifestOut = Join-Path $dist "MANIFIESTO-v$version.txt"
[IO.File]::WriteAllLines($manifestOut, [string[]]$out, (New-Object Text.UTF8Encoding $true))
Write-Host "Manifiesto: $manifestOut"

$artifacts | Select-Object Name, @{ n = 'MB'; e = { '{0:N2}' -f ($_.Length / 1MB) } } | Format-Table -AutoSize
