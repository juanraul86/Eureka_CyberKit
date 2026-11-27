<#
.SYNOPSIS
    Genera el manifiesto de winget (formato 1.9, tres archivos) de la versión compilada en Dist, listo para proponerlo
    a microsoft/winget-pkgs cuando la versión esté publicada en GitHub Releases.
.DESCRIPTION
    Lo instalado con winget no lleva la marca «descargado de Internet» (Mark of the Web), así que SmartScreen no
    muestra su aviso. Se usa el instalador por usuario (Eureka_CyberKit_Setup.exe /silencioso), que no pide
    administrador y deja su entrada de desinstalación en HKCU (ProductCode «Eureka_CyberKit»).
    Este script NO publica nada: solo escribe los archivos en Dist\winget\<versión>.
.EXAMPLE
    .\Build\New-WingetManifest.ps1 -Repo juanraul86/Eureka_CyberKit
#>
[CmdletBinding()]
param(
    [string]$Repo = 'juanraul86/Eureka_CyberKit',
    [string]$Identifier = 'Eureka.CyberKit'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$version = ([regex]::Match((Get-Content (Join-Path $root 'Modules\Core.psm1') -Raw), "\`$script:Version = '([\d.]+)'")).Groups[1].Value
$setup = Join-Path $root 'Dist\Eureka_CyberKit_Setup.exe'
if (-not (Test-Path $setup)) { throw 'Falta Dist\Eureka_CyberKit_Setup.exe: compila antes con Build-Exe.ps1.' }
function Get-CkSha256Local([string]$Path) { $s = [Security.Cryptography.SHA256]::Create(); $f = [IO.File]::OpenRead($Path); try { ([BitConverter]::ToString($s.ComputeHash($f))).Replace('-', '') } finally { $f.Dispose(); $s.Dispose() } }
$sha = Get-CkSha256Local $setup
$sig = Get-AuthenticodeSignature $setup
$out = Join-Path $root "Dist\winget\$version"
New-Item -ItemType Directory $out -Force | Out-Null
$url = "https://github.com/$Repo/releases/download/v$version/Eureka_CyberKit_Setup.exe"
$base = "# yaml-language-server: `$schema=https://aka.ms/winget-manifest"

@"
$base.version.1.9.0.schema.json
PackageIdentifier: $Identifier
PackageVersion: $version
DefaultLocale: es-ES
ManifestType: version
ManifestVersion: 1.9.0
"@ | Set-Content (Join-Path $out "$Identifier.yaml") -Encoding UTF8

@"
$base.installer.1.9.0.schema.json
PackageIdentifier: $Identifier
PackageVersion: $version
InstallerType: exe
Scope: user
InstallModes:
- silent
- silentWithProgress
InstallerSwitches:
  Silent: /silencioso
  SilentWithProgress: /silencioso
UpgradeBehavior: install
ProductCode: Eureka_CyberKit
Installers:
- Architecture: neutral
  InstallerUrl: $url
  InstallerSha256: $sha
ManifestType: installer
ManifestVersion: 1.9.0
"@ | Set-Content (Join-Path $out "$Identifier.installer.yaml") -Encoding UTF8

@"
$base.defaultLocale.1.9.0.schema.json
PackageIdentifier: $Identifier
PackageVersion: $version
PackageLocale: es-ES
Publisher: Eureka_CyberKit
PublisherUrl: https://github.com/$($Repo.Split('/')[0])
PackageName: Eureka_CyberKit
PackageUrl: https://github.com/$Repo
License: MIT
LicenseUrl: https://github.com/$Repo/blob/main/LICENSE
ShortDescription: Herramientas de ciberseguridad por perfil (Blue Team, Red Team, malware, GRC, OSINT, hogar), instalables con winget o portables, con verificación de descargas y laboratorio de máquinas virtuales.
Tags:
- ciberseguridad
- seguridad
- pentesting
- forense
- osint
- blue-team
ReleaseNotesUrl: https://github.com/$Repo/releases/tag/v$version
ManifestType: defaultLocale
ManifestVersion: 1.9.0
"@ | Set-Content (Join-Path $out "$Identifier.locale.es-ES.yaml") -Encoding UTF8

Write-Host "Manifiesto de winget $version en $out"
Write-Host "  Instalador: $url"
Write-Host "  SHA-256:    $sha"
Write-Host "  Firma:      $($sig.Status)$(if ($sig.Status -ne 'Valid') { ' (winget acepta instaladores sin firmar, pero Smart App Control no: firma antes de publicar)' })"
Write-Host 'Siguiente paso, cuando la versión esté publicada: winget validate --manifest <carpeta> y proponerlo con wingetcreate submit.'
