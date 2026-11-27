# Install.psm1 - Instalación en el sistema: winget, Microsoft Store, PowerShell Gallery y características de Windows.

function New-CkResult {
    param($Tool, [string]$Status, [string]$Message, [string]$Url)
    [pscustomobject]@{ Id = $Tool.id; Name = $Tool.name; Status = $Status; Message = $Message; Url = $Url }
}

function Get-CkWingetMessage([int]$Code) {
    # Códigos de https://github.com/microsoft/winget-cli/blob/master/doc/windows/package-manager/winget/returnCodes.md
    $u = [uint32]([int64]$Code -band 4294967295L)   # 0xFFFFFFFF sería -1 (Int32) en PowerShell
    $hi = [int64]$u -band 0xFFFF0000L   # sufijo L: sin él, PowerShell lee 0xFFFF0000 como Int32 negativo
    if ($hi -eq 0x80190000L) { return ('el servidor del fabricante respondió HTTP {0}: el enlace del paquete de winget no funciona ahora mismo' -f ($u -band 0xFFFF)) }
    if ([int64]$u -in 0x80072F06L, 0x80072F0DL, 0x80072F8FL) { return 'el certificado del servidor de descarga no es válido' }
    switch ($Code) {
        0 { 'correcto' }
        -1978335189 { 'ya estaba instalada y al día' }               # 0x8A15002B UPDATE_NOT_APPLICABLE
        -1978335135 { 'ya estaba instalada' }                        # 0x8A150061 PACKAGE_ALREADY_INSTALLED
        -1978334967 { 'instalada; hay que reiniciar para terminar' } # 0x8A150109
        -1978335212 { 'winget no encuentra el paquete' }             # 0x8A150014 NO_APPLICATIONS_FOUND
        -1978335226 { 'el instalador del fabricante terminó con error' } # 0x8A150006 SHELLEXEC_INSTALL_FAILED
        -1978335215 { 'el instalador ha fallado' }                    # 0x8A150011
        -1978335224 { 'la huella del instalador no coincide con la de winget' } # 0x8A150008 HASH_MISMATCH
        -1978334975 { 'la aplicación está abierta: ciérrala y vuelve a intentarlo' } # 0x8A150101 PACKAGE_IN_USE
        -1978334974 { 'hay otra instalación en curso' }               # 0x8A150102 INSTALL_IN_PROGRESS
        -1978334972 { 'falta espacio en disco' }                      # 0x8A150104
        -1978334969 { 'requiere reiniciar antes de instalar' }        # 0x8A150107
        -1978334960 { 'ha fallado una dependencia del paquete' }      # 0x8A150110
        1602 { 'cancelada por el usuario' }
        1618 { 'hay otra instalación en curso' }
        3010 { 'instalada; hay que reiniciar para terminar' }
        default { 'código {0} (0x{1:X8})' -f $Code, $u }
    }
}

function Test-CkWingetBusy([int]$Code) { return $Code -in -1978334974, 1618 -or ($script:wgText -match 'otra instalaci.n en curso|another installation is already in progress|1618') }

function Test-CkWingetOk([int]$Code) { return $Code -in 0, -1978335189, -1978335135, -1978334967, 3010 }

function ConvertTo-CkBytes([string]$Num, [string]$Unit) {
    $n = [double]::Parse(($Num -replace ',', '.'), [Globalization.CultureInfo]::InvariantCulture)
    switch ($Unit.ToUpperInvariant()) { 'KB' { $n * 1KB } 'MB' { $n * 1MB } 'GB' { $n * 1GB } default { $n } }
}

function Invoke-CkWinget {
    <# Ejecuta winget leyendo su salida carácter a carácter: las barras de progreso (que winget redibuja con \r)
       alimentan el porcentaje y la cuenta atrás; el resto de líneas van al registro. $Key identifica el paquete
       para recordar cuánto tardó y estimar mejor la próxima vez. Devuelve el código de salida. #>
    param([Parameter(Mandatory)][string[]]$Arguments, [string]$Key = '')
    $winget = Get-CkWingetPath
    if (-not $winget) { throw 'winget no está disponible. Instala o actualiza «Instalador de aplicación» desde Microsoft Store.' }
    $perf = Get-CkPerf
    $instEst = if ($Key -and $perf.Durations["install:$Key"]) { $perf.Durations["install:$Key"] } else { 25 }
    $totalEst = if ($Key -and $perf.Durations[$Key]) { $perf.Durations[$Key] } else { 60 }
    Set-CkEta ([int]$totalEst)
    $psi = New-Object Diagnostics.ProcessStartInfo $winget
    $psi.Arguments = ($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $t0 = [DateTime]::UtcNow; $dl0 = $null; $inst0 = $null
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $sb = New-Object Text.StringBuilder
    $buf = New-Object char[] 4096
    $handle = {
        param([string]$raw)
        $l = $raw.Trim()
        if (-not $l -or $l -match '^[\s\-\\|/]+$') { return }
        if ($l -match '([\d.,]+)\s*(KB|MB|GB)\s*/\s*([\d.,]+)\s*(KB|MB|GB)') {
            $done = ConvertTo-CkBytes $Matches[1] $Matches[2]; $total = ConvertTo-CkBytes $Matches[3] $Matches[4]
            if (-not $script:wgDl0) { $script:wgDl0 = [DateTime]::UtcNow }
            $el = ([DateTime]::UtcNow - $script:wgDl0).TotalSeconds
            if ($total -gt 0) {
                Set-CkProgress ([int](100 * $done / $total)) ('Descargando {0:N1} de {1:N1} MB' -f ($done / 1MB), ($total / 1MB))
                if ($el -gt 0.8 -and $done -gt 0) { Set-CkEta ([int](($total - $done) / ($done / $el) + $instEst)) }
            }
            return
        }
        if ($l -match '^[█▒\s]*(\d{1,3})\s*%$') {
            $pc = [int]$Matches[1]; Set-CkProgress $pc "Instalando $pc %"
            if ($script:wgInst0 -and $pc -ge 5) { $el = ([DateTime]::UtcNow - $script:wgInst0).TotalSeconds; Set-CkEta ([int]($el * (100 - $pc) / $pc)) }
            return
        }
        if ($l -match '[█▒]') { return }
        if ($l -match 'Iniciando la instalaci|Starting package install|Instalando|Installing') {
            if (-not $script:wgInst0) { $script:wgInst0 = [DateTime]::UtcNow; Set-CkProgress -1 'Instalando…'; Set-CkEta ([int]$instEst) }
        }
        $script:wgText += "$l`n"
        Write-CkLog "   $l"
    }
    $script:wgDl0 = $null; $script:wgInst0 = $null; $script:wgText = ''
    while (($n = $p.StandardOutput.Read($buf, 0, $buf.Length)) -gt 0) {
        if (Test-CkCancel) { try { $p.Kill() } catch { }; break }
        for ($i = 0; $i -lt $n; $i++) {
            $ch = $buf[$i]
            if ($ch -eq "`r" -or $ch -eq "`n") { if ($sb.Length) { & $handle $sb.ToString(); [void]$sb.Clear() } }
            else { [void]$sb.Append($ch) }
        }
    }
    if ($sb.Length) { & $handle $sb.ToString() }
    $p.WaitForExit()
    foreach ($l in ($errTask.Result -split "`r?`n" | Where-Object { $_.Trim() })) { Write-CkLog "   $($l.Trim())" }
    $code = $p.ExitCode
    if ($Key -and (Test-CkWingetOk $code)) {
        Save-CkPerf -Key $Key -Seconds ([DateTime]::UtcNow - $t0).TotalSeconds
        if ($script:wgInst0) { Save-CkPerf -Key "install:$Key" -Seconds ([DateTime]::UtcNow - $script:wgInst0).TotalSeconds }
    }
    Set-CkProgress 100 ''; Set-CkEta -1
    return $code
}
function Get-CkPwshPath {
    $c = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $p = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
    if (Test-Path $p) { return $p }
    return $null
}

function Install-CkModule {
    <# Instala un módulo de PowerShell Gallery para el usuario actual. Si hay PowerShell 7 se instala ahí
       (la mayoría de módulos de auditoría de Microsoft 365 lo recomiendan); si no, en Windows PowerShell.
       Windows trae Pester 3.4 firmado por Microsoft: si un módulo necesita un Pester nuevo (Maester), se reintenta
       solo para ese conflicto con -SkipPublisherCheck. #>
    param([Parameter(Mandatory)][string]$Module)
    if ($Module -notmatch '^[\w.-]+$') { throw "Nombre de módulo no válido: $Module" }
    $pwsh = Get-CkPwshPath
    $exe = if ($pwsh) { $pwsh } else { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
    # La salida de error del proceso hijo no debe cortar esta función (con Stop, la primera línea de stderr lanzaría
    # una excepción aquí y nunca llegaría el reintento): se lee el texto y se decide.
    $ErrorActionPreference = 'Continue'
    foreach ($extra in '', ' -SkipPublisherCheck') {
        $cmd = "`$ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; " +
               "if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue)) { Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null }; " +
               "Install-Module -Name '$Module' -Repository PSGallery -Scope CurrentUser -Force -AllowClobber$extra; (Get-InstalledModule -Name '$Module').Version.ToString()"
        $out = & $exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command $cmd 2>&1
        $code = $LASTEXITCODE
        $text = ($out | ForEach-Object { [string]$_ }) -join "`n"
        if ($code -eq 0) { return [pscustomobject]@{ Version = ($text -split "`n" | Where-Object { $_ -match '^\d' } | Select-Object -Last 1); Shell = $(if ($pwsh) { 'PowerShell 7' } else { 'Windows PowerShell' }) } }
        if ($extra -or $text -notmatch "Microsoft-signed module named 'Pester'") { break }
        Write-CkLog '   Conflicto con el Pester 3.4 que trae Windows: se reintenta solo para ese módulo con -SkipPublisherCheck'
    }
    throw ("Install-Module falló: " + ($text -split "`n" | Where-Object { $_ } | Select-Object -Last 3) -join ' ')
}

function Uninstall-CkModule {
    <# Quita un módulo de las dos versiones de PowerShell (pudo instalarse en cualquiera) y borra sus carpetas
       de usuario si alguna queda. #>
    param([Parameter(Mandatory)][string]$Module)
    if ($Module -notmatch '^[\w.-]+$') { throw "Nombre de módulo no válido: $Module" }
    $ErrorActionPreference = 'Continue'   # un aviso por stderr del proceso hijo no debe cortar la desinstalación
    $shells = @((Get-CkPwshPath), (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')) | Where-Object { $_ }
    foreach ($s in $shells) { & $s -NoProfile -NonInteractive -Command "Get-InstalledModule -Name '$Module' -AllVersions -ErrorAction SilentlyContinue | Uninstall-Module -Force -ErrorAction SilentlyContinue" 2>&1 | Out-Null }
    $docs = [Environment]::GetFolderPath('MyDocuments')
    $left = @()
    foreach ($base in (Join-Path $docs 'PowerShell\Modules'), (Join-Path $docs 'WindowsPowerShell\Modules')) {
        $p = Join-Path $base $Module
        if (Test-Path $p) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue; if (Test-Path $p) { $left += $p } }
    }
    return ($left.Count -eq 0)
}

function Install-CkTool {
    <# Instala una herramienta en el sistema según su catálogo. Devuelve un objeto resultado. #>
    param([Parameter(Mandatory)]$Tool, [switch]$Simulate)
    $i = $Tool.install
    if (-not $i) {
        if ($Tool.portable) { return New-CkResult $Tool 'Omitida' 'No tiene instalador: usa el modo portable para descargarla.' }
        return New-CkResult $Tool 'Omitida' 'No tiene método de instalación.'
    }
    if ($Tool.warning) { Write-CkLog "Aviso ($($Tool.name)): $($Tool.warning)" WARN }
    # Requisitos de Windows que el instalador da por hechos (p. ej. el MSI de Wazuh usa VBScript, que Windows está retirando)
    if ($Tool.PSObject.Properties['needs'] -and @($Tool.needs) -contains 'vbscript' -and -not (Test-Path (Join-Path $env:SystemRoot 'System32\vbscript.dll'))) {
        $m = 'Su instalador necesita VBScript, que no está en este Windows (Windows lo está retirando y ya es una característica opcional). Actívalo como administrador con: DISM /Online /Add-Capability /CapabilityName:VBSCRIPT~~~~ y vuelve a intentarlo.'
        Write-CkLog "$($Tool.name): $m" ERROR
        return New-CkResult $Tool 'Error' $m
    }
    if ($i.type -in 'recipe', 'wslcore', 'wsldistro', 'wslapt') {
        $t0 = [DateTime]::UtcNow
        $r = Install-CkRecipe -Tool $Tool -Simulate:$Simulate
        if ($r.Status -eq 'OK') { Save-CkPerf -Key $Tool.id -Seconds ([DateTime]::UtcNow - $t0).TotalSeconds }
        return $r
    }
    switch ($i.type) {
        'page' {
            Write-CkLog "$($Tool.name): se instala desde su web oficial -> $($i.url)" WARN
            return New-CkResult $Tool 'Web' 'Se descarga desde su web oficial.' $i.url
        }
        { $_ -in 'winget', 'msstore' } {
            $source = if ($i.type -eq 'msstore') { 'msstore' } else { 'winget' }
            $wargs = @('install', '--id', [string]$i.id, '--exact', '--source', $source, '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity', '--silent')
            # Parámetros propios del instalador definidos en el catálogo (solo texto fijo del catálogo, nunca del usuario)
            if ($i.PSObject.Properties['override'] -and $i.override) { $wargs += @('--override', [string]$i.override) }
            if ($Simulate) { Write-CkLog "[simulación] winget $($wargs -join ' ')"; return New-CkResult $Tool 'Simulada' "winget install --id $($i.id)" }
            Write-CkLog "Instalando $($Tool.name) con winget ($($i.id))…"
            # Si otra instalación está en curso (msiexec admite una a la vez) se espera y se reintenta hasta 5 veces
            for ($try = 1; $try -le 6; $try++) {
                $code = Invoke-CkWinget $wargs -Key ([string]$i.id)
                if (-not (Test-CkWingetBusy $code) -or $try -eq 6 -or (Test-CkCancel)) { break }
                Write-CkLog "   Hay otra instalación en curso: se reintenta en 30 s (intento $($try + 1) de 6)…" WARN
                Set-CkEta 30; Start-Sleep -Seconds 30
            }
            $msg = Get-CkWingetMessage $code
            if (Test-CkWingetOk $code) { Write-CkLog "$($Tool.name): $msg" OK; return New-CkResult $Tool 'OK' $msg }
            # El fabricante cambió el archivo sin cambiar de versión (p. ej. Sysinternals): el paquete de winget queda
            # desfasado. Si hay descarga oficial con firma exigida, se usa esa en la carpeta del kit.
            if (($code -eq -1978335224 -or $script:wgText -match 'hash.*(no coincide|does not match)|(no coincide|mismatch).*hash') -and $Tool.portable -and $Tool.portable.type -ne 'page') {
                Write-CkLog "$($Tool.name): la huella del paquete de winget está desfasada; se descarga la versión oficial verificada en la carpeta del kit." WARN
                return Save-CkPortable -Tool $Tool -Destination (Get-CkKitPath)
            }
            Write-CkLog "$($Tool.name): $msg" ERROR
            return New-CkResult $Tool 'Error' $msg
        }
        'psgallery' {
            if ($Simulate) { Write-CkLog "[simulación] Install-Module $($i.module) -Scope CurrentUser"; return New-CkResult $Tool 'Simulada' "Install-Module $($i.module)" }
            Write-CkLog "Instalando el módulo $($i.module) desde PowerShell Gallery…"
            try {
                $r = Install-CkModule -Module $i.module
                $msg = "módulo $($i.module) $($r.Version) en $($r.Shell). Úsalo con: Import-Module $($i.module)"
                Write-CkLog "$($Tool.name): $msg" OK
                return New-CkResult $Tool 'OK' $msg
            }
            catch { Write-CkLog "$($Tool.name): $($_.Exception.Message)" ERROR; return New-CkResult $Tool 'Error' $_.Exception.Message }
        }
        'feature' {
            if ($i.name -notmatch '^[\w.-]+$') { return New-CkResult $Tool 'Error' 'Nombre de característica no válido.' }
            if ($Simulate) { Write-CkLog "[simulación] Enable-WindowsOptionalFeature -Online -FeatureName $($i.name) (pide administrador)"; return New-CkResult $Tool 'Simulada' "Enable-WindowsOptionalFeature $($i.name)" }
            Write-CkLog "Activando la característica de Windows $($i.name) (Windows pedirá permiso de administrador)…"
            $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $cmd = "try { `$r = Enable-WindowsOptionalFeature -Online -FeatureName '$($i.name)' -All -NoRestart -ErrorAction Stop; if (`$r.RestartNeeded) { exit 3010 } else { exit 0 } } catch { exit 1 }"
            try {
                $p = Start-Process -FilePath $ps -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
                switch ($p.ExitCode) {
                    0 { Write-CkLog "$($Tool.name): activada" OK; return New-CkResult $Tool 'OK' 'activada' }
                    3010 { Write-CkLog "$($Tool.name): activada; reinicia el equipo para usarla" OK; return New-CkResult $Tool 'OK' 'activada; reinicia el equipo para usarla' }
                    default { Write-CkLog "$($Tool.name): no se pudo activar (¿edición Home o virtualización desactivada?)" ERROR; return New-CkResult $Tool 'Error' 'No se pudo activar. Requiere Windows Pro/Enterprise/Education y virtualización activada.' }
                }
            }
            catch { Write-CkLog "$($Tool.name): permiso de administrador denegado" ERROR; return New-CkResult $Tool 'Error' 'Permiso de administrador denegado.' }
        }
    }
    return New-CkResult $Tool 'Error' "Tipo de instalación desconocido: $($i.type)"
}

function Get-CkUninstallEntries {
    <# Entradas de «Aplicaciones instaladas» del registro (máquina 64/32 bits y usuario). #>
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    foreach ($k in $keys) {
        Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and ($_.UninstallString -or $_.QuietUninstallString) } |
            ForEach-Object { [pscustomobject]@{ Key = $_.PSChildName; Name = [string]$_.DisplayName; Version = [string]$_.DisplayVersion; Uninstall = [string]$_.UninstallString; Quiet = [string]$_.QuietUninstallString; Msi = ($_.WindowsInstaller -eq 1); Location = [string]$_.InstallLocation; Path = $_.PSPath } }
    }
}

function Get-CkWingetDisplayName([string]$Id) {
    <# Nombre con el que winget ve el paquete instalado (columna Nombre de «winget list»). #>
    $wg = Get-CkWingetPath
    if (-not $wg) { return $null }
    $prev = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    try { $out = @(& $wg list --id $Id --exact --accept-source-agreements --disable-interactivity 2>&1 | ForEach-Object { [string]$_ }) }
    finally { try { [Console]::OutputEncoding = $prev } catch { } }
    foreach ($l in $out) {
        $i = $l.IndexOf($Id, [StringComparison]::OrdinalIgnoreCase)
        if ($i -gt 0) { return ($l.Substring(0, $i).Trim() -replace '…$', '').Trim() }
    }
    return $null
}

function Split-CkCommand([string]$Cmd) {
    <# Separa «"C:\ruta\desinstalar.exe" /x /y» en ejecutable y argumentos. #>
    $Cmd = $Cmd.Trim()
    if ($Cmd.StartsWith('"')) { $e = $Cmd.IndexOf('"', 1); return @($Cmd.Substring(1, $e - 1), $Cmd.Substring($e + 1).Trim()) }
    $m = [regex]::Match($Cmd, '^(.+?\.exe)(\s+.*)?$', 'IgnoreCase')
    if ($m.Success) { return @($m.Groups[1].Value, $m.Groups[2].Value.Trim()) }
    return @($Cmd, '')
}

function Get-CkSilentUninstall {
    <# Decide el comando de desinstalación SILENCIOSA de una entrada del registro según el tipo de desinstalador.
       Devuelve @{ File; Args; Kind } o $null si no se reconoce (entonces se usa winget). #>
    param([Parameter(Mandatory)]$Entry)
    if ($Entry.Quiet) { $p = Split-CkCommand $Entry.Quiet; return @{ File = $p[0]; Args = $p[1]; Kind = 'comando silencioso del fabricante' } }
    $u = $Entry.Uninstall
    $guid = [regex]::Match($u + ' ' + $Entry.Key, '\{[0-9A-Fa-f\-]{36}\}').Value
    if ($Entry.Msi -or $u -match 'msiexec') {
        if ($guid) { return @{ File = (Join-Path $env:SystemRoot 'System32\msiexec.exe'); Args = "/x $guid /qn /norestart"; Kind = 'MSI' } }
    }
    $p = Split-CkCommand $u
    $exe = $p[0]; $args0 = $p[1]
    $name = [IO.Path]::GetFileName($exe)
    $dir = Split-Path $exe -ErrorAction SilentlyContinue
    if ($Entry.Key -match '_is1$' -or $name -match '^unins\d{3}\.exe$') { return @{ File = $exe; Args = (($args0 + ' /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-').Trim()); Kind = 'Inno Setup' } }
    if ($dir -and (Test-Path (Join-Path $dir '.install4j'))) { return @{ File = $exe; Args = (($args0 + ' -q').Trim()); Kind = 'install4j' } }
    if ($args0 -match '/uninstall' -and ($u -match 'Package Cache' -or $args0 -match '/burn')) { return @{ File = $exe; Args = (($args0 + ' /quiet /norestart').Trim()); Kind = 'WiX Burn' } }
    if ($name -match '^(uninst|uninst\w*|uninstall|uninstaller|Uninstall [^\\]+)\.exe$' -or $exe -match 'nsis' -or ($name -eq 'helper.exe' -and $exe -match '\\uninstall\\helper\.exe$')) { return @{ File = $exe; Args = (($args0 + ' /S').Trim()); Kind = 'NSIS' } }
    if ($name -match '^setup\.exe$|^installer\.exe$' -and $args0 -match 'uninstall') { return @{ File = $exe; Args = (($args0 + ' --silent').Trim()); Kind = 'instalador propio' } }
    return $null
}

function Uninstall-CkSilent {
    <# Desinstala sin ventanas: busca la entrada del programa en el registro, usa el modo silencioso de su tipo de
       desinstalador (MSI, Inno Setup, NSIS, install4j, WiX Burn o el comando silencioso del fabricante) y, si no lo
       reconoce, recurre a winget --silent. Límite de tiempo: si un desinstalador se queda esperando, se cierra. #>
    param([Parameter(Mandatory)]$Tool, [int]$TimeoutMin = 15)
    $i = $Tool.install
    $names = @()
    $wn = Get-CkWingetDisplayName ([string]$i.id); if ($wn) { $names += $wn }
    $names += $Tool.name
    if ($Tool.detect -and $Tool.detect.PSObject.Properties['displayName']) { $names += @($Tool.detect.displayName) }
    $entries = @(Get-CkUninstallEntries)
    $entry = $null
    foreach ($n in ($names | Where-Object { $_ } | Select-Object -Unique)) {
        $pat = if ($n -match '\*') { $n } else { "$n*" }
        $entry = $entries | Where-Object { $_.Name -like $pat } | Select-Object -First 1
        if ($entry) { break }
    }
    $plan = if ($entry) { Get-CkSilentUninstall $entry } else { $null }
    if (-not $plan) { if ($entry) { return 'SIN-MODO-SILENCIOSO' } else { return $null } }   # sin entrada: lo hará winget
    Write-CkLog "   Desinstalación silenciosa ($($plan.Kind)): $(Split-Path $plan.File -Leaf) $($plan.Args)"
    $t0 = [DateTime]::UtcNow
    try {
        $p = Start-Process -FilePath $plan.File -ArgumentList $plan.Args -PassThru -WindowStyle Hidden -ErrorAction Stop
        [void]$p.Handle
        $limit = [DateTime]::UtcNow.AddMinutes($TimeoutMin)
        while (-not $p.WaitForExit(500) -and [DateTime]::UtcNow -lt $limit) { Update-CkTimedProgress $script:CkTimer }
        if (-not $p.HasExited) {
            try { Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } } catch { }
            try { $p.Kill() } catch { }
            Write-CkLog "$($Tool.name): el desinstalador no terminó en $TimeoutMin min (esperaba una respuesta); se ha cerrado." ERROR
            return New-CkResult $Tool 'Error' "el desinstalador se quedó esperando ($($plan.Kind))"
        }
        $code = $p.ExitCode
    }
    catch { Write-CkLog "$($Tool.name): no se pudo lanzar el desinstalador: $($_.Exception.Message)" WARN; return $null }
    # Algunos desinstaladores (Inno, NSIS) se copian a %TEMP% y siguen en segundo plano: esperar a que la entrada desaparezca
    $deadline = [DateTime]::UtcNow.AddMinutes(3)
    while ((Test-Path $entry.Path) -and [DateTime]::UtcNow -lt $deadline) { Update-CkTimedProgress $script:CkTimer; Start-Sleep -Seconds 1 }
    if (-not (Test-Path $entry.Path)) {
        Save-CkPerf -Key "uninstall:$($Tool.id)" -Seconds ([DateTime]::UtcNow - $t0).TotalSeconds
        Write-CkLog "$($Tool.name): desinstalada en silencio" OK
        return New-CkResult $Tool 'OK' "desinstalada ($($plan.Kind))"
    }
    if ($code -in 0, 3010, 1605, 1614) { Write-CkLog "$($Tool.name): desinstalador terminado (código $code); su entrada sigue en el registro" WARN; return New-CkResult $Tool 'OK' "desinstalada; reinicia si te lo pide (código $code)" }
    Write-CkLog "$($Tool.name): el desinstalador devolvió el código $code" WARN
    return $null   # se intenta con winget
}

function Start-CkWindowGuard {
    <# Vigilante para desinstalaciones automáticas: cierra al momento cualquier ventana de desinstalador o asistente
       que aparezca (proceso nuevo con ventana visible cuyo título parece de desinstalación/instalación, o que vive en la
       carpeta del programa). Devuelve el objeto para pararlo con Stop-CkWindowGuard; anota los títulos cerrados. #>
    param([string[]]$Folders = @())
    $state = [hashtable]::Synchronized(@{ Stop = $false; Closed = (New-Object System.Collections.ArrayList); Since = [DateTime]::Now.AddSeconds(-2); Folders = @($Folders | Where-Object { $_ }); Me = $PID })
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
            param($s)
            $rx = 'uninstal|desinstal|wizard|asistente|setup|install|remove|quitar|eliminar'
            while (-not $s.Stop) {
                foreach ($p in Get-Process -ErrorAction SilentlyContinue) {
                    try {
                        if ($p.Id -eq $s.Me -or $p.MainWindowHandle -eq [IntPtr]::Zero -or -not $p.MainWindowTitle) { continue }
                        if ($p.ProcessName -match '^(powershell|pwsh|conhost|explorer|WindowsTerminal|OpenConsole|Code|devenv|ApplicationFrameHost|SystemSettings|TextInputHost|ShellExperienceHost|StartMenuExperienceHost|SearchHost|Taskmgr|WindowsSandbox.*)$') { continue }
                        if ($p.StartTime -lt $s.Since) { continue }
                        $path = try { $p.Path } catch { '' }
                        $inFolder = $path -and @($s.Folders | Where-Object { $path.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count
                        $tmp = $path -and $path.StartsWith([IO.Path]::GetTempPath(), [StringComparison]::OrdinalIgnoreCase)
                        if (-not ($inFolder -or $tmp -or $p.MainWindowTitle -match $rx -or $path -match $rx)) { continue }
                        [void]$s.Closed.Add("$($p.ProcessName): $($p.MainWindowTitle)")
                        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                    }
                    catch { }
                }
                Start-Sleep -Milliseconds 400
            }
        }).AddArgument($state)
    return @{ PS = $ps; Handle = $ps.BeginInvoke(); State = $state }
}

function Stop-CkWindowGuard($Guard) {
    if (-not $Guard) { return @() }
    $Guard.State.Stop = $true
    try { [void]$Guard.PS.EndInvoke($Guard.Handle) } catch { }
    $Guard.PS.Dispose()
    return @($Guard.State.Closed | Select-Object -Unique)
}

function Uninstall-CkTool {
    <# -Interactive: la desinstalación la ha pedido el usuario (botón Desinstalar). Solo entonces, si el programa no tiene
       forma silenciosa de quitarse, se permite que se abra su propio asistente. Sin -Interactive (sesión temporal,
       limpieza al cerrar, consola) NUNCA se muestra una ventana: un vigilante cierra cualquier asistente que aparezca y,
       si no hay modo silencioso, la herramienta se deja instalada y se avisa para quitarla a mano. #>
    param([Parameter(Mandatory)]$Tool, [switch]$Simulate, [switch]$Interactive)
    $i = $Tool.install
    if ($i -and $i.type -in 'recipe', 'wslcore', 'wsldistro', 'wslapt') { return Uninstall-CkRecipe -Tool $Tool -Simulate:$Simulate }
    if (-not $i -or $i.type -notin 'winget', 'msstore', 'psgallery') { return New-CkResult $Tool 'Omitida' 'Desinstálala desde Configuración > Aplicaciones.' }
    if ($i.type -eq 'psgallery') {
        if ($Simulate) { return New-CkResult $Tool 'Simulada' "Uninstall-Module $($i.module)" }
        Write-CkLog "Quitando el módulo $($i.module)…"
        if (Uninstall-CkModule -Module $i.module) { Write-CkLog "$($Tool.name): módulo quitado" OK; return New-CkResult $Tool 'OK' 'módulo desinstalado' }
        Write-CkLog "$($Tool.name): no se pudo quitar el módulo por completo" ERROR
        return New-CkResult $Tool 'Error' 'el módulo sigue instalado'
    }
    if ($Simulate) { return New-CkResult $Tool 'Simulada' "desinstalación silenciosa de $($i.id)" }
    Write-CkLog "Desinstalando $($Tool.name)…"
    $manual = 'no tiene forma de desinstalarse en silencio: no se ha tocado para no abrir su asistente. Quítala tú con el botón «Desinstalar» de su ficha o desde Configuración › Aplicaciones'
    $guard = $null; $ok = $false
    # Los desinstaladores silenciosos no informan de su avance: porcentaje estimado con lo que tardó otras veces
    $est = (Get-CkPerf).Durations["uninstall:$($Tool.id)"]
    $script:CkTimer = Start-CkTimedProgress -Label "Desinstalando $($Tool.name)" -Seconds $(if ($est) { [double]$est } else { 30 })
    if (-not $Interactive) {
        $folders = @(Get-CkUninstallEntries | Where-Object { $_.Name -like "$($Tool.name)*" } | ForEach-Object { $_.Location; (Split-Path (Split-CkCommand $_.Uninstall)[0] -ErrorAction SilentlyContinue) })
        $guard = Start-CkWindowGuard -Folders $folders
    }
    try {
        # 1) Desinstalador del propio programa en modo silencioso (no muestra ventanas ni pide «Siguiente»)
        $r = Uninstall-CkSilent -Tool $Tool
        if ($r -is [string] -and $r -eq 'SIN-MODO-SILENCIOSO') {
            if (-not $Interactive) { Write-CkLog "$($Tool.name): $manual" WARN; return New-CkResult $Tool 'Error' 'requiere desinstalación manual (sin modo silencioso)' }
            $r = $null
        }
        if ($r) { $ok = $r.Status -eq 'OK'; return $r }
        # 2) Sin entrada en el registro (paquetes de Store/MSIX) o fallo del modo silencioso: winget en modo silencioso
        $wargs = @('uninstall', '--id', [string]$i.id, '--exact', '--accept-source-agreements', '--disable-interactivity', '--silent')
        for ($try = 1; $try -le 6; $try++) {
            $code = Invoke-CkWinget $wargs -Key ([string]$i.id)
            if (-not (Test-CkWingetBusy $code) -or $try -eq 6) { break }
            Write-CkLog "   Hay otra desinstalación en curso: se reintenta en 30 s…" WARN; Start-Sleep -Seconds 30
        }
        $closed = if ($guard) { Stop-CkWindowGuard $guard; } else { @() }
        $guard = $null
        if ($closed) {
            Write-CkLog "$($Tool.name): su desinstalador abrió una ventana ($($closed -join '; ')) y se ha cerrado sin responder. $manual" WARN
            return New-CkResult $Tool 'Error' 'requiere desinstalación manual (su desinstalador abre un asistente)'
        }
        if ($code -eq 0) { $ok = $true; Write-CkLog "$($Tool.name): desinstalada" OK; return New-CkResult $Tool 'OK' 'desinstalada' }
        if ($code -eq -1978335212) { $ok = $true; Write-CkLog "$($Tool.name): ya no está instalada" OK; return New-CkResult $Tool 'OK' 'ya no estaba instalada' }
        $msg = Get-CkWingetMessage $code
        Write-CkLog "$($Tool.name): $msg" ERROR
        return New-CkResult $Tool 'Error' $msg
    }
    finally {
        if ($guard) { $c = Stop-CkWindowGuard $guard; if ($c) { Write-CkLog "   Ventanas cerradas por el vigilante: $($c -join '; ')" WARN } }
        Stop-CkTimedProgress $script:CkTimer -Done:$ok; $script:CkTimer = $null
    }
}

function Update-CkInstalled {
    <# Actualiza con winget las herramientas del catálogo que estén instaladas (y los módulos de PowerShell). #>
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][hashtable]$State, [switch]$Simulate)
    $results = @()
    foreach ($t in $Catalog.Tools) {
        if (Test-CkCancel) { break }
        if (-not $State.ContainsKey($t.id) -or -not $t.install) { continue }
        if ($t.install.type -in 'winget', 'msstore') {
            $wargs = @('upgrade', '--id', [string]$t.install.id, '--exact', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity', '--silent')
            if ($Simulate) { Write-CkLog "[simulación] winget upgrade --id $($t.install.id)"; $results += New-CkResult $t 'Simulada' 'upgrade'; continue }
            Write-CkLog "Buscando actualización de $($t.name)…"
            $code = Invoke-CkWinget $wargs -Key ([string]$t.install.id)
            $msg = Get-CkWingetMessage $code
            if ($code -eq 0) { Write-CkLog "$($t.name): actualizada" OK }
            elseif (Test-CkWingetOk $code) { Write-CkLog "$($t.name): $msg" }
            else { Write-CkLog "$($t.name): $msg" WARN }
            $results += New-CkResult $t $(if (Test-CkWingetOk $code) { 'OK' } else { 'Error' }) $msg
        }
        elseif ($t.install.type -eq 'psgallery') {
            if ($Simulate) { $results += New-CkResult $t 'Simulada' 'Update-Module'; continue }
            try { $r = Install-CkModule -Module $t.install.module; Write-CkLog "$($t.name): módulo $($r.Version)" OK; $results += New-CkResult $t 'OK' $r.Version }
            catch { Write-CkLog "$($t.name): $($_.Exception.Message)" WARN; $results += New-CkResult $t 'Error' $_.Exception.Message }
        }
        elseif ($t.install.type -eq 'wsldistro') {
            if ($Simulate) { Write-CkLog "[simulación] apt full-upgrade en $($t.install.distro)"; $results += New-CkResult $t 'Simulada' 'apt full-upgrade'; continue }
            $ok = Update-CkWslDistro -Distro $t.install.distro -Name $t.name
            Write-CkLog "$($t.name): $(if ($ok) { 'actualizada' } else { 'la actualización ha fallado' })" $(if ($ok) { 'OK' } else { 'WARN' })
            $results += New-CkResult $t $(if ($ok) { 'OK' } else { 'Error' }) 'apt full-upgrade'
        }
    }
    return $results
}

Export-ModuleMember -Function Start-CkWindowGuard, Stop-CkWindowGuard, Test-CkWingetBusy, Uninstall-CkModule, Get-CkUninstallEntries, Get-CkWingetDisplayName, Split-CkCommand, Get-CkSilentUninstall, Uninstall-CkSilent, ConvertTo-CkBytes, New-CkResult, Get-CkWingetMessage, Test-CkWingetOk, Invoke-CkWinget, Get-CkPwshPath, Install-CkModule, Install-CkTool, Uninstall-CkTool, Update-CkInstalled
