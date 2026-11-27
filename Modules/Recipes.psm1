# Recipes.psm1 - Las recomendaciones de los perfiles, hechas automáticamente:
#   Kali Linux en WSL y paquetes de herramientas por perfil, Sysmon con configuración de referencia,
#   laboratorio aislado de análisis en Windows Sandbox, perfil de Firefox para investigación OSINT,
#   cuaderno de investigación en Obsidian y revisión de seguridad del equipo (usuario doméstico).

$script:WslExe = Join-Path $env:SystemRoot 'System32\wsl.exe'

# ------------------------------------------------------------------ WSL

function Invoke-CkWslRaw {
    <# Ejecuta wsl.exe con salida en UTF-8 (WSL_UTF8) y devuelve @{ Code; Lines }. #>
    param([string[]]$Arguments, [int]$TimeoutSec = 120)
    $env:WSL_UTF8 = '1'
    $psi = New-Object Diagnostics.ProcessStartInfo $script:WslExe
    $psi.Arguments = ($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    try { $p = [Diagnostics.Process]::Start($psi) } catch { return @{ Code = -1; Lines = @("wsl.exe no está disponible: $($_.Exception.Message)") } }
    $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill() } catch { }; return @{ Code = -2; Lines = @('Tiempo de espera agotado') } }
    $text = ($out.Result + "`n" + $err.Result) -replace "`0", ''
    return @{ Code = $p.ExitCode; Lines = @($text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
}

function Test-CkWslReady {
    if (-not (Test-Path $script:WslExe)) { return $false }
    return ((Invoke-CkWslRaw @('--status') 30).Code -eq 0)
}

function Get-CkWslDistros {
    <# Distribuciones registradas (vacío si WSL no está instalado). #>
    if (-not (Test-CkWslReady)) { return @() }
    $r = Invoke-CkWslRaw @('--list', '--quiet') 30
    if ($r.Code -ne 0) { return @() }
    return @($r.Lines)
}

function Invoke-CkWslScript {
    <# Ejecuta un script de bash como root en la distribución, mostrando el avance de apt en el registro.
       El script viaja en base64: así no hay problemas de comillas ni de saltos de línea de Windows. #>
    param([Parameter(Mandatory)][string]$Distro, [Parameter(Mandatory)][string]$Script, [string]$Label = 'Kali')
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($Script -replace "`r", '')))
    $env:WSL_UTF8 = '1'
    $psi = New-Object Diagnostics.ProcessStartInfo $script:WslExe
    $psi.Arguments = "-d $Distro -u root -- bash -c `"echo $b64 | base64 -d | bash`""
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $total = 0; $got = 0; $set = 0; $t0 = Get-Date; $result = ''
    while ($null -ne ($l = $p.StandardOutput.ReadLine())) {
        if (Test-CkCancel) { try { $p.Kill() } catch { }; throw 'Cancelado por el usuario.' }
        $l = ($l -replace "`0", '').Trim()
        if (-not $l) { continue }
        if ($l -match '(\d+) newly installed') { $total = [int]$Matches[1] + $(if ($l -match '^(\d+) upgraded') { [int]$Matches[1] } else { 0 }); Write-CkLog "   $l"; continue }
        if ($l -match '^Need to get ') { Write-CkLog "   $l"; continue }
        if ($l -match '^Get:\d+') { $got++ }
        elseif ($l -match '^Setting up ') { $set++ }
        elseif ($l -match '^(E:|W:|Err:|CK-)') { Write-CkLog "   $l" $(if ($l -match '^(E:|Err:)') { 'WARN' } else { 'INFO' }); if ($l -match '^CK-') { $result = $l } }
        if ($total -gt 0) {
            $pct = [int](100 * (0.6 * [Math]::Min($got, $total) + 0.4 * [Math]::Min($set, $total)) / $total)
            $el = ((Get-Date) - $t0).TotalSeconds
            Set-CkProgress $pct ('{0}: {1}/{2} descargados, {3} configurados' -f $Label, $got, $total, $set)
            if ($pct -ge 3) { Set-CkEta ([int]($el * (100 - $pct) / $pct)) }
        }
    }
    $p.WaitForExit()
    foreach ($l in ($errTask.Result -split "`r?`n" | Where-Object { $_ -match '^(E:|Err:)' } | Select-Object -First 5)) { Write-CkLog "   $l" WARN }
    Set-CkProgress 100 ''
    return @{ Code = $p.ExitCode; Result = $result }
}

function Get-CkWslPackages {
    <# Paquetes instalados en la distribución (hashtable nombre -> $true). Arranca la máquina virtual de WSL.
       --exec: sin pasar por el intérprete de Linux, que expandiría ${Package} del formato. #>
    param([string]$Distro)
    $r = Invoke-CkWslRaw @('-d', $Distro, '-u', 'root', '--exec', 'dpkg-query', '-W', '-f=${db:Status-Abbrev} ${Package}\n') 90
    $h = @{}
    if ($r.Code -eq 0) { foreach ($l in $r.Lines) { if ($l -match '^ii\s+(\S+)') { $h[$Matches[1]] = $true } } }
    return $h
}

function Install-CkWslCore {
    param($Tool, [switch]$Simulate)
    if ($Simulate) { Write-CkLog '[simulación] wsl.exe --install --no-distribution (pide administrador)'; return New-CkResult $Tool 'Simulada' 'wsl --install --no-distribution' }
    if (Test-CkWslReady) { Write-CkLog 'WSL ya está instalado.' OK; return New-CkResult $Tool 'OK' 'ya estaba instalado' }
    Write-CkLog 'Instalando WSL (Windows pedirá permiso de administrador)…'
    try {
        $p = Start-Process -FilePath $script:WslExe -ArgumentList '--install', '--no-distribution' -Verb RunAs -Wait -PassThru -ErrorAction Stop
        if ($p.ExitCode -eq 0 -and (Test-CkWslReady)) { Write-CkLog 'WSL instalado.' OK; return New-CkResult $Tool 'OK' 'instalado' }
        Write-CkLog 'WSL instalado: REINICIA el equipo y vuelve a pulsar Instalar para continuar con Kali.' WARN
        return New-CkResult $Tool 'OK' 'instalado; reinicia el equipo para terminar'
    }
    catch { Write-CkLog 'Permiso de administrador denegado.' ERROR; return New-CkResult $Tool 'Error' 'Permiso de administrador denegado.' }
}

function Install-CkWslDistro {
    param($Tool, [switch]$Simulate)
    $d = [string]$Tool.install.distro
    if ($Simulate) { Write-CkLog "[simulación] wsl.exe --install -d $d --no-launch y apt-get update como root"; return New-CkResult $Tool 'Simulada' "wsl --install -d $d" }
    if (-not (Test-CkWslReady)) { Write-CkLog 'WSL todavía no está listo. Si acabas de instalarlo, reinicia el equipo y vuelve a intentarlo.' ERROR; return New-CkResult $Tool 'Error' 'WSL no está listo (¿falta reiniciar?).' }
    if ((Get-CkWslDistros) -notcontains $d) {
        Write-CkLog "Descargando e instalando $($Tool.name) en WSL…"
        $r = Invoke-CkWslRaw @('--install', '-d', $d, '--no-launch') 1800
        $r.Lines | Select-Object -Last 3 | ForEach-Object { Write-CkLog "   $_" }
        if ((Get-CkWslDistros) -notcontains $d) {
            # Distribuciones de Microsoft Store antiguas: se registran con su lanzador y usuario root
            $launcher = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\$($d -replace '-linux$', '').exe"
            if (Test-Path $launcher) { & $launcher install --root 2>&1 | Out-Null }
        }
        if ((Get-CkWslDistros) -notcontains $d) { Write-CkLog "No se pudo registrar $d en WSL." ERROR; return New-CkResult $Tool 'Error' "No se pudo instalar $d." }
    }
    Write-CkLog "Preparando $($Tool.name) (apt-get update)…"
    $r = Invoke-CkWslScript -Distro $d -Label $Tool.name -Script ((Get-CkWslPrepScript) + "apt-get update -q && echo CK-OK || echo CK-FALLA")
    if ($r.Result -ne 'CK-OK') { Write-CkLog 'apt-get update ha fallado: revisa la conexión. La distribución está instalada.' WARN }
    Write-CkLog "$($Tool.name) lista. Ábrela desde el menú Inicio o con: wsl -d $d (la primera vez te pedirá crear tu usuario)." OK
    return New-CkResult $Tool 'OK' "instalada en WSL ($d)"
}

function Install-CkWslPack {
    param($Tool, [switch]$Simulate)
    $d = [string]$Tool.install.distro
    $pk = @($Tool.install.packages | Where-Object { $_ -match '^[a-z0-9][a-z0-9.+-]*$' })
    if ($Simulate) { Write-CkLog "[simulación] $d (root): apt-get install -y $($pk -join ' ')"; return New-CkResult $Tool 'Simulada' "apt-get install $($pk.Count) paquetes" }
    if ((Get-CkWslDistros) -notcontains $d) { Write-CkLog "$($Tool.name) necesita Kali Linux en WSL: márcalo también (se añade solo como dependencia)." ERROR; return New-CkResult $Tool 'Error' 'Kali Linux (WSL) no está instalado.' }
    Write-CkLog "Instalando en $d $($pk.Count) paquetes de $($Tool.name)…"
    $list = $pk -join ' '
    $script = (Get-CkWslPrepScript) + @"
apt-get update -q || { echo CK-FALLA-UPDATE; exit 10; }
if apt-get install -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold $list; then echo CK-OK; exit 0; fi
ck_repair
fails=""; okn=0
for p in $list; do if apt-get install -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "`$p"; then okn=`$((okn+1)); else fails="`$fails `$p"; ck_repair; fi; done
if [ -n "`$fails" ]; then echo "CK-FALLAN:`$okn:`$fails"; exit 20; fi
echo CK-OK
"@
    $r = Invoke-CkWslScript -Distro $d -Script $script -Label $Tool.name
    if ($r.Result -eq 'CK-OK') { Write-CkLog "$($Tool.name): instalado en $d." OK; return New-CkResult $Tool 'OK' "$($pk.Count) paquetes en $d" }
    if ($r.Result -like 'CK-FALLAN:*') {
        $parts = $r.Result.Substring(10).Split(':', 2)
        $okn = [int]$parts[0]; $fails = $parts[1].Trim()
        if ($okn -eq 0) { Write-CkLog "$($Tool.name): no se ha podido instalar ningún paquete ($fails)." ERROR; return New-CkResult $Tool 'Error' "ningún paquete instalado: $fails" }
        Write-CkLog "$($Tool.name): instalados $okn de $($pk.Count); fallan: $fails" WARN
        return New-CkResult $Tool 'Error' "parcial: fallan $fails"
    }
    Write-CkLog "$($Tool.name): apt no ha podido instalar los paquetes ($($r.Result))." ERROR
    return New-CkResult $Tool 'Error' "apt falló ($($r.Result))"
}

function Get-CkWslPrepScript {
    <# Preparación común antes de usar apt en WSL:
       - Regla de apt que impide módulos del núcleo (*-dkms) y núcleos/cabeceras de Linux: WSL usa el núcleo de
         Microsoft y no puede compilarlos; si uno falla (p. ej. lime-forensics-dkms, recomendado por
         kali-tools-forensics) dpkg queda a medias y bloquea todas las instalaciones siguientes.
       - ck_repair: purga los paquetes de ese tipo que hayan quedado a medias y termina las configuraciones. #>
    return @'
export DEBIAN_FRONTEND=noninteractive
cat > /etc/apt/preferences.d/eureka-cyberkit-wsl <<'CKPIN'
# Eureka_CyberKit: en WSL no se pueden compilar modulos del nucleo ni usar otro nucleo
Package: /-dkms$/ /^linux-image-/ /^linux-headers-/
Pin: release *
Pin-Priority: -1
CKPIN
ck_repair() {
  bad=$(dpkg -l 2>/dev/null | awk '/^i[FUH]/{print $2}' | grep -E -- '-dkms$|^linux-(image|headers)-' || true)
  if [ -n "$bad" ]; then echo "CK-REPARA: $bad"; apt-get purge -y -q $bad || dpkg --remove --force-remove-reinstreq $bad; fi
  dpkg --configure -a || true
}
ck_repair

'@
}

function Update-CkWslDistro {
    <# apt full-upgrade de la distribución (lo usa «Actualizar lo instalado»). #>
    param([string]$Distro, [string]$Name = 'Kali Linux')
    Write-CkLog "Actualizando $Name (apt full-upgrade)…"
    $r = Invoke-CkWslScript -Distro $Distro -Label $Name -Script ((Get-CkWslPrepScript) + "apt-get update -q && apt-get full-upgrade -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold && apt-get autoremove -y -q && echo CK-OK || echo CK-FALLA")
    return ($r.Result -eq 'CK-OK')
}

# ------------------------------------------------------------------ recetas de Windows

function Get-CkRecipeFolder([string]$Name) {
    $p = Join-Path (Get-CkDataRoot) "Recetas\$Name"
    if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    return $p
}

function New-CkShortcut([string]$Link, [string]$Target, [string]$Arguments = '', [string]$Icon = '') {
    $sh = New-Object -ComObject WScript.Shell
    $s = $sh.CreateShortcut($Link)
    $s.TargetPath = $Target; $s.Arguments = $Arguments
    if ($Icon) { $s.IconLocation = $Icon }
    $s.Save()
}

function Install-CkSysmonConfig {
    <# Sysmon como servicio con la configuración de referencia de SwiftOnSecurity (o la actualiza si ya está). #>
    param($Tool, [switch]$Simulate)
    $cfgUrl = [string]$Tool.install.config
    if ($Simulate) { Write-CkLog "[simulación] descargar Sysmon y $cfgUrl; Sysmon64.exe -accepteula -i (pide administrador)"; return New-CkResult $Tool 'Simulada' 'Sysmon + configuración de referencia' }
    $dir = Get-CkRecipeFolder 'Sysmon'
    try {
        Write-CkLog 'Descargando Sysmon y la configuración de referencia…'
        [void](Save-CkDownload -Url 'https://download.sysinternals.com/files/Sysmon.zip' -Path "$dir\Sysmon.zip" -Label 'Sysmon')
        Remove-CkTree "$dir\bin"; Expand-CkArchive -File "$dir\Sysmon.zip" -Target "$dir\bin" -Name 'Sysmon.zip'
        [void](Save-CkDownload -Url $cfgUrl -Path "$dir\sysmonconfig.xml" -Label 'configuración')
        [xml]$null = Get-Content "$dir\sysmonconfig.xml" -Raw   # comprueba que es XML válido
        $exe = "$dir\bin\Sysmon64.exe"
        $sig = Get-AuthenticodeSignature $exe
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Microsoft') { throw 'La firma de Sysmon64.exe no es de Microsoft: se cancela.' }
        $installed = [bool](Get-Service -Name 'Sysmon64' -ErrorAction SilentlyContinue)
        $arg = if ($installed) { "-c `"$dir\sysmonconfig.xml`"" } else { "-accepteula -i `"$dir\sysmonconfig.xml`"" }
        Write-CkLog $(if ($installed) { 'Sysmon ya está instalado: se aplica la configuración de referencia (pide administrador)…' } else { 'Instalando el servicio Sysmon (pide administrador)…' })
        $p = Start-Process -FilePath $exe -ArgumentList $arg -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        if ($p.ExitCode -ne 0) { throw "Sysmon terminó con código $($p.ExitCode)." }
        Write-CkLog 'Sysmon activo. Eventos en: Visor de eventos > Registros de aplicaciones y servicios > Microsoft > Windows > Sysmon > Operational.' OK
        return New-CkResult $Tool 'OK' 'Sysmon instalado con configuración de referencia'
    }
    catch { Write-CkLog "$($Tool.name): $($_.Exception.Message)" ERROR; return New-CkResult $Tool 'Error' $_.Exception.Message }
}

function Get-CkLabPaths {
    $root = Get-CkRecipeFolder 'Laboratorio'
    [pscustomobject]@{ Root = $root; Wsb = Join-Path $root 'Analisis-aislado.wsb'; Samples = Join-Path $root 'Muestras'; Link = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Laboratorio de análisis (aislado).lnk' }
}

function Install-CkSandboxLab {
    <# Archivo .wsb de Windows Sandbox: sin red, sin portapapeles, sin micrófono ni cámara, y el kit portable
       y la carpeta de muestras montados en solo lectura. Se borra todo al cerrar la ventana. #>
    param($Tool, [switch]$Simulate)
    $lab = Get-CkLabPaths
    $kit = Get-CkKitPath
    if ($Simulate) { Write-CkLog "[simulación] crear $($lab.Wsb) (sin red, kit $kit en solo lectura) y acceso directo en el escritorio"; return New-CkResult $Tool 'Simulada' 'laboratorio aislado' }
    if (-not (Test-Path $kit)) { New-Item -ItemType Directory -Path $kit -Force | Out-Null }
    if (-not (Test-Path $lab.Samples)) { New-Item -ItemType Directory -Path $lab.Samples -Force | Out-Null }
    $enc = { param($s) [Security.SecurityElement]::Escape($s) }
    $xml = @"
<Configuration>
  <VGpu>Disable</VGpu>
  <Networking>Disable</Networking>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <PrinterRedirection>Disable</PrinterRedirection>
  <AudioInput>Disable</AudioInput>
  <VideoInput>Disable</VideoInput>
  <ProtectedClient>Enable</ProtectedClient>
  <MappedFolders>
    <MappedFolder><HostFolder>$(& $enc $kit)</HostFolder><SandboxFolder>C:\Kit</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder>
    <MappedFolder><HostFolder>$(& $enc $lab.Samples)</HostFolder><SandboxFolder>C:\Muestras</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder>
  </MappedFolders>
  <LogonCommand><Command>explorer.exe C:\Muestras</Command></LogonCommand>
</Configuration>
"@
    Set-Content -Path $lab.Wsb -Value $xml -Encoding UTF8
    Set-Content -Path (Join-Path $lab.Samples 'LEEME.txt') -Encoding UTF8 -Value "Copia aquí las muestras a analizar (comprimidas con contraseña «infected» si vienen así).`r`nDentro del laboratorio aparecen en C:\Muestras y el kit portable en C:\Kit, ambos en solo lectura.`r`nEl laboratorio no tiene red ni portapapeles y se borra por completo al cerrarlo."
    try { New-CkShortcut -Link $lab.Link -Target $lab.Wsb -Icon "$env:SystemRoot\System32\WindowsSandbox.exe,0" } catch { }
    Write-CkLog "Laboratorio preparado: $($lab.Wsb). Copia las muestras en $($lab.Samples) y ábrelo desde el escritorio." OK
    if (-not (Test-Path "$env:SystemRoot\System32\WindowsSandbox.exe")) { Write-CkLog 'Falta activar el Espacio aislado de Windows (se instala como dependencia; pide reiniciar).' WARN }
    return New-CkResult $Tool 'OK' 'laboratorio aislado creado'
}

function Install-CkFirefoxOsint {
    <# Perfil de Firefox separado para investigar, con ajustes de privacidad (sin fugas WebRTC, sin geolocalización,
       protección estricta contra rastreo, sin guardar contraseñas) y acceso directo propio. #>
    param($Tool, [switch]$Simulate)
    $ff = @("$env:ProgramFiles\Mozilla Firefox\firefox.exe", "${env:ProgramFiles(x86)}\Mozilla Firefox\firefox.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    $name = 'OSINT-CyberKit'
    $dir = Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles\cyberkit-osint'
    if ($Simulate) { Write-CkLog "[simulación] firefox -CreateProfile `"$name $dir`" + user.js de privacidad + acceso directo"; return New-CkResult $Tool 'Simulada' 'perfil de Firefox OSINT' }
    if (-not $ff) { Write-CkLog 'Firefox no está instalado (se instala como dependencia).' ERROR; return New-CkResult $Tool 'Error' 'Falta Firefox.' }
    if (-not (Test-Path $dir)) {
        $p = Start-Process -FilePath $ff -ArgumentList '-CreateProfile', "`"$name $dir`"" -Wait -PassThru -WindowStyle Hidden
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    }
    $prefs = @(
        'user_pref("media.peerconnection.enabled", false);           // sin fugas de IP por WebRTC',
        'user_pref("geo.enabled", false);',
        'user_pref("browser.contentblocking.category", "strict");',
        'user_pref("privacy.trackingprotection.enabled", true);',
        'user_pref("privacy.resistFingerprinting", true);',
        'user_pref("privacy.firstparty.isolate", true);',
        'user_pref("network.dns.disablePrefetch", true);',
        'user_pref("network.prefetch-next", false);',
        'user_pref("signon.rememberSignons", false);',
        'user_pref("browser.formfill.enable", false);',
        'user_pref("extensions.formautofill.addresses.enabled", false);',
        'user_pref("extensions.formautofill.creditCards.enabled", false);',
        'user_pref("datareporting.healthreport.uploadEnabled", false);',
        'user_pref("toolkit.telemetry.enabled", false);',
        'user_pref("browser.startup.homepage", "https://osintframework.com/");',
        'user_pref("browser.startup.page", 1);'
    )
    Set-Content -Path (Join-Path $dir 'user.js') -Value ("// Eureka_CyberKit: perfil de investigación OSINT`r`n" + ($prefs -join "`r`n")) -Encoding UTF8
    $link = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Firefox OSINT (investigación).lnk'
    try { New-CkShortcut -Link $link -Target $ff -Arguments "-P `"$name`" -no-remote" -Icon "$ff,0" } catch { }
    Write-CkLog 'Perfil «OSINT-CyberKit» creado con ajustes de privacidad y acceso directo en el escritorio. Úsalo solo para investigar: no inicies sesión con tus cuentas personales.' OK
    return New-CkResult $Tool 'OK' 'perfil OSINT creado'
}

function Get-CkVaultPath { Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Investigaciones OSINT' }

function Install-CkOsintVault {
    <# Cuaderno de Obsidian con estructura de casos, evidencias y plantilla de hallazgo (fuente, fecha, hash, fiabilidad). #>
    param($Tool, [switch]$Simulate)
    $v = Get-CkVaultPath
    if ($Simulate) { Write-CkLog "[simulación] crear el cuaderno $v con plantillas"; return New-CkResult $Tool 'Simulada' 'cuaderno OSINT' }
    foreach ($d in 'Casos', 'Evidencias', 'Plantillas', '.obsidian') { New-Item -ItemType Directory -Path (Join-Path $v $d) -Force | Out-Null }
    $tpl = Join-Path $v 'Plantillas\Hallazgo.md'
    if (-not (Test-Path $tpl)) {
        Set-Content -Path $tpl -Encoding UTF8 -Value @'
---
fecha: {{date}} {{time}}
caso:
fuente:
url:
captura: "[[Evidencias/]]"
sha256:
fiabilidad_fuente: "A-F (A = totalmente fiable)"
credibilidad_dato: "1-6 (1 = confirmado por otras fuentes)"
---
# Hallazgo

## Qué se ha encontrado

## Cómo se ha obtenido (pasos reproducibles)

## Relación con otros hallazgos

## Notas legales (RGPD, términos del sitio)
'@
        Set-Content -Path (Join-Path $v 'Plantillas\Caso.md') -Encoding UTF8 -Value "---`r`ninicio: {{date}}`r`nsolicitante:`r`nalcance:`r`nbase_legal:`r`n---`r`n# Caso`r`n`r`n## Objetivo`r`n`r`n## Hallazgos`r`n`r`n## Conclusiones`r`n"
        Set-Content -Path (Join-Path $v 'LEEME.md') -Encoding UTF8 -Value "# Investigaciones OSINT`r`n`r`n- Un caso por nota en **Casos** (plantilla *Caso*).`r`n- Cada hallazgo con la plantilla *Hallazgo*: fuente, fecha, URL, captura y huella SHA-256.`r`n- Guarda capturas (ShareX) y vídeos (yt-dlp) en **Evidencias**. Calcula la huella con: Get-FileHash archivo`r`n- Valora cada dato con la escala del Almirantazgo (fiabilidad A-F, credibilidad 1-6).`r`n"
        Set-Content -Path (Join-Path $v '.obsidian\templates.json') -Encoding UTF8 -Value '{ "folder": "Plantillas", "dateFormat": "YYYY-MM-DD", "timeFormat": "HH:mm" }'
        Set-Content -Path (Join-Path $v '.obsidian\core-plugins.json') -Encoding UTF8 -Value '["file-explorer","global-search","switcher","graph","backlink","outgoing-link","tag-pane","page-preview","templates","note-composer","command-palette","editor-status","bookmarks","outline","word-count","file-recovery"]'
    }
    Write-CkLog "Cuaderno de investigación listo en $v. En Obsidian: «Abrir carpeta como bóveda»." OK
    return New-CkResult $Tool 'OK' 'cuaderno creado'
}

function Get-CkSecurityChecks {
    <# Revisión de seguridad del equipo, solo lectura y sin administrador. Devuelve una lista de comprobaciones. #>
    $c = New-Object System.Collections.Generic.List[object]
    function Add-Chk($Name, $Ok, $Detail, $Fix, $Link) { $c.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail; Fix = $Fix; Link = $Link }) }
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        Add-Chk 'Antivirus Microsoft Defender activo' ([bool]($mp.AMServiceEnabled -and $mp.RealTimeProtectionEnabled)) $(if ($mp.RealTimeProtectionEnabled) { 'Protección en tiempo real activada.' } else { 'La protección en tiempo real está desactivada.' }) 'Seguridad de Windows > Protección antivirus y contra amenazas > Activar la protección en tiempo real.' 'windowsdefender://threat'
        Add-Chk 'Firmas del antivirus al día' ($mp.AntivirusSignatureAge -le 3) "Antigüedad de las firmas: $($mp.AntivirusSignatureAge) día(s)." 'Seguridad de Windows > Buscar actualizaciones de protección.' 'windowsdefender://threat'
        try { $pref = Get-MpPreference -ErrorAction Stop; Add-Chk 'Bloqueo de aplicaciones no deseadas (PUA)' ($pref.PUAProtection -eq 1) $(if ($pref.PUAProtection -eq 1) { 'Activado.' } else { 'Desactivado: se pueden colar programas con publicidad o barras.' }) 'Seguridad de Windows > Control de aplicaciones y navegador > Protección basada en la reputación > Bloqueo de aplicaciones potencialmente no deseadas.' 'windowsdefender://appbrowser'
            Add-Chk 'Protección contra ransomware (acceso controlado a carpetas)' ($pref.EnableControlledFolderAccess -eq 1) $(if ($pref.EnableControlledFolderAccess -eq 1) { 'Activado.' } else { 'Desactivado (recomendable si guardas documentos importantes solo en este equipo).' }) 'Seguridad de Windows > Protección antivirus > Protección contra ransomware.' 'windowsdefender://ransomwareprotection' } catch { }
    }
    catch { Add-Chk 'Antivirus Microsoft Defender activo' $false 'No se pudo consultar Defender (¿hay otro antivirus?).' 'Comprueba en Seguridad de Windows qué antivirus está activo.' 'windowsdefender://threat' }
    try {
        $av = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop)
        $active = @($av | Where-Object { (($_.productState -shr 12) -band 0xF) -eq 1 })
        Add-Chk 'Un solo antivirus en tiempo real' ($active.Count -le 1) ("Antivirus registrados: " + (($av | ForEach-Object displayName) -join ', ')) 'Dos antivirus en tiempo real se estorban y ralentizan el equipo: deja solo uno (Defender basta en casa).' 'ms-settings:appsfeatures'
    }
    catch { }
    try {
        $fw = @(Get-NetFirewallProfile -ErrorAction Stop)
        $off = @($fw | Where-Object { -not $_.Enabled } | ForEach-Object Name)
        Add-Chk 'Cortafuegos activado' ($off.Count -eq 0) $(if ($off) { "Desactivado en: $($off -join ', ')" } else { 'Activado en todos los perfiles de red.' }) 'Seguridad de Windows > Firewall y protección de red > activa todos los perfiles.' 'windowsdefender://network'
    }
    catch { }
    $lua = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue).EnableLUA
    Add-Chk 'Control de cuentas de usuario (UAC)' ($lua -ne 0) $(if ($lua -ne 0) { 'Activado.' } else { 'Desactivado: cualquier programa puede cambiar el sistema sin preguntar.' }) 'Panel de control > Cuentas de usuario > Cambiar configuración de Control de cuentas de usuario.' 'ms-settings:privacy'
    try {
        $bl = (New-Object -ComObject Shell.Application).NameSpace("$env:SystemDrive\").Self.ExtendedProperty('System.Volume.BitLockerProtection')
        $on = $bl -in 1, 3, 5
        Add-Chk 'Disco del sistema cifrado (BitLocker / cifrado de dispositivo)' $on $(if ($on) { 'Cifrado.' } elseif ($null -eq $bl) { 'No disponible en esta edición de Windows (usa VeraCrypt).' } else { 'Sin cifrar: si te roban el portátil, pueden leer tus archivos.' }) 'Configuración > Privacidad y seguridad > Cifrado de dispositivo (o BitLocker en Pro). Guarda la clave de recuperación.' 'ms-settings:deviceencryption'
    }
    catch { }
    $hv = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -ErrorAction SilentlyContinue).Enabled
    Add-Chk 'Integridad de memoria (aislamiento del núcleo)' ($hv -eq 1) $(if ($hv -eq 1) { 'Activada.' } else { 'Desactivada.' }) 'Seguridad de Windows > Seguridad del dispositivo > Aislamiento del núcleo > Integridad de memoria.' 'windowsdefender://coreisolation'
    try {
        $last = Get-HotFix -ErrorAction Stop | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1
        $days = if ($last) { [int]((Get-Date) - $last.InstalledOn).TotalDays } else { 999 }
        Add-Chk 'Windows actualizado' ($days -le 40) "Última actualización instalada hace $days día(s)." 'Configuración > Windows Update > Buscar actualizaciones.' 'ms-settings:windowsupdate'
    }
    catch { }
    $pm = @(Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -match 'Bitwarden|KeePass|1Password|Proton Pass|Dashlane|NordPass' })
    Add-Chk 'Gestor de contraseñas' ($pm.Count -gt 0) $(if ($pm) { 'Instalado: ' + (($pm | ForEach-Object DisplayName | Select-Object -Unique) -join ', ') } else { 'No se ha encontrado ninguno.' }) 'Instala Bitwarden o KeePassXC desde este perfil y usa una contraseña distinta en cada sitio.' 'https://bitwarden.com/'
    return $c.ToArray()
}

function Invoke-CkSecurityCheck {
    param($Tool, [switch]$Simulate)
    if ($Simulate) { Write-CkLog '[simulación] revisión de seguridad (solo lectura) e informe HTML'; return New-CkResult $Tool 'Simulada' 'revisión de seguridad' }
    Write-CkLog 'Revisando la seguridad del equipo (solo lectura)…'
    $checks = Get-CkSecurityChecks
    $okN = @($checks | Where-Object Ok).Count
    foreach ($k in $checks) { Write-CkLog ("   {0} {1}: {2}" -f $(if ($k.Ok) { '[OK] ' } else { '[MEJORAR]' }), $k.Name, $k.Detail) $(if ($k.Ok) { 'INFO' } else { 'WARN' }) }
    $e = { param($s) [Net.WebUtility]::HtmlEncode([string]$s) }
    $rows = foreach ($k in $checks) {
        $fix = if ($k.Ok) { '' } else { '<div class="fix">' + (& $e $k.Fix) + $(if ($k.Link) { ' <a href="' + (& $e $k.Link) + '">Abrir</a>' } else { '' }) + '</div>' }
        '<tr class="{0}"><td>{1}</td><td><b>{2}</b><br>{3}{4}</td></tr>' -f $(if ($k.Ok) { 'ok' } else { 'ko' }), $(if ($k.Ok) { '✔' } else { '!' }), (& $e $k.Name), (& $e $k.Detail), $fix
    }
    $html = @"
<!doctype html><html lang="es"><head><meta charset="utf-8"><title>Revisión de seguridad</title>
<style>body{font-family:Segoe UI,sans-serif;margin:28px;color:#1f2937;max-width:900px}h1{font-size:22px}td{padding:10px;border-bottom:1px solid #e5e7eb;vertical-align:top}tr.ok td:first-child{color:#15803d;font-size:20px}tr.ko td:first-child{color:#b45309;font-size:20px;font-weight:bold}.fix{margin-top:6px;color:#92400e}.n{color:#6b7280}a{color:#0e7490}</style></head>
<body><h1>Revisión de seguridad del equipo</h1><p class="n">$(& $e $env:COMPUTERNAME) · $((Get-Date).ToString('dd/MM/yyyy HH:mm')) · $okN de $($checks.Count) correctas. Generado por Eureka_CyberKit (solo lectura: no se ha cambiado nada).</p>
<table>$($rows -join "`n")</table>
<p class="n">¿Dudas o crees que te han engañado? Llama gratis al 017 de INCIBE.</p></body></html>
"@
    $f = Join-Path (Get-CkFolder Exportaciones) ("Revision-seguridad-{0}.html" -f (Get-Date).ToString('yyyyMMdd-HHmm'))
    Set-Content -Path $f -Value $html -Encoding UTF8
    Write-CkLog "Revisión: $okN de $($checks.Count) correctas. Informe: $f" OK
    return New-CkResult $Tool 'OK' "$okN de $($checks.Count) correctas" $f
}

# ------------------------------------------------------------------ entrada común

function Install-CkRecipe {
    param([Parameter(Mandatory)]$Tool, [switch]$Simulate)
    switch ($Tool.install.type) {
        'wslcore' { return Install-CkWslCore -Tool $Tool -Simulate:$Simulate }
        'wsldistro' { return Install-CkWslDistro -Tool $Tool -Simulate:$Simulate }
        'wslapt' { return Install-CkWslPack -Tool $Tool -Simulate:$Simulate }
        'recipe' {
            switch ($Tool.install.recipe) {
                'sysmon-config' { return Install-CkSysmonConfig -Tool $Tool -Simulate:$Simulate }
                'sandbox-lab' { return Install-CkSandboxLab -Tool $Tool -Simulate:$Simulate }
                'firefox-osint' { return Install-CkFirefoxOsint -Tool $Tool -Simulate:$Simulate }
                'osint-vault' { return Install-CkOsintVault -Tool $Tool -Simulate:$Simulate }
                'security-check' { return Invoke-CkSecurityCheck -Tool $Tool -Simulate:$Simulate }
            }
        }
    }
    return New-CkResult $Tool 'Error' "Receta desconocida: $($Tool.install.type)/$($Tool.install.recipe)"
}

function Uninstall-CkRecipe {
    param([Parameter(Mandatory)]$Tool, [switch]$Simulate)
    $i = $Tool.install
    if ($Simulate) { return New-CkResult $Tool 'Simulada' "deshacer $($i.type)" }
    switch ($i.type) {
        'wslapt' {
            $list = (@($i.packages | Where-Object { $_ -match '^[a-z0-9][a-z0-9.+-]*$' })) -join ' '
            $r = Invoke-CkWslScript -Distro $i.distro -Label $Tool.name -Script ((Get-CkWslPrepScript) + "apt-get purge -y -q $list && apt-get autoremove -y -q && echo CK-OK || echo CK-FALLA")
            return New-CkResult $Tool $(if ($r.Result -eq 'CK-OK') { 'OK' } else { 'Error' }) 'paquetes eliminados de Kali'
        }
        'wsldistro' {
            $r = Invoke-CkWslRaw @('--unregister', [string]$i.distro) 300
            return New-CkResult $Tool $(if ($r.Code -eq 0) { 'OK' } else { 'Error' }) 'distribución eliminada con todos sus datos'
        }
        'recipe' {
            switch ($i.recipe) {
                'sysmon-config' {
                    $exe = Join-Path $env:SystemRoot 'Sysmon64.exe'
                    if (-not (Test-Path $exe)) { return New-CkResult $Tool 'Omitida' 'Sysmon no está instalado.' }
                    try { $p = Start-Process $exe -ArgumentList '-u' -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop; return New-CkResult $Tool $(if ($p.ExitCode -eq 0) { 'OK' } else { 'Error' }) 'Sysmon desinstalado' }
                    catch { return New-CkResult $Tool 'Error' 'Permiso de administrador denegado.' }
                }
                'sandbox-lab' { $lab = Get-CkLabPaths; Remove-Item $lab.Wsb, $lab.Link -Force -ErrorAction SilentlyContinue; return New-CkResult $Tool 'OK' 'laboratorio eliminado (la carpeta de muestras se conserva)' }
                'firefox-osint' { Remove-Item (Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Firefox OSINT (investigación).lnk') -Force -ErrorAction SilentlyContinue; return New-CkResult $Tool 'OK' 'acceso directo quitado; el perfil se borra desde about:profiles en Firefox' }
            }
        }
    }
    return New-CkResult $Tool 'Omitida' 'No hay nada que desinstalar (son datos tuyos).'
}

function Get-CkRecipeState {
    <# Estado de las recetas y de WSL/Kali: hashtable id -> texto. #>
    param([Parameter(Mandatory)]$Catalog)
    $s = @{}
    $wslTools = @($Catalog.Tools | Where-Object { $_.install -and $_.install.type -in 'wslcore', 'wsldistro', 'wslapt' })
    if ($wslTools -and (Test-Path $script:WslExe)) {
        $ready = Test-CkWslReady
        $distros = if ($ready) { Get-CkWslDistros } else { @() }
        $pkCache = @{}
        foreach ($t in $wslTools) {
            switch ($t.install.type) {
                'wslcore' { if ($ready) { $s[$t.id] = 'Instalado' } }
                'wsldistro' { if ($distros -contains $t.install.distro) { $s[$t.id] = 'Instalada en WSL' } }
                'wslapt' {
                    $d = [string]$t.install.distro
                    if ($distros -notcontains $d) { continue }
                    if (-not $pkCache.ContainsKey($d)) { $pkCache[$d] = Get-CkWslPackages $d }
                    $pk = @($t.install.packages); $have = @($pk | Where-Object { $pkCache[$d].ContainsKey($_) }).Count
                    if ($have -eq $pk.Count) { $s[$t.id] = 'Instalado en Kali' } elseif ($have -gt 0) { $s[$t.id] = "Parcial en Kali ($have/$($pk.Count))" }
                }
            }
        }
    }
    foreach ($t in @($Catalog.Tools | Where-Object { $_.install -and $_.install.type -eq 'recipe' })) {
        switch ($t.install.recipe) {
            'sysmon-config' { if (Get-Service -Name 'Sysmon64' -ErrorAction SilentlyContinue) { $s[$t.id] = 'Servicio activo' } }
            'sandbox-lab' { if (Test-Path (Get-CkLabPaths).Wsb) { $s[$t.id] = 'Preparado' } }
            'firefox-osint' { if (Test-Path (Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles\cyberkit-osint\user.js')) { $s[$t.id] = 'Perfil creado' } }
            'osint-vault' { if (Test-Path (Join-Path (Get-CkVaultPath) 'Plantillas\Hallazgo.md')) { $s[$t.id] = 'Creado' } }
            'security-check' {
                $last = Get-ChildItem (Join-Path (Get-CkDataRoot) 'Exportaciones') -Filter 'Revision-seguridad-*.html' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if ($last) { $s[$t.id] = 'Última: ' + $last.LastWriteTime.ToString('dd/MM/yyyy') }
            }
        }
    }
    return $s
}

function Open-CkRecipe {
    <# «Abrir» de las recetas en la interfaz. #>
    param([Parameter(Mandatory)]$Tool)
    $i = $Tool.install
    switch ($i.type) {
        { $_ -in 'wsldistro', 'wslapt' } {
            $wt = Get-Command wt.exe -ErrorAction SilentlyContinue
            if ($wt) { Start-Process $wt.Source -ArgumentList 'wsl.exe', '-d', $i.distro } else { Start-Process $script:WslExe -ArgumentList '-d', $i.distro }
        }
        'recipe' {
            switch ($i.recipe) {
                'sysmon-config' { Start-Process (Join-Path $env:SystemRoot 'System32\eventvwr.exe') -ArgumentList '/c:Microsoft-Windows-Sysmon/Operational' }
                'sandbox-lab' { $lab = Get-CkLabPaths; Start-Process explorer.exe "`"$($lab.Samples)`""; if (Test-Path $lab.Wsb) { Start-Process $lab.Wsb } }
                'firefox-osint' { $ff = "$env:ProgramFiles\Mozilla Firefox\firefox.exe"; if (Test-Path $ff) { Start-Process $ff -ArgumentList '-P', 'OSINT-CyberKit', '-no-remote' } }
                'osint-vault' { Start-Process explorer.exe "`"$(Get-CkVaultPath)`"" }
                'security-check' { $last = Get-ChildItem (Join-Path (Get-CkDataRoot) 'Exportaciones') -Filter 'Revision-seguridad-*.html' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($last) { Start-Process $last.FullName } }
            }
        }
    }
}

Export-ModuleMember -Function Invoke-CkWslRaw, Test-CkWslReady, Get-CkWslDistros, Invoke-CkWslScript, Get-CkWslPackages, Update-CkWslDistro, Get-CkSecurityChecks, Install-CkRecipe, Uninstall-CkRecipe, Get-CkRecipeState, Open-CkRecipe, Get-CkLabPaths, Get-CkVaultPath
