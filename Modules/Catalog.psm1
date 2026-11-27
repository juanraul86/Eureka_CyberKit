# Catalog.psm1 - Catálogo de herramientas y perfiles, validación, dependencias y detección de lo instalado.

$script:InstallTypes  = 'winget', 'msstore', 'psgallery', 'feature', 'page', 'wslcore', 'wsldistro', 'wslapt', 'recipe'
$script:Recipes = 'sysmon-config', 'sandbox-lab', 'firefox-osint', 'osint-vault', 'security-check'
$script:PortableTypes = 'github', 'githubsource', 'url', 'psgallery', 'page'

function Get-CkCatalog {
    $tools = @((Get-CkJson 'tools.json').tools)
    $profiles = @((Get-CkJson 'profiles.json').profiles)
    $byId = @{}
    foreach ($t in $tools) {
        foreach ($k in 'install', 'portable', 'requires', 'notes', 'warning', 'detect') {
            if (-not $t.PSObject.Properties[$k]) { $t | Add-Member -NotePropertyName $k -NotePropertyValue $null }
        }
        if (-not $t.PSObject.Properties['dependencies']) { $t | Add-Member -NotePropertyName dependencies -NotePropertyValue @() }
        $byId[$t.id] = $t
    }
    $profiles += Get-CkCustomProfile -Tools $tools
    [pscustomobject]@{ Tools = $tools; Profiles = $profiles; ById = $byId }
}

function Get-CkCustomProfileFile { Join-Path (Get-CkFolder Config) 'perfil-personalizado.json' }

function Get-CkCustomProfile {
    <# Perfil «Mi selección»: muestra todo el catálogo y marca las herramientas que el usuario guardó (Config\perfil-personalizado.json). #>
    param([Parameter(Mandatory)]$Tools)
    $all = @($Tools | ForEach-Object id)
    $saved = @()
    try { $f = Get-CkCustomProfileFile; if (Test-Path $f) { $saved = @((Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json).tools | Where-Object { $all -contains $_ }) } } catch { }
    [pscustomobject]@{
        id = 'custom'; name = 'Mi selección (perfil personalizado)'; short = 'Mi selección'; custom = $true
        description = 'Las herramientas que tú eliges, de todo el catálogo.'
        detail = 'Para quien ya sabe qué necesita. Verás el catálogo completo: marca las herramientas que quieras y pulsa «Guardar como mi perfil». La próxima vez que elijas este perfil se marcarán solas, listas para instalar o descargar.'
        advice = 'Marca lo que quieras usar y pulsa «Guardar como mi perfil». Puedes cambiar la selección y volver a guardarla cuando quieras.'
        tools = $all; recommended = $saved
    }
}

function Save-CkCustomProfile {
    param([Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Ids)
    [pscustomobject]@{ version = 1; saved = (Get-Date).ToString('s'); tools = @($Ids | Sort-Object -Unique) } | ConvertTo-Json | Set-Content (Get-CkCustomProfileFile) -Encoding UTF8
}

function Get-CkProfile {
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$Id)
    $p = $Catalog.Profiles | Where-Object { $_.id -eq $Id -or $_.name -eq $Id -or $_.short -eq $Id } | Select-Object -First 1
    if (-not $p) { throw "No existe el perfil '$Id'. Perfiles: $(($Catalog.Profiles | ForEach-Object id) -join ', ')." }
    return $p
}

function Test-CkCatalog {
    <# Devuelve la lista de problemas del catálogo (vacía si es correcto). #>
    param([Parameter(Mandatory)]$Catalog)
    $problems = New-Object System.Collections.Generic.List[string]
    $seen = @{}
    foreach ($t in $Catalog.Tools) {
        $id = $t.id
        if (-not $id -or $id -notmatch '^[a-z0-9][a-z0-9-]*$') { $problems.Add("Id no válido: '$id'"); continue }
        if ($seen[$id]) { $problems.Add("Id repetido: $id") }
        $seen[$id] = $true
        foreach ($f in 'name', 'category', 'description', 'license', 'homepage') { if (-not $t.$f) { $problems.Add("$id`: falta '$f'") } }
        if ($t.homepage -and $t.homepage -notmatch '^https://') { $problems.Add("$id`: la web no es https") }
        if (-not $t.install -and -not $t.portable) { $problems.Add("$id`: no tiene ni instalación ni versión portable") }
        if ($t.install) {
            $i = $t.install
            if ($script:InstallTypes -notcontains $i.type) { $problems.Add("$id`: install.type desconocido '$($i.type)'") }
            switch ($i.type) {
                'winget' { if ($i.id -notmatch '^[A-Za-z0-9][\w.+-]*\.[\w.+-]+$') { $problems.Add("$id`: id de winget no válido '$($i.id)'") } }
                'msstore' { if ($i.id -notmatch '^[0-9A-Z]{12}$') { $problems.Add("$id`: id de Microsoft Store no válido '$($i.id)'") } }
                'psgallery' { if (-not $i.module) { $problems.Add("$id`: falta install.module") } }
                'feature' { if (-not $i.name) { $problems.Add("$id`: falta install.name") } }
                'page' { if ($i.url -notmatch '^https://') { $problems.Add("$id`: install.url debe ser https") } }
                'wsldistro' { if ($i.distro -notmatch '^[a-z0-9][a-z0-9.-]*$') { $problems.Add("$id`: install.distro no válido") } }
                'wslapt' {
                    if ($i.distro -notmatch '^[a-z0-9][a-z0-9.-]*$') { $problems.Add("$id`: install.distro no válido") }
                    if (-not @($i.packages).Count) { $problems.Add("$id`: install.packages vacío") }
                    foreach ($pk in @($i.packages)) { if ($pk -notmatch '^[a-z0-9][a-z0-9.+-]*$') { $problems.Add("$id`: paquete no válido '$pk'") } }
                }
                'recipe' { if ($script:Recipes -notcontains $i.recipe) { $problems.Add("$id`: receta desconocida '$($i.recipe)'") } }
            }
        }
        if ($t.portable) {
            $p = $t.portable
            if ($script:PortableTypes -notcontains $p.type) { $problems.Add("$id`: portable.type desconocido '$($p.type)'") }
            switch ($p.type) {
                'github' {
                    if ($p.repo -notmatch '^[\w.-]+/[\w.-]+$') { $problems.Add("$id`: portable.repo no válido") }
                    try { [void][regex]::new([string]$p.asset) } catch { $problems.Add("$id`: portable.asset no es una expresión regular válida") }
                    if (-not $p.asset) { $problems.Add("$id`: falta portable.asset") }
                }
                'githubsource' { if ($p.repo -notmatch '^[\w.-]+/[\w.-]+$') { $problems.Add("$id`: portable.repo no válido") } }
                'url' {
                    if ($p.url -notmatch '^https://') { $problems.Add("$id`: portable.url debe ser https") }
                    if ($p.file -notmatch '^[\w.+-]+$') { $problems.Add("$id`: portable.file no válido") }
                    if ($p.PSObject.Properties['signer'] -and $p.signer) { try { [void][regex]::new([string]$p.signer) } catch { $problems.Add("$id`: portable.signer no es una expresión regular válida") } }
                }
                'psgallery' { if (-not $p.module) { $problems.Add("$id`: falta portable.module") } }
                'page' { if ($p.url -notmatch '^https://') { $problems.Add("$id`: portable.url debe ser https") } }
            }
        }
        foreach ($d in @($t.dependencies)) { if ($d -and -not $Catalog.ById.ContainsKey($d)) { $problems.Add("$id`: la dependencia '$d' no existe") } }
    }
    $pseen = @{}
    foreach ($p in $Catalog.Profiles) {
        if ($pseen[$p.id]) { $problems.Add("Perfil repetido: $($p.id)") }
        $pseen[$p.id] = $true
        foreach ($f in 'name', 'short', 'description', 'detail', 'advice') { if (-not $p.$f) { $problems.Add("Perfil $($p.id): falta '$f'") } }
        foreach ($x in @($p.tools) + @($p.recommended)) { if (-not $Catalog.ById.ContainsKey($x)) { $problems.Add("Perfil $($p.id): la herramienta '$x' no existe") } }
        foreach ($x in @($p.recommended)) { if (@($p.tools) -notcontains $x) { $problems.Add("Perfil $($p.id): '$x' es recomendada pero no está en la lista del perfil") } }
        $dup = @($p.tools | Group-Object | Where-Object Count -gt 1)
        foreach ($g in $dup) { $problems.Add("Perfil $($p.id): '$($g.Name)' aparece repetida") }
    }
    $orphans = @($Catalog.Tools | Where-Object { $id = $_.id; -not @($Catalog.Profiles | Where-Object { @($_.tools) -contains $id }) })
    foreach ($o in $orphans) { $problems.Add("La herramienta '$($o.id)' no está en ningún perfil") }
    return , $problems.ToArray()
}

function Resolve-CkDependencies {
    <# Ordena la selección para que cada dependencia se procese antes que quien la necesita. #>
    param([Parameter(Mandatory)][string[]]$Ids, [Parameter(Mandatory)]$Catalog)
    $ordered = New-Object System.Collections.Generic.List[string]
    $visiting = @{}
    $visit = $null
    $visit = {
        param($id)
        if ($ordered.Contains($id)) { return }
        if (-not $Catalog.ById.ContainsKey($id)) { return }
        if ($visiting[$id]) { return }
        $visiting[$id] = $true
        foreach ($dep in @($Catalog.ById[$id].dependencies)) { if ($dep) { & $visit $dep } }
        $visiting[$id] = $false
        $ordered.Add($id)
    }
    foreach ($id in $Ids) { if ($id) { & $visit $id } }
    return , $ordered.ToArray()
}

function Get-CkInstallLabel($Tool) {
    if (-not $Tool.install) { return '—' }
    switch ($Tool.install.type) { 'winget' { 'winget' } 'msstore' { 'Microsoft Store' } 'psgallery' { 'Módulo PowerShell' } 'feature' { 'Característica de Windows' } 'page' { 'Desde su web' } 'wslcore' { 'Windows (WSL)' } 'wsldistro' { 'WSL' } 'wslapt' { 'Dentro de Kali' } 'recipe' { 'Automática' } default { '—' } }
}

function Get-CkPortableLabel($Tool) {
    if (-not $Tool.portable) { return '—' }
    switch ($Tool.portable.type) { 'github' { 'GitHub' } 'githubsource' { 'Código (GitHub)' } 'url' { 'Descarga oficial' } 'psgallery' { 'Módulo PowerShell' } 'page' { 'Desde su web' } default { '—' } }
}

# ------------------------------------------------------------------ detección de lo instalado

function Get-CkWingetPath {
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $p = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path $p) { return $p }
    return $null
}

function Get-CkInstalledState {
    <# Devuelve un hashtable id -> texto de estado ('Instalada 1.2.3', 'Módulo 2.0'...) de lo instalado en este equipo.
       Usa «winget export» (una sola consulta para todos los paquetes), los módulos de PowerShell y las rutas del catálogo. #>
    param([Parameter(Mandatory)]$Catalog)
    $state = @{}
    $pkgs = @{}
    # «winget export» corre en paralelo mientras se revisan módulos, rutas y recetas/WSL (ahorra ~1,5 s por comprobación)
    $winget = Get-CkWingetPath; $wp = $null
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("cyberkit-export-{0}.json" -f [guid]::NewGuid().ToString('N'))
    if ($winget) {
        try { $wp = Start-Process -FilePath $winget -ArgumentList 'export', '-o', "`"$tmp`"", '--include-versions', '--accept-source-agreements', '--disable-interactivity' -WindowStyle Hidden -PassThru -RedirectStandardOutput "$tmp.out" -ErrorAction Stop }
        catch { $wp = $null }
    }
    $mods = @{}
    foreach ($base in @(
            (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules'),
            (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Modules'),
            (Join-Path $env:ProgramFiles 'PowerShell\Modules'),
            (Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules'))) {
        if (Test-Path $base) { foreach ($d in Get-ChildItem $base -Directory -ErrorAction SilentlyContinue) { $v = Get-ChildItem $d.FullName -Directory -ErrorAction SilentlyContinue | Sort-Object { try { [version]$_.Name } catch { [version]'0.0' } } -Descending | Select-Object -First 1; $mods[$d.Name] = $(if ($v) { $v.Name } else { '' }) } }
    }
    # Recetas, WSL y paquetes de Kali (si el módulo de recetas está cargado), mientras winget termina
    $rec = @{}
    if (Get-Command Get-CkRecipeState -ErrorAction SilentlyContinue) { try { $rec = Get-CkRecipeState -Catalog $Catalog } catch { } }
    if ($wp) {
        try {
            if (-not $wp.WaitForExit(120000)) { try { $wp.Kill() } catch { } }
            if (Test-Path $tmp) {
                $j = Get-Content $tmp -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($s in @($j.Sources)) { foreach ($p in @($s.Packages)) { $pkgs[[string]$p.PackageIdentifier] = [string]$p.Version } }
            }
        }
        catch { }
        finally { Remove-Item $tmp, "$tmp.out" -Force -ErrorAction SilentlyContinue }
    }
    foreach ($t in $Catalog.Tools) {
        $txt = $null
        if ($t.install) {
            switch ($t.install.type) {
                { $_ -in 'winget', 'msstore' } { if ($pkgs.ContainsKey([string]$t.install.id)) { $v = $pkgs[[string]$t.install.id]; $txt = ('Instalada ' + $v).Trim() } }
                'psgallery' { if ($mods.ContainsKey([string]$t.install.module)) { $txt = ('Módulo ' + $mods[[string]$t.install.module]).Trim() } }
            }
        }
        if (-not $txt -and $t.detect -and $t.detect.PSObject.Properties['path']) {
            foreach ($p in @($t.detect.path)) { if (Test-Path ([Environment]::ExpandEnvironmentVariables($p))) { $txt = 'Activada'; break } }
        }
        if ($txt) { $state[$t.id] = $txt }
    }
    foreach ($k in $rec.Keys) { $state[$k] = $rec[$k] }
    return $state
}

Export-ModuleMember -Function *-Ck*
