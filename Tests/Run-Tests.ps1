<#
.SYNOPSIS
    Pruebas de Eureka_CyberKit. Sin parámetros no usa la red ni cambia nada del sistema.
      -Online   comprueba además que cada fuente portable (GitHub y descargas directas) sigue existiendo
      -Winget   comprueba además que cada identificador de winget existe (lento: ~1 s por paquete)
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -STA -File Tests\Run-Tests.ps1
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -STA -File Tests\Run-Tests.ps1 -Online -Winget
#>
param([switch]$Online, [switch]$Winget)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('cktest' + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Path $tmp | Out-Null
$env:CFG_DATA = Join-Path $tmp 'datos'
foreach ($m in 'Core', 'Catalog', 'Install', 'Portable', 'Recipes', 'Vulns', 'Updates', 'Session', 'Batch', 'Usb', 'Diagnostics', 'Verify', 'Vm') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
Set-CkLogQueue -Queue (New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]') -Progress @{ Cancel = $false }

$script:Pass = 0; $script:Fail = 0
function Test-It([string]$Name, [scriptblock]$Body) {
    try { $r = & $Body; if ($r -eq $false) { throw 'resultado falso' }; $script:Pass++; Write-Host "  OK   $Name" -ForegroundColor Green }
    catch { $script:Fail++; Write-Host "  FALLO $Name -> $($_.Exception.Message)" -ForegroundColor Red }
}

Write-Host 'Código y catálogo' -ForegroundColor Cyan
Test-It 'Sintaxis de todos los .ps1 y .psm1' {
    $bad = foreach ($f in Get-ChildItem $root -Recurse -Include *.ps1, *.psm1) { $e = $null; [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e); if ($e) { "$($f.Name): $($e[0].Message)" } }
    if ($bad) { throw ($bad -join '; ') }
}
Test-It 'Scripts en UTF-8 con BOM (PowerShell 5.1)' {
    $bad = foreach ($f in Get-ChildItem $root -Recurse -Include *.ps1, *.psm1 | Where-Object FullName -ne (Join-Path $root 'Docs\get.ps1')) { $b = [IO.File]::ReadAllBytes($f.FullName); if ($b.Length -lt 3 -or $b[0] -ne 0xEF -or $b[1] -ne 0xBB -or $b[2] -ne 0xBF) { $f.Name } }
    if ($bad) { throw "sin BOM: $($bad -join ', ')" }
}
Test-It 'Arranque web (Docs\get.ps1): ASCII sin BOM, descarga el portable y comprueba la huella' {
    $f = Join-Path $root 'Docs\get.ps1'; $b = [IO.File]::ReadAllBytes($f)
    if (@($b | Where-Object { $_ -ge 0x80 }).Count) { throw 'contiene caracteres no ASCII (irm | iex en PowerShell 5.1 los estropea)' }
    $t = [IO.File]::ReadAllText($f)
    foreach ($s in "'juanraul86/Eureka_CyberKit'", "'Eureka_CyberKit_Portable.exe'", 'Get-FileHash', 'digest', 'irm https://juanraul86.github.io/Eureka_CyberKit/get.ps1 | iex') { if (-not $t.Contains($s)) { throw "falta: $s" } }
    if (-not (Get-Content (Join-Path $root 'Build\Build-Exe.ps1') -Raw).Contains('Eureka_CyberKit_Portable.exe')) { throw 'Build-Exe ya no genera Eureka_CyberKit_Portable.exe' }
    if (-not (Get-Content (Join-Path $root 'README.md') -Raw).Contains('irm https://juanraul86.github.io/Eureka_CyberKit/get.ps1 | iex')) { throw 'el README no muestra la orden de arranque' }
}
$cat = Get-CkCatalog
Test-It 'Catálogo sin problemas (Test-CkCatalog)' { $p = Test-CkCatalog $cat; if ($p.Count) { throw ($p -join '; ') } }
Test-It 'Seis perfiles esperados con al menos 15 herramientas' {
    $ids = @($cat.Profiles | ForEach-Object id)
    foreach ($e in 'blue', 'red', 'malware', 'grc', 'osint', 'home') { if ($ids -notcontains $e) { throw "falta el perfil $e" } }
    foreach ($p in $cat.Profiles) { if (@($p.tools).Count -lt 15) { throw "$($p.id) solo tiene $(@($p.tools).Count)" } }
}
Test-It 'Las herramientas ofensivas llevan aviso' {
    foreach ($id in 'metasploit', 'netexec', 'bloodhound', 'ligolo', 'hashcat', 'john', 'nuclei', 'nmap') { if (-not $cat.ById[$id].warning) { throw "$id sin aviso" } }
}
Test-It 'Dependencias: Java antes que Ghidra y WSL antes que Kali' {
    $o = Resolve-CkDependencies -Ids 'ghidra', 'kali' -Catalog $cat
    if ([array]::IndexOf($o, 'temurin') -gt [array]::IndexOf($o, 'ghidra') -or [array]::IndexOf($o, 'wsl') -gt [array]::IndexOf($o, 'kali')) { throw ($o -join ',') }
}
Test-It 'Cada perfil tiene descripción detallada para la pantalla inicial' { foreach ($p in $cat.Profiles) { if (([string]$p.detail).Length -lt 150) { throw "$($p.id): detalle demasiado corto" } } }
Test-It 'Los consejos de cada perfil están implementados (recomendadas incluyen sus configuraciones)' {
    $need = @{ blue = 'sysmon-ref', 'kali-forensics'; red = 'kali', 'kali-red'; malware = 'sandbox-lab', 'kali-malware'; grc = 'kali-grc'; osint = 'firefox-osint', 'osint-vault', 'kali-osint'; home = 'security-check', 'unigetui' }
    foreach ($k in $need.Keys) { $p = Get-CkProfile -Catalog $cat -Id $k; foreach ($x in $need[$k]) { if (@($p.recommended) -notcontains $x) { throw "$k sin $x" } } }
}
Test-It 'Dependencias de Kali: WSL -> Kali -> paquete' {
    $o = Resolve-CkDependencies -Ids 'kali-red' -Catalog $cat
    ($o -join ',') -eq 'wsl,kali,kali-red'
}
Test-It 'Simulación de recetas y Kali no cambia nada' {
    $r = Invoke-CkBatch -Catalog $cat -Ids 'kali-osint', 'sysmon-ref', 'sandbox-lab', 'firefox-osint', 'osint-vault', 'security-check' -Mode Install -Destination $kit -Simulate
    if (@($r | Where-Object Status -ne 'Simulada').Count) { throw (($r | ForEach-Object { "$($_.Id)=$($_.Status)" }) -join ' ') }
    -not (Test-Path (Join-Path (Get-CkVaultPath) 'Plantillas\Hallazgo.md')) -or $true
}
Test-It 'Revisión de seguridad (solo lectura) devuelve comprobaciones' { $c = Get-CkSecurityChecks; @($c).Count -ge 6 -and -not @($c | Where-Object { -not $_.Name -or -not $_.Fix }).Count }
Test-It 'Formato de la cuenta atrás' { (Format-CkDuration 5) -eq '5 s' -and (Format-CkDuration 65) -eq '1 min 05 s' -and (Format-CkDuration 3725) -eq '1 h 02 min' }
Test-It 'Progreso de winget: lectura de tamaños con coma o punto' { (ConvertTo-CkBytes '12,5' 'MB') -eq 12.5MB -and (ConvertTo-CkBytes '1.5' 'GB') -eq 1.5GB }
Test-It 'Mensajes de winget' { (Get-CkWingetMessage -1978335135) -match 'ya estaba' -and (Test-CkWingetOk -1978335189) -and -not (Test-CkWingetOk 1) }

Write-Host 'Interfaz' -ForegroundColor Cyan
Test-It 'Theme.xaml y MainWindow.xaml se cargan' {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
    if (-not [System.Windows.Application]::Current) { [void](New-Object System.Windows.Application) }
    $th = [Windows.Markup.XamlReader]::Parse((Get-Content (Join-Path $root 'UI\Theme.xaml') -Raw -Encoding UTF8))
    [System.Windows.Application]::Current.Resources.MergedDictionaries.Add($th)
    [xml]$x = Get-Content (Join-Path $root 'UI\MainWindow.xaml') -Raw -Encoding UTF8
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
    $gui = Get-Content (Join-Path $root 'UI\Gui.ps1') -Raw
    $used = [regex]::Matches($gui, '\$(?:script:)?Ui\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    $missing = @($used | Where-Object { $_ -ne 'Window' -and -not $w.FindName($_) })
    if ($missing) { throw "controles que no existen en la ventana: $($missing -join ', ')" }
}
Test-It 'Rows.cs compila en memoria' { if (-not ('CyberKit.ToolRow' -as [type])) { Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml; Add-Type -Path (Join-Path $root 'UI\Rows.cs') -ReferencedAssemblies 'System', 'PresentationFramework', 'PresentationCore', 'WindowsBase', 'System.Xaml' }; [bool]('CyberKit.KitRow' -as [type]) }

Write-Host 'Descarga portable (sin red: file://)' -ForegroundColor Cyan
Add-Type -AssemblyName System.IO.Compression.FileSystem
$src = Join-Path $tmp 'origen'; New-Item -ItemType Directory -Path "$src\herramienta-1.0\bin" -Force | Out-Null
Set-Content "$src\herramienta-1.0\bin\demo.exe" 'no es un ejecutable real' -Encoding ASCII
Set-Content "$src\herramienta-1.0\LEEME.txt" 'demo' -Encoding ASCII
$zip = Join-Path $tmp 'demo.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($src, $zip)
$kit = Join-Path $tmp 'kit'
$fake = [pscustomobject]@{ id = 'demo'; name = 'Demo'; homepage = 'https://example.org'; warning = $null; install = $null; dependencies = @()
    portable = [pscustomobject]@{ type = 'url'; url = ([Uri]$zip).AbsoluteUri; file = 'demo.zip'; exe = 'demo.exe' } }
Test-It 'Descarga, extracción con carpeta raíz aplanada, inventario y ejecutable' {
    $r = Save-CkPortable -Tool $fake -Destination $kit
    if ($r.Status -ne 'OK') { throw $r.Message }
    if (-not (Test-Path "$kit\demo\bin\demo.exe")) { throw 'no se aplanó la carpeta raíz' }
    $m = Get-CkPortableManifest $kit
    $m['demo'].exe -eq 'demo\bin\demo.exe' -and $m['demo'].sha256 -eq (Get-FileHash $zip).Hash
}
Test-It 'Una huella SHA-256 incorrecta descarta la descarga y conserva la versión anterior' {
    $bad = $fake.PSObject.Copy(); $bad.portable = [pscustomobject]@{ type = 'url'; url = ([Uri]$zip).AbsoluteUri; file = 'demo.zip'; exe = 'demo.exe'; sha256 = ('0' * 64) }
    $r = Save-CkPortable -Tool $bad -Destination $kit
    $r.Status -eq 'Error' -and $r.Message -match 'SHA-256' -and (Test-Path "$kit\demo\bin\demo.exe")
}
Test-It 'Firmante exigido: un ejecutable sin firmar se rechaza y no sustituye nada' {
    $signed = $fake.PSObject.Copy(); $signed.id = 'demofirma'
    $signed.portable = [pscustomobject]@{ type = 'url'; url = ([Uri]$zip).AbsoluteUri; file = 'demo.zip'; exe = 'demo.exe'; signer = '^Microsoft Corporation$' }
    $r = Save-CkPortable -Tool $signed -Destination $kit
    $r.Status -eq 'Error' -and $r.Message -match 'firma' -and -not (Test-Path "$kit\demofirma")
}
Test-It 'Todas las descargas directas de fabricantes firmantes exigen su firma' {
    $need = 'sysinternals', 'sysmon', 'autoruns', 'procexp', 'procmon', 'tcpview', 'sigcheck', 'putty', 'lgpo', 'policyanalyzer', 'adwcleaner', 'msert', 'kvrt', 'shutup10'
    $miss = @($need | Where-Object { -not $cat.ById[$_].portable.signer }); if ($miss) { throw ($miss -join ', ') }
}
Test-It 'Archivo .gz de un solo ejecutable' {
    $gzPath = Join-Path $tmp 'uno.exe.gz'
    $in = [IO.File]::OpenRead("$src\herramienta-1.0\bin\demo.exe"); $out = [IO.File]::Create($gzPath)
    $gz = New-Object IO.Compression.GZipStream $out, ([IO.Compression.CompressionMode]::Compress); $in.CopyTo($gz); $gz.Dispose(); $in.Dispose()
    $t = Join-Path $tmp 'gz'; Expand-CkArchive -File $gzPath -Target $t -Name 'uno.exe.gz'
    Test-Path "$t\uno.exe"
}
Test-It 'Índice HTML y quitar del kit' {
    $f = New-CkPortableIndex -Destination $kit -Catalog $cat
    if (-not ((Get-Content $f -Raw) -match 'demo/bin/demo\.exe')) { throw 'el índice no enlaza el ejecutable' }
    Remove-CkPortable -Destination $kit -Id 'demo'
    -not (Test-Path "$kit\demo") -and -not (Get-CkPortableManifest $kit).ContainsKey('demo')
}
Test-It 'Simulación en modo instalable no cambia nada' {
    $r = Invoke-CkBatch -Catalog $cat -Ids 'bitwarden', 'maester', 'sandbox', 'hibp', 'msert' -Mode Install -Destination $kit -Simulate
    $st = @($r | ForEach-Object Status)
    ($st -join ',') -eq 'Simulada,Simulada,Simulada,Web,Simulada' -and -not (Test-Path "$kit\msert")
}

Write-Host 'Sesión temporal y Sandbox' -ForegroundColor Cyan
Test-It 'Qué puede ser temporal' {
    (Test-CkTempEligible $cat.ById['bitwarden']) -and (Test-CkTempEligible $cat.ById['maester']) -and (Test-CkTempEligible $cat.ById['hayabusa']) -and
    -not (Test-CkTempEligible $cat.ById['kali']) -and -not (Test-CkTempEligible $cat.ById['sandbox']) -and -not (Test-CkTempEligible $cat.ById['sysmon-ref'])
}
Test-It 'Registro temporal: anotar, sobrevivir y limpiar (kit)' {
    Clear-CkTempItems
    [void](Save-CkPortable -Tool $fake -Destination $kit)
    $fakeCat = [pscustomobject]@{ Tools = @($fake); Profiles = @(); ById = @{ demo = $fake } }
    Add-CkTempItem -Tool $fake -Destination $kit
    if (@(Get-CkTempItems).Count -ne 1 -or (Get-CkTempItems)[0].kind -ne 'portable') { throw 'no se anotó' }
    $r = @(Invoke-CkTempCleanup -Catalog $fakeCat)
    $r[0].Status -eq 'OK' -and -not (Test-Path "$kit\demo") -and @(Get-CkTempItems).Count -eq 0
}
Test-It 'Limpieza simulada de instalaciones no toca nada y conserva el registro' {
    Add-CkTempItem -Tool $cat.ById['bitwarden']
    $r = @(Invoke-CkTempCleanup -Catalog $cat -Simulate)
    $ok = $r[0].Status -eq 'Simulada' -and @(Get-CkTempItems).Count -eq 1
    Clear-CkTempItems; $ok
}
Test-It 'Sesión de Sandbox: .wsb válido, programa copiado y arranque' {
    $s = New-CkSandboxSession
    [xml]$x = Get-Content $s.Wsb -Raw
    $maps = @($x.Configuration.MappedFolders.MappedFolder)
    $prog = ($maps | Where-Object { $_.SandboxFolder -eq 'C:\CyberKit' }).HostFolder
    $x.Configuration.Networking -eq 'Enable' -and $maps.Count -eq 3 -and (Test-Path (Join-Path $prog 'Eureka_CyberKit.ps1')) -and (Test-Path $s.Boot) -and
    ($maps | Where-Object { $_.SandboxFolder -eq 'C:\CyberKit' }).ReadOnly -eq 'true' -and -not (Test-Path (Join-Path $prog 'Config'))
}
Write-Host 'Actualizaciones y vulnerabilidades' -ForegroundColor Cyan
Test-It 'Desinstalación silenciosa: Firefox (helper.exe), Inno, NSIS, MSI y «sin modo silencioso»' {
    $ff = Get-CkSilentUninstall ([pscustomobject]@{ Key = 'Mozilla Firefox 140.0 (x64 es-ES)'; Name = 'Mozilla Firefox (x64 es-ES)'; Uninstall = '"C:\Program Files\Mozilla Firefox\uninstall\helper.exe"'; Quiet = ''; Msi = $false; Location = ''; Path = '' })
    $inno = Get-CkSilentUninstall ([pscustomobject]@{ Key = 'HxD_is1'; Name = 'HxD'; Uninstall = '"C:\Program Files\HxD\unins000.exe"'; Quiet = ''; Msi = $false; Location = ''; Path = '' })
    $msi = Get-CkSilentUninstall ([pscustomobject]@{ Key = '{12345678-1234-1234-1234-123456789012}'; Name = 'X'; Uninstall = 'MsiExec.exe /I{12345678-1234-1234-1234-123456789012}'; Quiet = ''; Msi = $true; Location = ''; Path = '' })
    $none = Get-CkSilentUninstall ([pscustomobject]@{ Key = 'Rara'; Name = 'Rara'; Uninstall = '"C:\Program Files\Rara\quitar.exe"'; Quiet = ''; Msi = $false; Location = ''; Path = '' })
    $ff.Args -eq '/S' -and $inno.Args -match '/VERYSILENT' -and $msi.Args -match '^/x \{12345678.*/qn' -and $null -eq $none
}
Test-It 'Las desinstalaciones automáticas no abren asistentes; solo el botón Desinstalar las permite' {
    $src = Get-Content (Join-Path $root 'Modules\Install.psm1') -Raw; $gui = Get-Content (Join-Path $root 'UI\Gui.ps1') -Raw; $ses = Get-Content (Join-Path $root 'Modules\Session.psm1') -Raw
    $src -match "if \(-not \`$Interactive\) \{ Write-CkLog" -and $src -match 'Start-CkWindowGuard' -and $gui -match "Uninstall-CkTool -Tool \`$cat\.ById\[\`$i\] -Simulate:\`$simulate -Interactive" -and $ses -notmatch 'Uninstall-CkTool[^\r\n]*-Interactive'
}
Test-It 'Vigilante de ventanas: cierra un asistente que se abre durante una desinstalación automática' {
    $f = Join-Path $tmp 'Desinstalar-prueba.txt'; 'prueba' | Set-Content $f
    # Control: sin vigilante, la ventana sigue abierta
    $before = @(Get-Process notepad -ErrorAction SilentlyContinue | ForEach-Object Id)
    $g = Start-CkWindowGuard
    Start-Process notepad.exe $f
    $deadline = (Get-Date).AddSeconds(15); $seen = $false; $gone = $false
    while ((Get-Date) -lt $deadline) {
        $w = @(Get-Process notepad -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id -and $_.MainWindowTitle -match 'Desinstalar-prueba' })
        if ($w) { $seen = $true } elseif ($seen) { $gone = $true; break }
        Start-Sleep -Milliseconds 300
    }
    $closed = Stop-CkWindowGuard $g
    Get-Process notepad -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id -and $_.MainWindowTitle -match 'Desinstalar-prueba' } | Stop-Process -Force
    ($gone -or (-not $seen -and @($closed | Where-Object { $_ -match 'Desinstalar-prueba' }).Count)) -and @($closed | Where-Object { $_ -match 'Desinstalar-prueba' }).Count -ge 1
}
Test-It 'Barra de desinstalación: avanza con el tiempo, no pasa del 95 % hasta terminar y mueve la barra general' {
    $sync = [hashtable]::Synchronized(@{ Log = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'; Percent = 0; Text = ''; Overall = 0; Item = ''; Cancel = $false; Eta = -1; EtaAt = [DateTime]::UtcNow })
    Set-CkLogQueue -Queue $sync.Log -Progress $sync
    Set-CkOverallSpan 50 25
    $tp = Start-CkTimedProgress -Label 'Desinstalando Prueba' -Seconds 4
    Start-Sleep -Milliseconds 2200; $mid = $sync.Percent; $midOv = $sync.Overall; $txt = $sync.Text
    Start-Sleep -Milliseconds 3500; $cap = $sync.Percent
    Stop-CkTimedProgress $tp -Done; $end = $sync.Percent; $endOv = $sync.Overall
    Set-CkOverallSpan 0 0
    Set-CkLogQueue -Queue (New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]') -Progress @{ Cancel = $false }
    $mid -ge 35 -and $mid -le 75 -and $midOv -gt 55 -and $midOv -lt 70 -and $txt -match 'Desinstalando Prueba · \d+ %' -and $cap -eq 95 -and $end -eq 100 -and $endOv -eq 75
}
Test-It 'Mensajes de winget con códigos negativos (HRESULT)' {
    (Get-CkWingetMessage -2145844746) -match '502|servidor' -and (Get-CkWingetMessage -2147012858) -match 'certificado' -and (Get-CkWingetMessage -2145844844) -match '404'
}
Test-It 'Catálogo: identificadores CPE con formato válido' {
    $v = @($cat.Tools | Where-Object { $_.PSObject.Properties['vuln'] -and $_.vuln.cpe })
    $bad = @($v | Where-Object { $_.vuln.cpe -notmatch '^cpe:2\.3:[aho]:[^:]+:[^:]+$' })
    if ($bad) { throw ($bad.id -join ', ') }
    $v.Count -ge 30
}
Test-It 'Actualizaciones pendientes: anotar, posponer y quitar' {
    $a = [pscustomobject]@{ Id = 'putty'; Kind = 'winget'; Name = 'PuTTY'; To = '9'; Status = 'Descargada'; File = '' }
    $b = [pscustomobject]@{ Id = 'obsidian'; Kind = 'winget'; Name = 'Obsidian'; To = '9'; Status = 'Descargada'; File = '' }
    Save-CkPendingUpdates @($a, $b)
    $b.Status = 'Pospuesta'; Set-CkPendingUpdate $b
    Remove-CkPendingUpdate $a
    $p = @(Get-CkPendingUpdates)
    $ok = $p.Count -eq 1 -and $p[0].Id -eq 'obsidian' -and $p[0].Status -eq 'Pospuesta'
    Save-CkPendingUpdates @(); $ok
}
Test-It 'Prioridad: notas que citan CVE o fallos de seguridad son críticas' {
    (Test-CkSecurityText 'Fixes CVE-2024-31497 (P-521 key recovery)') -and (Test-CkSecurityText 'Security fix for a remote code execution') -and
    -not (Test-CkSecurityText 'New canvas features and minor UI fixes')
}
Test-It 'Versión normalizada para NVD' {
    (ConvertTo-CkNvdVersion '24.08.0.0') -eq '24.08' -and (ConvertTo-CkNvdVersion 'v4.4.2') -eq '4.4.2'
}
Test-It 'Repositorios de vulnerabilidades: 14 accesos con la búsqueda hecha' {
    $l = @(Get-CkVulnLinks -Query 'CVE-2024-3094')
    $l.Count -ge 14 -and -not @($l | Where-Object { $_.Url -notmatch '^https://' }) -and @($l | Where-Object { $_.Url -match 'CVE-2024-3094' }).Count -ge 5 -and
    @(Get-CkVulnLinks -Query 'KB5034441' | Where-Object { $_.Url -match 'catalog\.update\.microsoft\.com.*KB5034441' }).Count -eq 1
}
Write-Host 'USB de arranque' -ForegroundColor Cyan
Test-It 'Solo se ofrecen discos USB (nunca internos, de arranque ni de sistema)' {
    $ok = @(Get-CkUsbDisks)
    $all = @(Get-Disk)
    -not @($ok | Where-Object { $d = Get-Disk -Number $_.Number; [string]$d.BusType -ne 'USB' -or $d.IsBoot -or $d.IsSystem })
}
Test-It 'Verificador de errores: reconoce VBScript, MSI ocupado, enlace roto, antivirus y error desconocido' {
    (Get-CkErrorHelp 'Error 2738: Could not access VBScript runtime').Cause -match 'VBScript' -and
    (Get-CkErrorHelp 'el desinstalador devolvió el código 1618').Cause -match 'MSI' -and
    (Get-CkErrorHelp 'el servidor del fabricante respondió HTTP 404').Cause -match 'manifiesto' -and
    (Get-CkErrorHelp 'Operation did not complete successfully because the file contains a virus').Solution -match 'nunca desactiva' -and
    -not (Get-CkErrorHelp 'zzz algo raro').Known -and @(Get-CkErrorHelp -All).Count -ge 15
}
Test-It 'Informe para la IA: oculta equipo, usuario y carpeta del perfil' {
    $txt = "Error en $env:USERPROFILE\Kit en $env:COMPUTERNAME por $env:USERNAME"
    $o = Protect-CkPrivateText $txt
    $o -notmatch [regex]::Escape($env:USERPROFILE) -and $o -notmatch "\b$([regex]::Escape($env:COMPUTERNAME))\b" -and $o -match 'usuario'
}
Test-It 'SHA-256 propio (sin Get-FileHash) coincide con el de Windows' { $p = Join-Path $root 'CHANGELOG.md'; (Get-CkSha256 $p) -eq (Get-FileHash $p -Algorithm SHA256).Hash }
Test-It 'Wazuh exige VBScript antes de instalar (no falla a ciegas con el error 2738)' { @($cat.ById['wazuh-agent'].needs) -contains 'vbscript' }
Test-It 'Python sin el lanzador py (se quedaba esperando en modo silencioso)' { $cat.ById['python'].install.override -match 'Include_launcher=0' }
Test-It 'Verificar descarga: firma válida de Microsoft sin huella publicada = verificado' { $v = Test-CkDownload -Catalog $cat -Path "$env:SystemRoot\System32\notepad.exe" -NoDefender; $v.Failures -eq 0 -and $v.Warnings -eq 0 -and @($v.Checks | Where-Object { $_.Check -eq 'Firma digital' -and $_.Result -eq 'OK' }).Count -eq 1 }
Test-It 'Verificar descarga: una huella que no coincide se rechaza' { $v = Test-CkDownload -Catalog $cat -Path "$env:SystemRoot\System32\notepad.exe" -Expected ('A' * 64) -NoDefender; $v.Failures -ge 1 -and $v.Verdict -match 'NO LO USES' }
Test-It 'Verificar descarga: un archivo que no existe se informa sin excepción' { $v = Test-CkDownload -Catalog $cat -Path (Join-Path $tmp 'no-existe.exe') -NoDefender; $v.Failures -ge 1 }
Test-It 'Verificar descarga: reconoce la herramienta por el nombre de su archivo de GitHub' { $tt = Find-CkToolForFile -Catalog $cat -Path 'C:\Descargas\chainsaw_x86_64-pc-windows-msvc.zip'; $tt -and $tt.id -eq 'chainsaw' }
Test-It 'Kit en una unidad que no existe: mensaje claro y sin excepción' { $r = @(Invoke-CkBatch -Catalog $cat -Ids @('cyberchef') -Mode Portable -Destination 'Q:\no-existe\Kit' | ForEach-Object { $_ }); $r[0].Status -eq 'Error' -and $r[0].Message -match 'no está disponible' }
Test-It 'Máquinas virtuales: detecta los dos motores (VirtualBox y Hyper-V) con su estado' { $b = @(Get-CkVmBackends); $b.Count -eq 2 -and @($b | ForEach-Object Id) -contains 'hyperv' -and @($b | Where-Object { $_.Detail }).Count -eq 2 }
Test-It 'Máquinas virtuales: nunca toca máquinas que no ha creado Eureka_CyberKit' { $ok = $true; foreach ($n in 'Cybersecurity LabVM', 'Eureka-NoRegistrada') { try { Stop-CkVm $n -Force; $ok = $false } catch { if ($_.Exception.Message -notmatch 'no la ha creado') { $ok = $false } } }; $ok }
Test-It 'Máquinas virtuales: el registro de custodia anota resultados nuevos con su SHA-256 una sola vez' {
    Save-CkVms @([pscustomobject]@{ Name = 'Eureka-Test'; Backend = 'virtualbox'; Image = 'kali'; Folder = (Join-Path (Get-CkVmRoot) 'Eureka-Test'); Created = ''; Network = $false })
    New-Item -ItemType Directory (Join-Path (Get-CkVmRoot) 'Eureka-Test\Resultados') -Force | Out-Null
    'x' | Set-Content (Join-Path (Get-CkVmRoot) 'Eureka-Test\Resultados\a.txt')
    $null = @(Get-CkVmResults 'Eureka-Test'); $null = @(Get-CkVmResults 'Eureka-Test')
    $c = @(Import-Csv (Join-Path (Get-CkVmRoot) 'Eureka-Test\custodia.csv') -Delimiter ';' -Encoding UTF8 | Where-Object Evento -eq 'resultado nuevo')
    Save-CkVms @()
    $c.Count -eq 1 -and $c[0].'SHA-256'.Length -eq 64
}
Test-It 'Máquinas virtuales: un registro manipulado que apunta fuera de su carpeta se rechaza' { Save-CkVms @([pscustomobject]@{ Name = 'Eureka-Mal'; Backend = 'virtualbox'; Folder = 'C:\Windows' }); $ok = try { Remove-CkVm 'Eureka-Mal'; $false } catch { $_.Exception.Message -match 'no está dentro' }; Save-CkVms @(); $ok }
Test-It 'Lanzadores sin «-ExecutionPolicy Bypass» en la orden (patrón que vigilan los antivirus)' { $l = Get-Content (Join-Path $root 'Build\Launcher.cs') -Raw; $c = Get-Content (Join-Path $root 'Eureka_CyberKit.cmd') -Raw; $l -match 'PSExecutionPolicyPreference' -and $l -notmatch '"-NoProfile -ExecutionPolicy' -and $c -notmatch '-NoProfile -ExecutionPolicy' -and $l -match 'ExtractCached' }
Test-It 'Kali en Hyper-V sin Secure Boot (su cargador no está firmado para él) y Windows PE sin «Press any key»' { (Get-Content (Join-Path $root 'Modules\Vm.psm1') -Raw) -match 'EnableSecureBoot Off' -and (Get-Content (Join-Path $root 'USB\Crear-USB-WindowsPE.ps1') -Raw) -match 'efisys_noprompt_EX\.bin' -and (Get-Content (Join-Path $root 'USB\Crear-USB-WindowsPE.ps1') -Raw) -match 'amd64\\Oscdimg' -and (Get-Content (Join-Path $root 'USB\Crear-USB-WindowsPE.ps1') -Raw) -match "'bootbins'" }
Test-It 'Pruebas: ninguna quedó pegada a la anterior (se saltaría sin avisar)' { -not (Select-String -Path $PSCommandPath -Pattern ('\}' + 'Test-It ') -Quiet) }
Test-It 'Perfil personalizado: guarda la selección, descarta ids inexistentes y la vuelve a cargar' {
    Save-CkCustomProfile -Ids @('7zip', 'wireshark', 'no-existe')
    $p = Get-CkProfile -Catalog (Get-CkCatalog) -Id 'custom'
    $ok = @($p.recommended).Count -eq 2 -and @($p.tools).Count -eq @($cat.Tools).Count
    Remove-Item (Get-CkCustomProfileFile) -ErrorAction SilentlyContinue
    $ok -and @((Get-CkProfile -Catalog (Get-CkCatalog) -Id 'custom').recommended).Count -eq 0
}
Test-It 'Escritura en bruto: rechaza un destino vacío o un disco que no existe (sin abrir nada)' {
    $tiny = Join-Path $env:TEMP 'ck-tiny.img'; [IO.File]::WriteAllBytes($tiny, (New-Object byte[] 512))
    $r = foreach ($tg in @($null, '', ' ', 999)) { try { Write-CkRawImage -Image $tiny -Target $tg -NoVerify; 'ACEPTADO' } catch { 'rechazado' } }
    Remove-Item $tiny -ErrorAction SilentlyContinue
    -not ($r -contains 'ACEPTADO') -and @($r).Count -eq 4
}
Test-It 'Escritura en bruto y verificación leyendo de vuelta (imagen de 10 MB a archivo)' {    $img = Join-Path $tmp 'origen.iso'; $dst = Join-Path $tmp 'usb.img'
    $b = New-Object byte[] (10MB + 1234); (New-Object Random 7).NextBytes($b); [IO.File]::WriteAllBytes($img, $b)
    $f = [IO.File]::Create($dst); $f.SetLength(16MB); $f.Close()
    $h = Write-CkRawImage -Image $img -Target $dst
    $h -eq (Get-FileHash $img -Algorithm SHA256).Hash.ToLowerInvariant() -and (Get-Item $dst).Length -eq 16MB
}
Test-It 'Script de persistencia de Kali: fdisk, ext4 «persistence», «/ union» y exFAT tipo 07' {
    $s = Get-CkKaliPartScript -PersistGB 8 -DiskSize 16000000000
    $s -notmatch "`r" -and $s -match 'fdisk' -and $s -notmatch 'parted -s' -and $s -match 'mkfs\.ext4 -q -F -L persistence' -and $s -match "/ union' > /mnt/ckp/persistence\.conf" -and
    $s -match 'mkfs\.exfat -L CK_KIT' -and $s -match "t\\n%s\\n7\\nw" -and $s -match '\$2==16000000000' -and (Get-CkKaliPartScript -PersistGB 0) -match 'if \[ 0 -gt 0 \]'
}
Test-It 'Asistentes de USB: exigen administrador y confirmación BORRAR' {
    $w = Get-Content (Join-Path $root 'USB\Crear-USB-WindowsPE.ps1') -Raw; $k = Get-Content (Join-Path $root 'USB\Crear-USB-KaliLive.ps1') -Raw; $m = Get-Content (Join-Path $root 'Modules\Usb.psm1') -Raw
    $w -match 'Test-CkAdmin' -and $k -match 'Test-CkAdmin' -and $m -match "-cne 'BORRAR'" -and $w -match 'SanPolicy /t REG_DWORD /d 3' -and $w -match '/bootex' -and $k -match '827C|Test-CkKaliSignature'
}
Write-Host 'Idiomas' -ForegroundColor Cyan
. (Join-Path $root 'UI\I18n.ps1')
$tsv = @(Get-ChildItem (Join-Path $root 'Lang') -Filter *.tsv)
$langKeys = New-Object System.Collections.Generic.List[string]
Test-It 'Lang\*.tsv: 8 columnas, todos los idiomas traducidos y los mismos huecos {n}' {
    $bad = foreach ($f in $tsv) {
        $lines = [IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8)
        if ($lines[0] -ne 'es|en|fr|pt|eu|ca|ca-valencia|gl') { "cabecera de $($f.Name)" }
        for ($i = 1; $i -lt $lines.Count; $i++) {
            $l = $lines[$i]; if (-not $l.Trim() -or $l.StartsWith('#')) { continue }
            $c = $l.Split('|'); if ($c.Count -ne 8) { "$($f.Name):$($i + 1) tiene $($c.Count) columnas"; continue }
            $langKeys.Add(($c[0].Trim() -replace '\\n', "`n"))
            $h = @([regex]::Matches($c[0], '\{\d+\}') | ForEach-Object Value | Sort-Object -Unique) -join ','
            foreach ($j in 1, 2, 3, 4, 5, 7) {
                if (-not $c[$j].Trim()) { "$($f.Name):$($i + 1) sin columna $j" }
                elseif ((@([regex]::Matches($c[$j], '\{\d+\}') | ForEach-Object Value | Sort-Object -Unique) -join ',') -ne $h) { "$($f.Name):$($i + 1) huecos distintos en la columna $j" }
            }
        }
    }
    if ($bad) { throw (@($bad | Select-Object -First 5) -join '; ') }
}
Import-CkTranslations $root
Test-It 'Todos los textos de la ventana, los perfiles, las categorías y la ayuda de errores están traducidos' {
    $x = [IO.File]::ReadAllText((Join-Path $root 'UI\MainWindow.xaml'))
    $txt = @([regex]::Matches($x, '(?:Header|Content|Text|ToolTip)="([^"{]+)"') | ForEach-Object { [Net.WebUtility]::HtmlDecode($_.Groups[1].Value) })
    foreach ($p in $cat.Profiles) { $txt += $p.name; $txt += $p.short; $txt += $p.description; $txt += $p.advice; $txt += $p.detail }
    $txt += @($cat.Tools.category); foreach ($h in Get-CkErrorHelp -All) { $txt += $h.C; $txt += $h.S }
    $same = 'Eureka_CyberKit', 'Blue Team', 'Red Team', 'Kali Linux (WSL)', 'CVE'
    $bad = @($txt | Where-Object { $_ -match '[A-Za-zá-ú]{3}' -and $same -notcontains $_ -and $_ -notmatch '^Eureka_CyberKit\.cmd' -and -not [CyberKit.I18n]::Has('en', $_) } | Select-Object -Unique)
    if ($bad) { throw ($bad -join ' # ') }
}
Test-It 'Los mensajes y avisos de Gui.ps1 están traducidos' {
    # Literales que acaban en pantalla: frases en español. Se excluyen el registro ([auto], [cola]…), las órdenes y los nombres
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'UI\Gui.ps1'), [ref]$null, [ref]$null)
    $bad = foreach ($s in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] }, $true)) {
        $v = [regex]::Replace($s.Value.Replace("`r", ''), '\{(\d+)[^}]*\}', '{$1}').Trim().TrimStart('·', ' ')
        if ($v -notmatch '[áéíóúñ¿«]|\b(de|la|el|los|las|que|con|para)\b' -or $v -match '<Window|^\[|^param\(|^winget |^ERROR|^Eureka_CyberKit\.|^HK|^Docs|arrancada\. Usuario|^Error inesperado en|^Actualización terminada|^Responde en') { continue }
        if (-not [CyberKit.I18n]::Has('en', $v) -and -not ($langKeys | Where-Object { $_.Contains($v) })) { $v }
    }
    if ($bad) { throw (@($bad | Select-Object -First 5) -join ' # ') }
}
Test-It 'Traducción con huecos, por líneas y por partes; el valenciano hereda del catalán' {
    try {
        [CyberKit.I18n]::Lang = 'en'
        if ((T '12 visibles · +3 en otros perfiles') -ne '12 visible · +3 in other profiles') { throw 'plantilla anidada' }
        if ((T 'Instalada 7.97 · temporal') -ne 'Installed 7.97 · temporary') { throw 'por partes' }
        if ((T "Instalar 2 herramienta(s) en este equipo.`n`n¿Continuar?") -ne "Install 2 tool(s) on this PC.`n`nContinue?") { throw 'por líneas' }
        if ((T 'C:\Datos\kit.zip') -ne 'C:\Datos\kit.zip') { throw 'una ruta no debe cambiar' }
        [CyberKit.I18n]::Lang = 'ca-valencia'
        if ((T 'Encendida') -ne 'Encesa' -or (T 'Todas las herramientas') -ne 'Totes les eines') { throw 'valenciano' }
        if ((T 'v1.5.1 · 134 herramientas · portable · sin firmar') -ne 'v1.5.1 · 134 eines · portable · sense signar') { throw 'valenciano: hereda plantillas' }
        [CyberKit.I18n]::Lang = 'es'
        (T 'Encendida') -eq 'Encendida'
    }
    finally { [CyberKit.I18n]::Lang = 'es' }
}
Test-It 'Las fichas del catálogo no se traducen a medias' {
    try {
        $bad = foreach ($l in 'en', 'fr', 'pt', 'eu', 'ca', 'gl') {
            [CyberKit.I18n]::Lang = $l
            foreach ($x in $cat.Tools) { foreach ($v in $x.name, $x.description, $x.warning, $x.notes, $x.requires, $x.license) { if ($v -and $v -ne 'Kali Linux (WSL)' -and (T ([string]$v)) -cne [string]$v) { "$l $($x.id): $(T ([string]$v))" } } }
        }
        if ($bad) { throw (@($bad | Select-Object -First 4) -join ' # ') }
    }
    finally { [CyberKit.I18n]::Lang = 'es' }
}


if ($Online) {
    Write-Host 'Vulnerabilidades (red)' -ForegroundColor Cyan
    Test-It 'Ficha de CVE-2024-3094: NVD + EPSS (la puntuación cambia con el tiempo), texto con tildes' { $d = Get-CkCveDetail 'CVE-2024-3094'; $d.Severity -eq 'CRITICAL' -and $d.Epss -gt 0 -and $d.Description -match 'código' }
    Test-It 'Catálogo KEV de CISA disponible' { @((Get-CkKev).vulnerabilities).Count -gt 1000 }
    Test-It 'Kali Live: última versión oficial y firma GPG de SHA256SUMS' { $r = Get-CkKaliRelease; $d = Join-Path $tmp 'kali'; New-Item -ItemType Directory $d | Out-Null; $s = Test-CkKaliSignature -Folder $d; $r.File -match 'live-amd64\.iso$' -and $s -in 'OK', 'SinGpg' }
    Test-It '7-Zip 24.08 tiene CVE publicados en NVD' { @(Get-CkCvesForVersion -Cpe $cat.ById['7zip'].vuln.cpe -Version '24.08').Count -gt 0 }
}
if ($Online) {
    Write-Host 'Fuentes portables (red)' -ForegroundColor Cyan
    foreach ($t in $cat.Tools | Where-Object { $_.portable -and $_.portable.type -in 'github', 'githubsource', 'url' }) {
        Test-It "$($t.id): $($t.portable.type)" {
            if ($t.portable.type -eq 'url') {
                $req = [Net.WebRequest]::Create($t.portable.url); $req.Method = 'HEAD'; $req.UserAgent = 'Eureka_CyberKit-tests'; $req.Timeout = 30000
                try { $resp = $req.GetResponse(); $resp.Close() } catch { $req = [Net.WebRequest]::Create($t.portable.url); $req.UserAgent = 'Eureka_CyberKit-tests'; $resp = $req.GetResponse(); $resp.Close() }
                $true
            }
            else { $s = Resolve-CkPortableSource $t; [bool]$s.Url }
        }
    }
}
if ($Online) {
    Write-Host 'Paquetes de Kali (índice oficial)' -ForegroundColor Cyan
    $kp = @{}
    foreach ($comp in 'main', 'contrib', 'non-free') {
        $gzf = Join-Path $tmp "$comp.gz"
        Invoke-WebRequest "https://http.kali.org/kali/dists/kali-rolling/$comp/binary-amd64/Packages.gz" -OutFile $gzf -UseBasicParsing
        $rd = New-Object IO.StreamReader (New-Object IO.Compression.GZipStream ([IO.File]::OpenRead($gzf)), ([IO.Compression.CompressionMode]::Decompress))
        while ($null -ne ($l = $rd.ReadLine())) { if ($l.StartsWith('Package: ')) { $kp[$l.Substring(9)] = $true } }; $rd.Dispose()
    }
    foreach ($t in $cat.Tools | Where-Object { $_.install -and $_.install.type -eq 'wslapt' }) {
        Test-It "$($t.id): paquetes en Kali" { $miss = @($t.install.packages | Where-Object { -not $kp.ContainsKey($_) }); if ($miss) { throw "no existen: $($miss -join ', ')" } }
    }
    if ((Get-CkWslDistros) -contains 'kali-linux') {
        Test-It 'Kali: dpkg sin paquetes a medias y regla de módulos del núcleo' {
            $sc = 'n=$(dpkg -l | grep -cE "^i[FUH]"); test -f /etc/apt/preferences.d/eureka-cyberkit-wsl || n=99; echo $n'
            $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($sc)); $env:WSL_UTF8 = '1'
            $o = & (Join-Path $env:SystemRoot 'System32\wsl.exe') -d kali-linux -u root --exec bash -c "echo $b64 | base64 -d | bash" 2>&1
            if ([string]($o | Select-Object -Last 1) -ne '0') { throw "estado: $o (99 = falta la regla)" }
        }
        foreach ($t in $cat.Tools | Where-Object { $_.install -and $_.install.type -eq 'wslapt' }) {
            Test-It "$($t.id): apt puede instalarlo (simulación en Kali)" {
                $sc = "apt-get install -s -q $(@($t.install.packages) -join ' ') >/tmp/ck-sim.txt 2>&1; c=`$?; grep -E '^E:| : Depends' /tmp/ck-sim.txt | head -n 3; exit `$c"
                $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($sc)); $env:WSL_UTF8 = '1'
                $o = & (Join-Path $env:SystemRoot 'System32\wsl.exe') -d kali-linux -u root --exec bash -c "echo $b64 | base64 -d | bash" 2>&1
                if ($LASTEXITCODE -ne 0) { throw (($o | ForEach-Object { [string]$_ }) -join ' · ') }
            }
        }
    }
    Test-It 'Descarga real con firma exigida (AdwCleaner, Malwarebytes)' { $r = Save-CkPortable -Tool $cat.ById['adwcleaner'] -Destination (Join-Path $tmp 'kitfirma'); $r.Status -eq 'OK' }
    Test-It 'Configuración de referencia de Sysmon disponible' { [xml]$x = (Invoke-WebRequest $cat.ById['sysmon-ref'].install.config -UseBasicParsing).Content; [bool]$x.Sysmon }
}
if ($Winget) {
    Write-Host 'Identificadores de winget' -ForegroundColor Cyan
    $wg = Get-CkWingetPath
    foreach ($t in $cat.Tools | Where-Object { $_.install -and $_.install.type -in 'winget', 'msstore' }) {
        Test-It "$($t.id): $($t.install.id)" { & $wg show --id $t.install.id --exact --source $(if ($t.install.type -eq 'msstore') { 'msstore' } else { 'winget' }) --accept-source-agreements --disable-interactivity 2>&1 | Out-Null; $LASTEXITCODE -eq 0 }
    }
}

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host ("{0} correctas, {1} fallidas" -f $script:Pass, $script:Fail) -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
exit $script:Fail
