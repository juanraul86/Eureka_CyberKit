<#
.SYNOPSIS
    Eureka_CyberKit - recopilatorio de herramientas de ciberseguridad por perfiles, instalables o portables.
.DESCRIPTION
    Sin parámetros abre la interfaz gráfica. Con -SinInterfaz trabaja desde la consola:
      -Listar                      muestra perfiles y herramientas
      -Verificar <archivo> [-Sha256 <huella>]  verifica una descarga: huella, firma, Microsoft Defender y reputación
      -Perfil <id>                 blue, red, malware, grc, osint o home
      -Recomendadas                solo las recomendadas del perfil (si no, todas las del perfil)
      -Herramientas <ids>          lista concreta (se puede combinar con -Perfil)
      -Modo Instalar|Portable      instalar en este equipo (winget...) o descargar a una carpeta
      -Destino <carpeta>           carpeta del kit portable (USB, máquina de análisis...)
      -Actualizar                  actualiza con winget lo instalado del catálogo
      -Simular                     muestra lo que haría sin cambiar nada
      -Temporal                    lo que se instale se anota y se quita con -LimpiarTemporales (o al cerrar la interfaz)
      -LimpiarTemporales           desinstala lo anotado como temporal
    No necesita administrador: winget pide elevación solo para los instaladores que la requieren.
.EXAMPLE
    .\Eureka_CyberKit.ps1
.EXAMPLE
    .\Eureka_CyberKit.ps1 -SinInterfaz -Perfil malware -Recomendadas -Modo Portable -Destino E:\KitMalware
.EXAMPLE
    .\Eureka_CyberKit.ps1 -SinInterfaz -Perfil home -Recomendadas -Modo Instalar -Simular
#>
[CmdletBinding()]
param(
    [switch]$SinInterfaz,
    [switch]$Listar,
    [string]$Perfil,
    [switch]$Recomendadas,
    [string[]]$Herramientas,
    [ValidateSet('Instalar', 'Portable')][string]$Modo = 'Instalar',
    [string]$Destino,
    [switch]$Actualizar,
    [switch]$Simular,
    [switch]$Temporal,
    [switch]$LimpiarTemporales,
    [string]$Verificar,
    [string]$Sha256,
    [switch]$OcultarConsola
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
foreach ($m in 'Core', 'Catalog', 'Install', 'Portable', 'Recipes', 'Vulns', 'Updates', 'Session', 'Batch', 'Diagnostics', 'Usb', 'Vm') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
# Con -File (o desde el .cmd) las listas llegan como "a,b": se separan aquí
if ($Herramientas) { $Herramientas = @($Herramientas | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }

try { $catalog = Get-CkCatalog }
catch {
    $msg = "No se pudo leer el catálogo (Catalog\*.json):`n$($_.Exception.Message)"
    if ($SinInterfaz -or $Listar) { Write-Error $msg; exit 2 }
    Add-Type -AssemblyName PresentationFramework
    [void][System.Windows.MessageBox]::Show($msg, 'Eureka_CyberKit', 'OK', 'Error'); exit 2
}

if (-not $SinInterfaz -and -not $Listar -and -not $Perfil -and -not $Herramientas -and -not $Actualizar -and -not $LimpiarTemporales -and -not $Verificar) {
    if ($OcultarConsola) {
        try {
            Add-Type -Name Win -Namespace CkConsole -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);'
            [void][CkConsole.Win]::ShowWindow([CkConsole.Win]::GetConsoleWindow(), 0)
        }
        catch { }
    }
    . (Join-Path $root 'UI\I18n.ps1')
    . (Join-Path $root 'UI\Gui.ps1')
    Show-CkGui -Catalog $catalog
    exit 0
}

# ------------------------------------------------------------------ modo consola
Write-Host ("Eureka_CyberKit {0} · {1} herramientas · {2} perfiles" -f (Get-CkVersion), @($catalog.Tools).Count, @($catalog.Profiles).Count) -ForegroundColor Cyan

if ($Listar) {
    foreach ($p in $catalog.Profiles) {
        if ($Perfil -and $p.id -ne $Perfil) { continue }
        Write-Host ''
        Write-Host ("[{0}] {1}" -f $p.id, $p.name) -ForegroundColor Yellow
        Write-Host ("    {0}" -f $p.description) -ForegroundColor DarkGray
        $p.tools | ForEach-Object { $t = $catalog.ById[$_]; [pscustomobject]@{ Rec = $(if (@($p.recommended) -contains $_) { '*' } else { '' }); Id = $t.id; Herramienta = $t.name; Instalable = Get-CkInstallLabel $t; Portable = Get-CkPortableLabel $t } } |
            Format-Table -AutoSize | Out-String -Width 160 | Write-Host
    }
    Write-Host '* = recomendada en el perfil' -ForegroundColor DarkGray
    exit 0
}

if ($Verificar) {
    Import-Module (Join-Path $root 'Modules\Verify.psm1') -Force -DisableNameChecking
    $v = Test-CkDownload -Catalog $catalog -Path $Verificar -Expected $Sha256 -Online
    $col = @{ OK = 'Green'; AVISO = 'Yellow'; FALLO = 'Red'; INFO = 'Gray' }
    foreach ($c in $v.Checks) { Write-Host ('  {0,-6} {1,-30} {2}' -f $c.Result, $c.Check, $c.Detail) -ForegroundColor $col[$c.Result] }
    Write-Host ''; Write-Host $v.Verdict -ForegroundColor $(if ($v.Failures) { 'Red' } elseif ($v.Warnings) { 'Yellow' } else { 'Green' })
    exit $(if ($v.Failures) { 2 } elseif ($v.Warnings) { 1 } else { 0 })
}

if ($LimpiarTemporales) {
    $r = @(Invoke-CkTempCleanup -Catalog $catalog -Simulate:$Simular)
    exit $(if (@($r | Where-Object Status -eq 'Error').Count) { 1 } else { 0 })
}

if ($Actualizar) {
    Write-CkLog 'Comprobando qué herramientas del catálogo están instaladas…'
    $state = Get-CkInstalledState -Catalog $catalog
    Write-CkLog ("{0} herramientas del catálogo instaladas." -f $state.Count)
    $dest = if ($Destino) { $Destino } else { (Get-CkPrefs).Destination }
    $r = @(Invoke-CkAutoUpdate -Catalog $catalog -Installed $state -Destination $dest -Simulate:$Simular)
    foreach ($t in @($catalog.Tools | Where-Object { $state.ContainsKey($_.id) -and $_.install -and $_.install.type -eq 'wsldistro' })) {
        if ($Simular) { Write-CkLog "[simulación] apt full-upgrade en $($t.install.distro)"; continue }
        if (-not (Update-CkWslDistro -Distro $t.install.distro -Name $t.name)) { $r += New-CkResult $t 'Error' 'apt full-upgrade' }
    }
    exit $(if (@($r | Where-Object Status -eq 'Error').Count) { 1 } else { 0 })
}

$ids = @()
if ($Perfil) {
    try { $p = Get-CkProfile -Catalog $catalog -Id $Perfil } catch { Write-Error $_.Exception.Message; exit 1 }
    $ids += $(if ($Recomendadas) { @($p.recommended) } else { @($p.tools) })
}
if ($Herramientas) {
    $bad = @($Herramientas | Where-Object { -not $catalog.ById.ContainsKey($_) })
    if ($bad) { Write-Error ("Herramientas desconocidas: {0}. Usa -Listar para ver los identificadores." -f ($bad -join ', ')); exit 1 }
    $ids += $Herramientas
}
$ids = @($ids | Select-Object -Unique)
if (-not $ids) { Write-Error 'No hay nada que hacer: indica -Perfil o -Herramientas (o -Listar para verlos).'; exit 1 }

$mode = if ($Modo -eq 'Portable') { 'Portable' } else { 'Install' }
if ($mode -eq 'Portable' -and -not $Destino) { $Destino = (Get-CkPrefs).Destination }
$warn = @($ids | Where-Object { $catalog.ById[$_].warning })
if ($warn -and -not $Simular) {
    Write-Host ''
    Write-Host 'Uso responsable: algunas herramientas seleccionadas son ofensivas o intrusivas. Úsalas solo en sistemas propios o con autorización expresa por escrito.' -ForegroundColor Yellow
}
$results = Invoke-CkBatch -Catalog $catalog -Ids $ids -Mode $mode -Destination $Destino -Simulate:$Simular -Temporary:$Temporal
$web = @($results | Where-Object { $_.Status -eq 'Web' -and $_.Url })
if ($web) {
    Write-Host ''
    Write-Host 'Descárgalas desde su web oficial:' -ForegroundColor Yellow
    $web | ForEach-Object { Write-Host ("  {0,-34} {1}" -f $_.Name, $_.Url) }
}
exit $(if (@($results | Where-Object Status -eq 'Error').Count) { 1 } else { 0 })
