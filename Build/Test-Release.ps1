<#
.SYNOPSIS
    Comprobación previa a publicar una versión: firma, Microsoft Defender y reputación de cada entregable de Dist.
.DESCRIPTION
    Para cada .exe y .zip de Dist:
      - Firma digital (Authenticode): debe ser válida y RSA para que Smart App Control lo deje ejecutar.
      - Análisis con Microsoft Defender (MpCmdRun), sin desactivar nada ni añadir exclusiones.
      - VirusTotal POR HUELLA: con la variable VT_API_KEY se consulta el recuento de motores; sin ella, -Abrir abre la
        página de cada huella. Nunca se sube ningún archivo.
    Deja el resultado en Dist\COMPROBACION-v<versión>.txt y recuerda enviar los ejecutables a Microsoft como
    desarrollador (https://www.microsoft.com/wdsi/filesubmission) para que SmartScreen gane reputación antes.
.EXAMPLE
    .\Build\Test-Release.ps1            # firma + Defender + VirusTotal (si hay VT_API_KEY)
    .\Build\Test-Release.ps1 -Abrir     # además abre VirusTotal para cada huella
#>
[CmdletBinding()]
param([switch]$Abrir)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'Modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'Modules\Verify.psm1') -Force -DisableNameChecking
$version = Get-CkVersion
$items = @(Get-ChildItem (Join-Path $root 'Dist') -File | Where-Object Extension -in '.exe', '.zip')
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("Eureka_CyberKit $version - comprobación previa a publicar ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))"); $lines.Add('')
$bad = 0
foreach ($f in $items) {
    $sha = Get-CkSha256 $f.FullName
    $sig = if ($f.Extension -eq '.exe') { Get-AuthenticodeSignature $f.FullName } else { $null }
    $sigTxt = if (-not $sig) { 'no aplica (zip)' } elseif ($sig.Status -eq 'Valid') { "válida · $($sig.SignerCertificate.Subject -replace '^CN=""?([^",]+).*', '$1') · $($sig.SignerCertificate.PublicKey.Oid.FriendlyName)" } else { "$($sig.Status) (Smart App Control lo bloqueará)" }
    $def = Invoke-CkDefenderScan -Path $f.FullName
    # El informe puede adjuntarse a la publicación: sin rutas del equipo, solo el nombre del archivo
    $def.Text = ($def.Text -replace [regex]::Escape($f.FullName), $f.Name) -replace 'Scan starting\.\.\. · Scan finished\. · ', ''
    $vt = Get-CkVirusTotalReport -Sha256 $sha
    $vtTxt = if ($vt -and $vt.Known) { "{0} malicioso · {1} sospechoso" -f $vt.Malicious, $vt.Suspicious } elseif ($vt) { 'VirusTotal no lo conoce todavía' } else { "sin clave VT_API_KEY: https://www.virustotal.com/gui/file/$sha" }
    if (($sig -and $sig.Status -ne 'Valid') -or $def.Result -eq 'Threat' -or ($vt -and $vt.Malicious)) { $bad++ }
    $lines.Add($f.Name); $lines.Add("  SHA-256  $sha"); $lines.Add("  Firma    $sigTxt"); $lines.Add("  Defender $($def.Result) $($def.Text)"); $lines.Add("  VirusTotal $vtTxt"); $lines.Add('')
    if ($Abrir) { Start-Process "https://www.virustotal.com/gui/file/$sha" }
}
$lines.Add($(if ($bad) { "ATENCIÓN: $bad entregable(s) sin firma válida o con detecciones. No publiques hasta resolverlo." } else { 'Todo correcto.' }))
$lines.Add('Tras publicar: envía los .exe a Microsoft como desarrollador para acelerar la reputación de SmartScreen: https://www.microsoft.com/wdsi/filesubmission')
$out = Join-Path $root "Dist\COMPROBACION-v$version.txt"
[IO.File]::WriteAllLines($out, [string[]]$lines, (New-Object Text.UTF8Encoding $true))
$lines | ForEach-Object { Write-Host $_ }
exit $(if ($bad) { 1 } else { 0 })
