# Updates.psm1 - Comprobación y actualización automática (al iniciar) de lo instalado con winget y del kit portable.
# Rápido: una sola consulta «winget upgrade» para todo y caché de 6 horas de las versiones de GitHub.
# Transparente: cada elemento lleva una estimación de duración que se refina con la velocidad real y el historial.

$script:GhTtlHours = 6

function Get-CkGithubLatestCached {
    <# Última versión de un repositorio con caché en Config\versiones-cache.json (evita el límite de 60 consultas/hora). #>
    param([Parameter(Mandatory)]$Tool)
    $f = Join-Path (Get-CkFolder Config) 'versiones-cache.json'
    $cache = @{}
    if (Test-Path $f) { try { (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $cache[$_.Name] = $_.Value } } catch { } }
    $key = $Tool.id
    $c = $cache[$key]
    if ($c -and ([DateTime]::UtcNow - [DateTime]$c.checked).TotalHours -lt $script:GhTtlHours) { return $c }
    $src = Resolve-CkPortableSource $Tool
    $c = [pscustomobject]@{ version = $src.Version; size = [long]$src.Size; checked = [DateTime]::UtcNow.ToString('o') }
    $cache[$key] = $c
    try { ([pscustomobject]$cache | ConvertTo-Json -Depth 3) | Set-Content $f -Encoding UTF8 } catch { }
    return $c
}

function Get-CkWingetUpgrades {
    <# id -> @{ From; To } de los paquetes del catálogo con actualización disponible (una sola llamada a winget). #>
    param([Parameter(Mandatory)][string[]]$Ids)
    $res = @{}
    $wg = Get-CkWingetPath
    if (-not $wg -or -not $Ids) { return $res }
    $prev = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    try { $out = @(& $wg upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>&1 | ForEach-Object { [string]$_ }) }
    finally { try { [Console]::OutputEncoding = $prev } catch { } }
    $truncated = $false
    foreach ($l in $out) {
        if ($l -match '…') { $truncated = $true }
        foreach ($id in $Ids) {
            if ($l -match ('(?<!\S)' + [regex]::Escape($id) + '\s+(\S+)\s+(\S+)')) { $res[$id] = @{ From = $Matches[1]; To = $Matches[2] } }
        }
    }
    if ($truncated) {
        # Si la tabla salió recortada, se confirma uno a uno lo que no se encontró
        foreach ($id in @($Ids | Where-Object { -not $res.ContainsKey($_) })) {
            $o = @(& $wg list --id $id --exact --upgrade-available --accept-source-agreements --disable-interactivity 2>&1 | ForEach-Object { [string]$_ })
            foreach ($l in $o) { if ($l -match ('(?<!\S)' + [regex]::Escape($id) + '\s+(\S+)\s+(\S+)')) { $res[$id] = @{ From = $Matches[1]; To = $Matches[2] } } }
        }
    }
    return $res
}

function Get-CkUpdates {
    <# Lista de actualizaciones pendientes: herramientas instaladas con winget y herramientas del kit portable (GitHub). #>
    param([Parameter(Mandatory)]$Catalog, [hashtable]$Installed = @{}, [string]$Destination)
    $perf = Get-CkPerf
    $speed = if ($perf.SpeedBps -gt 0) { $perf.SpeedBps } else { 5MB }
    $items = New-Object System.Collections.Generic.List[object]
    $wgIds = @{}
    foreach ($t in $Catalog.Tools) {
        if ($Installed.ContainsKey($t.id) -and $t.install -and $t.install.type -in 'winget', 'msstore') { $wgIds[[string]$t.install.id] = $t }
    }
    if ($wgIds.Count) {
        $up = Get-CkWingetUpgrades -Ids @($wgIds.Keys)
        foreach ($k in $up.Keys) {
            $t = $wgIds[$k]
            $est = if ($perf.Durations[[string]$t.install.id]) { $perf.Durations[[string]$t.install.id] } else { 60 }
            $items.Add([pscustomobject]@{ Id = $t.id; Name = $t.name; Kind = 'winget'; From = $up[$k].From; To = $up[$k].To; Size = 0L; Estimate = [double]$est })
        }
    }
    if ($Destination -and (Test-Path $Destination)) {
        $m = Get-CkPortableManifest $Destination
        foreach ($e in $m.Values) {
            $t = $Catalog.ById[$e.id]
            if (-not $t -or -not $t.portable -or $t.portable.type -ne 'github') { continue }
            try {
                $c = Get-CkGithubLatestCached $t
                if ($c.version -and [string]$c.version -ne [string]$e.version) {
                    $est = [double]$c.size / $speed + [double]$c.size / 60MB + 2
                    $items.Add([pscustomobject]@{ Id = $t.id; Name = $t.name; Kind = 'portable'; From = [string]$e.version; To = [string]$c.version; Size = [long]$c.size; Estimate = [Math]::Round($est, 1) })
                }
            }
            catch { Write-CkLog "No se pudo comprobar la versión de $($t.name): $($_.Exception.Message)" WARN; if ($_.Exception.Message -match 'limitado') { break } }
        }
    }
    # Lo más rápido primero: quedan libres antes más herramientas
    return , @($items | Sort-Object Estimate)
}

function Invoke-CkUpdateItem {
    <# Actualiza un elemento devuelto por Get-CkUpdates. #>
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)]$Item, [string]$Destination)
    $t = $Catalog.ById[$Item.Id]
    Set-CkEta ([int]$Item.Estimate)
    Write-CkLog ("[auto] {0}: {1} -> {2}" -f $t.name, $Item.From, $Item.To)
    if ($Item.Kind -eq 'winget') {
        $src = if ($t.install.type -eq 'msstore') { 'msstore' } else { 'winget' }
        $code = Invoke-CkWinget @('upgrade', '--id', [string]$t.install.id, '--exact', '--source', $src, '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity', '--silent') -Key ([string]$t.install.id)
        $ok = Test-CkWingetOk $code
        Write-CkLog ("[auto] {0}: {1}" -f $t.name, (Get-CkWingetMessage $code)) $(if ($ok) { 'OK' } else { 'WARN' })
        return New-CkResult $t $(if ($ok) { 'OK' } else { 'Error' }) (Get-CkWingetMessage $code)
    }
    $t0 = [DateTime]::UtcNow
    $r = Save-CkPortable -Tool $t -Destination $Destination
    if ($r.Status -eq 'OK') { Save-CkPerf -Key "portable:$($t.id)" -Seconds ([DateTime]::UtcNow - $t0).TotalSeconds }
    return $r
}

function Invoke-CkAutoUpdate {
    <# Comprueba y aplica todas las actualizaciones (lo usa la consola con -Actualizar). La interfaz usa la cola. #>
    param([Parameter(Mandatory)]$Catalog, [hashtable]$Installed = @{}, [string]$Destination, [switch]$Simulate)
    Write-CkLog 'Buscando actualizaciones…'
    $items = Get-CkUpdates -Catalog $Catalog -Installed $Installed -Destination $Destination
    if (-not $items) { Write-CkLog 'Todo está al día.' OK; return @() }
    $total = ($items | Measure-Object Estimate -Sum).Sum
    Write-CkLog ("{0} actualización(es), tiempo estimado {1}:" -f $items.Count, (Format-CkDuration $total))
    foreach ($i in $items) { Write-CkLog ("   {0}: {1} -> {2} (~{3})" -f $i.Name, $i.From, $i.To, (Format-CkDuration $i.Estimate)) }
    if ($Simulate) { return @($items | ForEach-Object { New-CkResult $Catalog.ById[$_.Id] 'Simulada' "$($_.From) -> $($_.To)" }) }
    $res = foreach ($i in $items) { if (Test-CkCancel) { break }; Invoke-CkUpdateItem -Catalog $Catalog -Item $i -Destination $Destination }
    return @($res)
}


# ------------------------------------------------------------------ prioridad, descarga previa e instalación diferida
# Las actualizaciones CRÍTICAS (de seguridad) se instalan solas; las NORMALES se descargan y esperan al usuario.

function Get-CkUpdatesFile { Join-Path (Get-CkFolder Config) 'actualizaciones.json' }
function Get-CkUpdateCacheDir { $d = Join-Path (Get-CkDataRoot) 'Actualizaciones'; if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }; $d }

function Get-CkPendingUpdates {
    $f = Get-CkUpdatesFile
    if (-not (Test-Path $f)) { return @() }
    try { return @((Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json).items | Where-Object { $_ }) } catch { return @() }
}

function Save-CkPendingUpdates([object[]]$Items) {
    $m = [Threading.Mutex]::new($false, 'Local\Eureka_CyberKit_updates')
    [void]$m.WaitOne(5000)
    try { ([pscustomobject]@{ updated = (Get-Date).ToString('s'); items = @($Items) } | ConvertTo-Json -Depth 5) | Set-Content (Get-CkUpdatesFile) -Encoding UTF8 }
    finally { $m.ReleaseMutex(); $m.Dispose() }
}

function Set-CkPendingUpdate($Item) {
    $all = @(Get-CkPendingUpdates | Where-Object { -not ($_.Id -eq $Item.Id -and $_.Kind -eq $Item.Kind) })
    Save-CkPendingUpdates (@($all) + @($Item))
}

function Remove-CkPendingUpdate($Item) {
    <# Quita de la lista una actualización ya instalada y borra su descarga. #>
    Save-CkPendingUpdates @(Get-CkPendingUpdates | Where-Object { -not ($_.Id -eq $Item.Id -and $_.Kind -eq $Item.Kind) })
    if ($Item.File) { $d = Split-Path $Item.File -Parent; $c = Get-CkUpdateCacheDir; if ($d -and $c -and $d.StartsWith($c, [StringComparison]::OrdinalIgnoreCase) -and $d -ne $c) { Remove-CkTree $d } }
}

function Get-CkWingetNotes([string]$Id) {
    <# Notas de la versión publicada en winget (sección «Notas de la versión» / «Release Notes»). #>
    $wg = Get-CkWingetPath
    if (-not $wg) { return '' }
    $prev = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    try { $out = @(& $wg show --id $Id --exact --accept-source-agreements --disable-interactivity 2>&1 | ForEach-Object { [string]$_ }) }
    finally { try { [Console]::OutputEncoding = $prev } catch { } }
    $on = $false; $sb = New-Object Text.StringBuilder
    foreach ($l in $out) {
        if ($l -match '^(Notas de la versi.n|Release Notes)\s*:') { $on = $true; [void]$sb.AppendLine(($l -replace '^[^:]+:\s*', '')); continue }
        if ($on -and $l -match '^\S[^:]{2,40}:(\s|$)') { break }
        if ($on) { [void]$sb.AppendLine($l.Trim()) }
    }
    return $sb.ToString().Trim()
}

function Get-CkGithubNotes($Tool) {
    if (-not $Tool.portable -or $Tool.portable.type -notin 'github', 'githubsource') { return '' }
    try { $r = Get-CkGithubRelease $Tool.portable.repo; return [string]$r.body } catch { return '' }
}

function Get-CkUpdatePriority {
    <# Crítica si las notas de la versión nueva hablan de seguridad/CVE o si el producto tiene entradas recientes
       (últimos 90 días) en el catálogo KEV de CISA. Devuelve @{ Critical; Reason; Notes }. #>
    param([Parameter(Mandatory)]$Tool, [Parameter(Mandatory)]$Item, $Kev)
    $notes = if ($Item.Kind -eq 'winget') { Get-CkWingetNotes ([string]$Tool.install.id) } else { Get-CkGithubNotes $Tool }
    $why = Test-CkSecurityText $notes
    if (-not $why -and (Get-Command Find-CkKevForTool -ErrorAction SilentlyContinue)) {
        try {
            $recent = @(Find-CkKevForTool -Tool $Tool -Kev $Kev | Where-Object { [datetime]$_.added -gt (Get-Date).AddDays(-90) })
            if ($recent) { $why = "el producto tiene vulnerabilidades explotadas activamente añadidas a CISA KEV en los últimos 90 días ($(($recent | Select-Object -First 2 | ForEach-Object cveID) -join ', '))" }
        } catch { }
    }
    $short = if ($notes.Length -gt 1500) { $notes.Substring(0, 1500) + '…' } else { $notes }
    return @{ Critical = [bool]$why; Reason = $(if ($why) { $why } else { 'mejoras y correcciones sin indicios de seguridad' }); Notes = $short }
}

function Get-CkYamlValue([string]$Yaml, [string]$Key) {
    $m = [regex]::Match($Yaml, "(?m)^\s*$([regex]::Escape($Key)):\s*(.+?)\s*$")
    if ($m.Success) { return $m.Groups[1].Value.Trim().Trim("'").Trim('"') }
    return ''
}

function Save-CkUpdateDownload {
    <# Descarga la actualización sin instalarla. winget: «winget download» (instalador + manifiesto, huella verificada
       por winget). Portable: descarga a la caché con la verificación habitual. Devuelve el elemento con Status/File. #>
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)]$Item)
    $t = $Catalog.ById[$Item.Id]
    $dir = Join-Path (Get-CkUpdateCacheDir) ("{0}-{1}" -f $Item.Id, ($Item.To -replace '[^\w.\-]', '_'))
    if (Test-Path $dir) { Remove-CkTree $dir }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Write-CkLog ("Descargando la actualización de {0} ({1} -> {2}) para instalarla cuando quieras…" -f $t.name, $Item.From, $Item.To)
    if ($Item.Kind -eq 'winget') {
        $code = Invoke-CkWinget @('download', '--id', [string]$t.install.id, '--exact', '--download-directory', $dir, '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') -Key "download:$($t.install.id)"
        $inst = Get-ChildItem $dir -File | Where-Object { $_.Extension -notin '.yaml', '.yml' } | Select-Object -First 1
        $man = Get-ChildItem $dir -File -Filter *.yaml | Select-Object -First 1
        if ($code -ne 0 -or -not $inst) { $Item.Status = 'Error'; $Item.Detail = "No se pudo descargar ($(Get-CkWingetMessage $code))"; return $Item }
        $Item.File = $inst.FullName; $Item.Manifest = $(if ($man) { $man.FullName } else { '' }); $Item.Size = $inst.Length
    }
    else {
        $src = Resolve-CkPortableSource $t
        $f = Join-Path $dir $src.FileName
        $bytes = Save-CkDownload -Url $src.Url -Path $f -ExpectedSize $src.Size -Label $t.name
        $hash = Get-CkSha256 $f
        if ($src.Sha256 -and $hash -ne $src.Sha256) { Remove-CkTree $dir; $Item.Status = 'Error'; $Item.Detail = 'La huella SHA-256 no coincide con la publicada: descarga descartada'; return $Item }
        $Item.File = $f; $Item.Sha256 = $hash; $Item.Size = $bytes
    }
    $Item.Status = 'Descargada'; $Item.Detail = 'Lista para instalar'
    Write-CkLog ("{0}: actualización descargada ({1:N1} MB); queda a la espera de que pulses Instalar." -f $t.name, ($Item.Size / 1MB)) OK
    return $Item
}

function Install-CkUpdateDownloaded {
    <# Instala una actualización ya descargada, en silencio y sin volver a descargarla. #>
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)]$Item)
    $t = $Catalog.ById[$Item.Id]
    if (-not $Item.File -or -not (Test-Path $Item.File)) { Write-CkLog "$($t.name): la descarga ya no está; se instala directamente." WARN; return Invoke-CkUpdateItem -Catalog $Catalog -Item $Item -Destination (Get-CkKitPath) }
    if ($Item.Kind -ne 'winget') { return Save-CkPortable -Tool $t -Destination (Get-CkKitPath) -LocalFile $Item.File -LocalVersion $Item.To }
    $yaml = if ($Item.Manifest -and (Test-Path $Item.Manifest)) { Get-Content $Item.Manifest -Raw -Encoding UTF8 } else { '' }
    $type = (Get-CkYamlValue $yaml 'InstallerType').ToLowerInvariant()
    if (-not $type) { $type = (Get-CkYamlValue $yaml 'NestedInstallerType').ToLowerInvariant() }
    $silent = Get-CkYamlValue $yaml 'Silent'
    $custom = Get-CkYamlValue $yaml 'Custom'
    $file = $Item.File; $exe = $file; $args0 = ''
    switch -Regex ($type) {
        '^(msi|wix)$' { $exe = Join-Path $env:SystemRoot 'System32\msiexec.exe'; $args0 = "/i `"$file`" /qn /norestart $custom" }
        '^inno$' { $args0 = $(if ($silent) { $silent } else { '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-' }) + " $custom" }
        '^nullsoft$' { $args0 = $(if ($silent) { $silent } else { '/S' }) + " $custom" }
        '^burn$' { $args0 = $(if ($silent) { $silent } else { '/quiet /norestart' }) + " $custom" }
        '^exe$' { if ($silent) { $args0 = "$silent $custom" } else { $exe = $null } }
        default { $exe = $null }
    }
    if (-not $exe) { Write-CkLog "$($t.name): instalador de tipo «$type» sin modo silencioso conocido; se usa winget." ; return Invoke-CkUpdateItem -Catalog $Catalog -Item $Item -Destination (Get-CkKitPath) }
    Write-CkLog ("Instalando la actualización de {0} desde la descarga ({1})…" -f $t.name, $type)
    $t0 = [DateTime]::UtcNow
    $est = (Get-CkPerf).Durations["install:$($t.install.id)"]; Set-CkEta $(if ($est) { [int]$est } else { 30 }); Set-CkProgress -1 'Instalando…'
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $args0.Trim() -PassThru -WindowStyle Hidden -ErrorAction Stop
        [void]$p.Handle
        if (-not $p.WaitForExit(20 * 60000)) { try { $p.Kill() } catch { }; return New-CkResult $t 'Error' 'el instalador no terminó en 20 min' }
        $code = $p.ExitCode
    }
    catch { return New-CkResult $t 'Error' "no se pudo lanzar el instalador: $($_.Exception.Message)" }
    Set-CkProgress 100 ''; Set-CkEta -1
    if ($code -in 0, 3010, 1641) {
        Save-CkPerf -Key "install:$($t.install.id)" -Seconds ([DateTime]::UtcNow - $t0).TotalSeconds
        Write-CkLog ("{0}: actualizada a {1}{2}" -f $t.name, $Item.To, $(if ($code -ne 0) { ' (reinicia para terminar)' } else { '' })) OK
        return New-CkResult $t 'OK' "actualizada a $($Item.To)"
    }
    Write-CkLog "$($t.name): el instalador devolvió $code; se intenta con winget." WARN
    return Invoke-CkUpdateItem -Catalog $Catalog -Item $Item -Destination (Get-CkKitPath)
}

function Invoke-CkUpdateCycle {
    <# Ciclo completo al iniciar: busca, clasifica, instala las críticas y descarga las normales. Pensado para el
       trabajo en segundo plano de la interfaz y para la consola. #>
    param([Parameter(Mandatory)]$Catalog, [hashtable]$Installed = @{}, [string]$Destination, [switch]$Simulate)
    $items = @(Get-CkUpdates -Catalog $Catalog -Installed $Installed -Destination $Destination)
    $kev = try { Get-CkKev } catch { $null }
    $known = @{}; foreach ($p in Get-CkPendingUpdates) { $known["$($p.Id)|$($p.Kind)"] = $p }
    $out = foreach ($it in $items) {
        $t = $Catalog.ById[$it.Id]
        $pr = Get-CkUpdatePriority -Tool $t -Item $it -Kev $kev
        $prev = $known["$($it.Id)|$($it.Kind)"]
        $status = if ($prev -and $prev.To -eq $it.To -and $prev.Status -in 'Descargada', 'Pospuesta') { $prev.Status } else { $(if ($pr.Critical) { 'Crítica: se instala sola' } else { 'Pendiente de descarga' }) }
        [pscustomobject]@{ Id = $it.Id; Name = $it.Name; Kind = $it.Kind; From = $it.From; To = $it.To; Size = [long]$it.Size; Estimate = $it.Estimate
            Critical = $pr.Critical; Reason = $pr.Reason; Notes = $pr.Notes; Status = $status; Detail = ''
            File = $(if ($prev) { $prev.File } else { '' }); Manifest = $(if ($prev) { $prev.Manifest } else { '' }); Sha256 = ''; Found = (Get-Date).ToString('s') }
    }
    Save-CkPendingUpdates @($out)
    return , @($out)
}

Export-ModuleMember -Function Get-CkPendingUpdates, Save-CkPendingUpdates, Set-CkPendingUpdate, Remove-CkPendingUpdate, Get-CkWingetNotes, Get-CkUpdatePriority, Save-CkUpdateDownload, Install-CkUpdateDownloaded, Invoke-CkUpdateCycle, Get-CkUpdateCacheDir, Get-CkGithubLatestCached, Get-CkWingetUpgrades, Get-CkUpdates, Invoke-CkUpdateItem, Invoke-CkAutoUpdate
