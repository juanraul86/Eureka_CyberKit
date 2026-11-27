# Portable.psm1 - Descarga de versiones portables a una carpeta (USB, máquina de análisis...) sin instalar nada.
# Cada herramienta queda en <destino>\<id>, y el inventario en <destino>\Eureka_CyberKit-portables.json.

$script:ManifestName = 'Eureka_CyberKit-portables.json'
$script:UserAgent = 'Eureka_CyberKit (+https://github.com/juanraul86)'

function Get-CkHttpHeaders {
    $h = @{ 'User-Agent' = $script:UserAgent; 'Accept' = 'application/vnd.github+json' }
    # Opcional: un token de GitHub sube el límite de 60 a 5.000 consultas por hora (no se guarda en ningún sitio)
    if ($env:GITHUB_TOKEN) { $h['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
    return $h
}

function Get-CkGithubRelease([string]$Repo) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try { return Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers (Get-CkHttpHeaders) -TimeoutSec 30 -UseBasicParsing }
    catch {
        $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
        if ($code -eq 403 -or $code -eq 429) { throw 'GitHub ha limitado las consultas (60 por hora sin cuenta). Espera un rato o define la variable GITHUB_TOKEN.' }
        if ($code -eq 404) { return $null }
        throw
    }
}

function Resolve-CkPortableSource {
    <# Averigua qué archivo descargar: URL, nombre, versión y huella SHA-256 publicada (si la hay). #>
    param([Parameter(Mandatory)]$Tool)
    $p = $Tool.portable
    switch ($p.type) {
        'github' {
            $rel = Get-CkGithubRelease $p.repo
            if (-not $rel) { throw "El repositorio $($p.repo) no tiene versiones publicadas." }
            $asset = @($rel.assets | Where-Object { $_.name -match $p.asset }) | Select-Object -First 1
            if (-not $asset) { throw "La versión $($rel.tag_name) de $($p.repo) no tiene ningún archivo que coincida con '$($p.asset)'." }
            $sha = if ($asset.PSObject.Properties['digest'] -and $asset.digest -match '^sha256:([0-9a-fA-F]{64})$') { $Matches[1].ToUpperInvariant() } else { $null }
            return [pscustomobject]@{ Url = $asset.browser_download_url; FileName = $asset.name; Version = $rel.tag_name; Sha256 = $sha; Size = [long]$asset.size; Page = $rel.html_url }
        }
        'githubsource' {
            $rel = Get-CkGithubRelease $p.repo
            if ($rel) { return [pscustomobject]@{ Url = $rel.zipball_url; FileName = (($p.repo -replace '/', '-') + '.zip'); Version = $rel.tag_name; Sha256 = $null; Size = 0; Page = $rel.html_url } }
            return [pscustomobject]@{ Url = "https://api.github.com/repos/$($p.repo)/zipball"; FileName = (($p.repo -replace '/', '-') + '.zip'); Version = 'rama principal'; Sha256 = $null; Size = 0; Page = "https://github.com/$($p.repo)" }
        }
        'url' { return [pscustomobject]@{ Url = $p.url; FileName = $p.file; Version = 'última'; Sha256 = $(if ($p.PSObject.Properties['sha256']) { $p.sha256 } else { $null }); Size = 0; Page = $Tool.homepage } }
        default { throw "Tipo de descarga portable no admitido aquí: $($p.type)" }
    }
}

function Save-CkDownload {
    <# Descarga $Url a $Path con progreso. Admite https y file:// (pruebas). #>
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Path, [long]$ExpectedSize = 0, [string]$Label = '')
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [Net.WebRequest]::Create($Url)
    if ($req -is [Net.HttpWebRequest]) {
        $req.UserAgent = $script:UserAgent
        $req.AllowAutoRedirect = $true
        $req.Timeout = 60000
        $req.ReadWriteTimeout = 120000
        if ($Url -match '^https://api\.github\.com/' -and $env:GITHUB_TOKEN) { $req.Headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
    }
    $resp = $req.GetResponse()
    try {
        if ($resp -is [Net.HttpWebResponse] -and $resp.ResponseUri.Scheme -ne 'https') { throw "La descarga se ha redirigido a una dirección no segura ($($resp.ResponseUri))." }
        $total = if ($resp.ContentLength -gt 0) { $resp.ContentLength } else { $ExpectedSize }
        $in = $resp.GetResponseStream()
        $out = [IO.File]::Create($Path)
        try {
            $buf = New-Object byte[] 262144
            $done = 0L; $last = [DateTime]::MinValue; $t0 = [DateTime]::UtcNow
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                if (Test-CkCancel) { throw 'Cancelado por el usuario.' }
                $out.Write($buf, 0, $n); $done += $n
                if (([DateTime]::UtcNow - $last).TotalMilliseconds -gt 300) {
                    $last = [DateTime]::UtcNow
                    $el = ([DateTime]::UtcNow - $t0).TotalSeconds
                    if ($total -gt 0) {
                        Set-CkProgress ([int](100 * $done / $total)) ('{0}: {1:N1} de {2:N1} MB' -f $Label, ($done / 1MB), ($total / 1MB))
                        # Cuenta atrás con la velocidad real (más unos segundos para extraer: ~60 MB/s)
                        if ($el -gt 0.8 -and $done -gt 0) { Set-CkEta ([int](($total - $done) / ($done / $el) + $total / 60MB + 1)) }
                    }
                    else { Set-CkProgress -1 ('{0}: {1:N1} MB' -f $Label, ($done / 1MB)) }
                }
            }
        }
        finally { $out.Dispose(); $in.Dispose() }
        Set-CkProgress 100 ''
        $el = ([DateTime]::UtcNow - $t0).TotalSeconds
        if ($done -gt 2MB -and $el -gt 0.5) { Save-CkPerf -SpeedBps ($done / $el) }
        return $done
    }
    finally { $resp.Close() }
}

function Get-Ck7zPath {
    foreach ($p in @((Join-Path $env:ProgramFiles '7-Zip\7z.exe'), (Join-Path ${env:ProgramFiles(x86)} '7-Zip\7z.exe'))) { if ($p -and (Test-Path $p)) { return $p } }
    return $null
}

function Expand-CkArchive {
    <# Extrae (o copia) el archivo descargado en $Target. Formatos: zip, 7z, tar.gz/tgz, gz de un solo archivo,
       y ejecutables/HTML/scripts sueltos. Después «aplana» una única carpeta raíz. #>
    param([Parameter(Mandatory)][string]$File, [Parameter(Mandatory)][string]$Target, [string]$Name)
    if (-not $Name) { $Name = Split-Path $File -Leaf }
    New-Item -ItemType Directory -Path $Target -Force | Out-Null
    $lower = $Name.ToLowerInvariant()
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if ($lower.EndsWith('.zip')) {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        # ExtractToDirectory rechaza entradas con rutas fuera de la carpeta de destino (zip slip)
        [IO.Compression.ZipFile]::ExtractToDirectory($File, $Target)
    }
    elseif ($lower -match '\.(7z|tar\.gz|tgz|tar\.xz|tar)$') {
        $sz = Get-Ck7zPath
        if ($sz -and $lower.EndsWith('.7z')) { & $sz x $File "-o$Target" -y 2>&1 | Out-Null; if ($LASTEXITCODE) { throw "7-Zip no pudo extraer $Name (código $LASTEXITCODE)." } }
        elseif (Test-Path $tar) { & $tar -xf $File -C $Target 2>&1 | Out-Null; if ($LASTEXITCODE) { throw "No se pudo extraer $Name con tar (código $LASTEXITCODE). Instala 7-Zip y vuelve a intentarlo." } }
        else { throw "Para extraer $Name hace falta 7-Zip o tar.exe (Windows 10 1803 o posterior)." }
    }
    elseif ($lower.EndsWith('.gz')) {
        $outName = $Name.Substring(0, $Name.Length - 3)
        $in = [IO.File]::OpenRead($File)
        try {
            $gz = New-Object IO.Compression.GZipStream $in, ([IO.Compression.CompressionMode]::Decompress)
            $out = [IO.File]::Create((Join-Path $Target $outName))
            try { $gz.CopyTo($out) } finally { $out.Dispose(); $gz.Dispose() }
        }
        finally { $in.Dispose() }
    }
    else { Copy-Item -LiteralPath $File -Destination (Join-Path $Target $Name) -Force }
    # Una sola carpeta raíz (p. ej. ghidra_12.2_PUBLIC\...) -> se sube su contenido un nivel
    $items = @(Get-ChildItem -LiteralPath $Target -Force)
    if ($items.Count -eq 1 -and $items[0].PSIsContainer) {
        $inner = $items[0].FullName
        $tmp = "$Target\.__flat_$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        Rename-Item -LiteralPath $inner -NewName (Split-Path $tmp -Leaf)
        foreach ($c in Get-ChildItem -LiteralPath $tmp -Force) { Move-Item -LiteralPath $c.FullName -Destination $Target }
        Remove-Item -LiteralPath $tmp -Recurse -Force
    }
}

function Remove-CkTree {
    <# Borra una carpeta aunque tenga rutas de más de 260 caracteres. #>
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return }
    Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $Path) { & (Join-Path $env:SystemRoot 'System32\cmd.exe') /d /c rd /s /q "\\?\$Path" 2>&1 | Out-Null }
}

function Move-CkTree {
    <# Mueve una carpeta (también entre unidades, p. ej. a un USB) con robocopy, que admite rutas largas. #>
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Target)
    $rc = Join-Path $env:SystemRoot 'System32\robocopy.exe'
    & $rc $Source $Target /E /MOVE /COPY:DT /DCOPY:T /R:1 /W:1 /NFL /NDL /NJH /NJS /NP 2>&1 | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "No se pudo copiar a $Target (robocopy $LASTEXITCODE). ¿Hay espacio y permiso de escritura?" }
    Remove-CkTree $Source
}

function Get-CkPortableManifest {
    param([Parameter(Mandatory)][string]$Destination)
    $list = @{}
    # Una unidad que no existe (USB retirado) no debe lanzar errores: simplemente no hay kit
    $root = try { [IO.Path]::GetPathRoot($Destination) } catch { '' }
    if (-not $root -or -not (Test-Path -LiteralPath $root -ErrorAction SilentlyContinue)) { return $list }
    $f = Join-Path $Destination $script:ManifestName
    if (Test-Path $f) {
        try {
            $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($t in @($j.tools)) { if ($t.id) { $list[$t.id] = $t } }
        }
        catch { }
    }
    return $list
}

function Save-CkPortableManifest {
    param([Parameter(Mandatory)][string]$Destination, [Parameter(Mandatory)][hashtable]$Entries)
    $obj = [ordered]@{ generator = "Eureka_CyberKit $(Get-CkVersion)"; updated = (Get-Date).ToString('s'); tools = @($Entries.Values | Sort-Object name) }
    $f = Join-Path $Destination $script:ManifestName
    ($obj | ConvertTo-Json -Depth 5) | Set-Content -Path $f -Encoding UTF8
}

function Get-CkSignature([string]$Path) {
    try {
        $s = Get-AuthenticodeSignature -LiteralPath $Path
        switch ($s.Status) {
            'Valid' { return ('Firmado: ' + ($s.SignerCertificate.Subject -replace '^CN=("?)([^,"]+).*$', '$2')) }
            'NotSigned' { return 'Sin firma' }
            default { return "Firma no válida ($($s.Status))" }
        }
    }
    catch { return 'Sin comprobar' }
}

function Save-CkPortable {
    <# Descarga la versión portable de una herramienta a <Destination>\<id>. Devuelve un objeto resultado. #>
    param([Parameter(Mandatory)]$Tool, [Parameter(Mandatory)][string]$Destination, [switch]$Simulate, [string]$LocalFile, [string]$LocalVersion)
    $p = $Tool.portable
    if (-not $p) {
        $why = if ($Tool.install) { 'No tiene versión portable: usa el modo instalable.' } else { 'No tiene versión portable.' }
        return New-CkResult $Tool 'Omitida' $why
    }
    if ($Tool.warning) { Write-CkLog "Aviso ($($Tool.name)): $($Tool.warning)" WARN }
    if ($p.type -eq 'page') {
        Write-CkLog "$($Tool.name): se descarga desde su web oficial -> $($p.url)" WARN
        return New-CkResult $Tool 'Web' 'Se descarga desde su web oficial.' $p.url
    }
    if (-not $Simulate -and -not (Test-Path $Destination)) { New-Item -ItemType Directory -Path $Destination -Force | Out-Null }
    $target = Join-Path $Destination $Tool.id

    if ($p.type -eq 'psgallery') {
        if ($p.module -notmatch '^[\w.-]+$') { return New-CkResult $Tool 'Error' 'Nombre de módulo no válido.' }
        if ($Simulate) { Write-CkLog "[simulación] Save-Module $($p.module) -Path $target"; return New-CkResult $Tool 'Simulada' "Save-Module $($p.module)" }
        Write-CkLog "Guardando el módulo $($p.module) de PowerShell Gallery en $target…"
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            # Sin el proveedor NuGet, Save-Module pregunta de forma interactiva (y falla en segundo plano)
            if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
                Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force -ErrorAction Stop | Out-Null
            }
            if (Test-Path $target) { Remove-CkTree $target }
            New-Item -ItemType Directory -Path $target -Force | Out-Null
            Save-Module -Name $p.module -Path $target -Repository PSGallery -Force -ErrorAction Stop
            $ver = (Get-ChildItem (Join-Path $target $p.module) -Directory -ErrorAction SilentlyContinue | Select-Object -First 1).Name
            $m = Get-CkPortableManifest $Destination
            $m[$Tool.id] = [pscustomobject]@{ id = $Tool.id; name = $Tool.name; version = $ver; date = (Get-Date).ToString('s'); source = "PowerShell Gallery: $($p.module)"; sha256 = ''; signature = ''; exe = ''; howto = "Import-Module .\$($Tool.id)\$($p.module)" }
            Save-CkPortableManifest $Destination $m
            Write-CkLog "$($Tool.name): módulo $ver guardado. Úsalo con Import-Module '$target\$($p.module)'" OK
            return New-CkResult $Tool 'OK' "módulo $ver"
        }
        catch { Write-CkLog "$($Tool.name): $($_.Exception.Message)" ERROR; return New-CkResult $Tool 'Error' $_.Exception.Message }
    }

    # Actualización ya descargada (pestaña Actualizaciones): se usa ese archivo en vez de descargar de nuevo
    if ($LocalFile) { $src = [pscustomobject]@{ Url = ([Uri](Resolve-Path -LiteralPath $LocalFile).Path).AbsoluteUri; FileName = (Split-Path $LocalFile -Leaf); Version = $LocalVersion; Sha256 = $null; Size = 0L; Page = $Tool.homepage } }
    else { try { $src = Resolve-CkPortableSource $Tool }
    catch { Write-CkLog "$($Tool.name): $($_.Exception.Message)" ERROR; return New-CkResult $Tool 'Error' $_.Exception.Message } }
    if ($Simulate) {
        Write-CkLog ("[simulación] {0} {1}: {2}{3}" -f $Tool.name, $src.Version, $src.Url, $(if ($src.Size) { ' ({0:N1} MB)' -f ($src.Size / 1MB) } else { '' }))
        return New-CkResult $Tool 'Simulada' "$($src.Version) $($src.FileName)"
    }

    # Descarga y extracción en una carpeta temporal de ruta corta: algunas herramientas (Ghidra, HardeningKitty)
    # traen rutas internas largas que superarían los 260 caracteres de Windows dentro de carpetas profundas.
    $work = Join-Path ([IO.Path]::GetTempPath()) ('ck' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        $file = Join-Path $work $src.FileName
        Write-CkLog "Descargando $($Tool.name) $($src.Version) ($($src.FileName))…"
        $bytes = Save-CkDownload -Url $src.Url -Path $file -ExpectedSize $src.Size -Label $Tool.name
        $hash = Get-CkSha256 $file
        if ($src.Sha256) {
            if ($hash -ne $src.Sha256) { throw "La huella SHA-256 no coincide con la publicada ($($src.Sha256)). El archivo se ha descartado." }
            Write-CkLog ('   {0:N1} MB · SHA-256 verificada con la publicada en GitHub' -f ($bytes / 1MB))
        }
        else { Write-CkLog ('   {0:N1} MB · SHA-256 {1}' -f ($bytes / 1MB), $hash) }
        $sig = if ($src.FileName -match '\.(exe|msi)$') { Get-CkSignature $file } else { '' }
        if ($sig) { Write-CkLog "   $sig" }

        $staging = Join-Path $work 'c'
        Expand-CkArchive -File $file -Target $staging -Name $src.FileName
        # Firmante exigido (descargas directas sin huella publicada): se comprueba ANTES de sustituir nada
        if ($p.PSObject.Properties['signer'] -and $p.signer) {
            $cand = if ($p.exe) { Get-ChildItem -LiteralPath $staging -Recurse -File -Filter $p.exe -ErrorAction SilentlyContinue | Select-Object -First 1 } else { Get-ChildItem -LiteralPath $staging -Recurse -File -Filter *.exe -ErrorAction SilentlyContinue | Select-Object -First 1 }
            if (-not $cand) { throw 'No se encuentra el ejecutable para comprobar su firma: se descarta la descarga.' }
            $as = Get-AuthenticodeSignature -LiteralPath $cand.FullName
            $who = if ($as.SignerCertificate) { $as.SignerCertificate.Subject -replace '^CN=("?)([^,"]+).*$', '$2' } else { '' }
            if ($as.Status -ne 'Valid' -or $who -notmatch $p.signer) { throw "La firma digital de $($cand.Name) no es la esperada ($($p.signer)): estado $($as.Status), firmante «$who». Se descarta la descarga." }
            Write-CkLog "   Firma exigida comprobada: $who"
        }
        # Sustitución de la versión anterior (solo cuando la nueva ya está descargada, extraída y verificada)
        $old = $null
        if (Test-Path $target) { $old = "$target.anterior-" + [guid]::NewGuid().ToString('N').Substring(0, 6); Rename-Item -LiteralPath $target -NewName (Split-Path $old -Leaf) }
        Move-CkTree -Source $staging -Target $target
        if ($old) { Remove-CkTree $old }

        $exeRel = ''
        if ($p.exe) {
            $found = Get-ChildItem -LiteralPath $target -Recurse -File -Filter $p.exe -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } | Select-Object -First 1
            if ($found) {
                $exeRel = $found.FullName.Substring($Destination.TrimEnd('\').Length + 1)
                if (-not $sig -and $found.Extension -eq '.exe') { $sig = Get-CkSignature $found.FullName }
            }
            else { Write-CkLog "   No se encuentra $($p.exe) dentro de la descarga; abre la carpeta para buscarlo." WARN }
        }
        $m = Get-CkPortableManifest $Destination
        $m[$Tool.id] = [pscustomobject]@{ id = $Tool.id; name = $Tool.name; version = $src.Version; date = (Get-Date).ToString('s'); source = $src.Url; sha256 = $hash; signature = $sig; exe = $exeRel; howto = '' }
        Save-CkPortableManifest $Destination $m
        Write-CkLog "$($Tool.name) $($src.Version) -> $target" OK
        return New-CkResult $Tool 'OK' "$($src.Version) en $target"
    }
    catch {
        $msg = $_.Exception.Message
        if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
        if ($msg -match 'virus|potentially unwanted|potencialmente no deseado|0x800700E1') { $msg = "Microsoft Defender ha bloqueado el archivo ($msg). Es habitual en herramientas ofensivas: úsalas en una máquina de laboratorio." }
        Write-CkLog "$($Tool.name): $msg" ERROR
        return New-CkResult $Tool 'Error' $msg
    }
    finally { Remove-CkTree $work }
}

function Remove-CkPortable {
    param([Parameter(Mandatory)][string]$Destination, [Parameter(Mandatory)][string]$Id)
    if ($Id -notmatch '^[a-z0-9][a-z0-9-]*$') { throw "Id no válido: $Id" }
    $target = Join-Path $Destination $Id
    Remove-CkTree $target
    $m = Get-CkPortableManifest $Destination
    if ($m.ContainsKey($Id)) { $m.Remove($Id); Save-CkPortableManifest $Destination $m }
}

function New-CkPortableIndex {
    <# Crea INDICE.html en el destino: lista del kit con enlaces relativos (sirve en un USB con cualquier letra). #>
    param([Parameter(Mandatory)][string]$Destination, [Parameter(Mandatory)]$Catalog)
    $m = Get-CkPortableManifest $Destination
    $enc = { param($s) [Net.WebUtility]::HtmlEncode([string]$s) }
    $rows = foreach ($e in ($m.Values | Sort-Object name)) {
        $t = $Catalog.ById[$e.id]
        $open = if ($e.exe) { '<a href="{0}">{1}</a>' -f (& $enc ($e.exe -replace '\\', '/')), (& $enc (Split-Path $e.exe -Leaf)) } else { '<a href="{0}/">carpeta</a>' -f (& $enc $e.id) }
        $web = if ($t) { '<a href="{0}">web</a>' -f (& $enc $t.homepage) } else { '' }
        '<tr><td><b>{0}</b><br><small>{1}</small></td><td>{2}</td><td>{3}</td><td>{4}</td><td>{5} · {6}</td></tr>' -f (& $enc $e.name), (& $enc $(if ($t) { $t.description } else { '' })), (& $enc $e.version), (& $enc ([string]$e.date).Substring(0, [Math]::Min(10, ([string]$e.date).Length))), (& $enc $e.signature), $open, $web
    }
    $html = @"
<!doctype html><html lang="es"><head><meta charset="utf-8"><title>Kit portable · Eureka_CyberKit</title>
<style>body{font-family:Segoe UI,sans-serif;margin:24px;color:#1f2937}h1{font-size:22px}table{border-collapse:collapse;width:100%}th,td{text-align:left;padding:8px;border-bottom:1px solid #e5e7eb;vertical-align:top}th{background:#f3f4f6}small{color:#6b7280}a{color:#0e7490}.n{color:#6b7280;font-size:13px}</style></head>
<body><h1>Kit portable de ciberseguridad</h1><p class="n">Generado por Eureka_CyberKit $(Get-CkVersion) el $((Get-Date).ToString('dd/MM/yyyy HH:mm')). $(@($m.Values).Count) herramientas. Úsalas solo en equipos propios o con autorización.</p>
<table><tr><th>Herramienta</th><th>Versión</th><th>Descargada</th><th>Firma</th><th>Abrir</th></tr>
$($rows -join "`n")
</table></body></html>
"@
    $f = Join-Path $Destination 'INDICE.html'
    Set-Content -Path $f -Value $html -Encoding UTF8
    return $f
}

Export-ModuleMember -Function Remove-CkTree, Move-CkTree, Get-CkGithubRelease, Resolve-CkPortableSource, Save-CkDownload, Expand-CkArchive, Get-CkPortableManifest, Save-CkPortableManifest, Get-CkSignature, Save-CkPortable, Remove-CkPortable, New-CkPortableIndex
