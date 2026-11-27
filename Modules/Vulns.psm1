# Vulns.psm1 - Vulnerabilidades: CVE por versión (NVD), explotación activa (CISA KEV), probabilidad de explotación
# (FIRST EPSS), parches de Windows (KB) y enlaces a los repositorios de referencia (MITRE, NVD, OSV, MSRC...).
# Todo con caché local para no saturar los servicios públicos (NVD sin clave admite ~5 consultas cada 30 s).

$script:UA = 'Eureka_CyberKit (+https://github.com/juanraul86)'
$script:NvdLast = [DateTime]::MinValue

function Get-CkCacheFile([string]$Name) { Join-Path (Get-CkFolder Config) $Name }

function Read-CkJsonCache([string]$Name, [double]$MaxHours) {
    $f = Get-CkCacheFile $Name
    if ((Test-Path $f) -and ((Get-Date) - (Get-Item $f).LastWriteTime).TotalHours -lt $MaxHours) {
        try { return (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { }
    }
    return $null
}

function Write-CkJsonCache([string]$Name, $Object) {
    try { ($Object | ConvertTo-Json -Depth 6 -Compress) | Set-Content (Get-CkCacheFile $Name) -Encoding UTF8 } catch { }
}

function Invoke-CkJson([string]$Uri, [hashtable]$Headers = @{}, [int]$Timeout = 60) {
    <# Como Invoke-RestMethod, pero decodifica siempre en UTF-8 (PowerShell 5.1 usa ISO-8859-1 si el servidor no indica el juego de caracteres y rompe las tildes). #>
    if (-not $Headers.ContainsKey('User-Agent')) { $Headers['User-Agent'] = $script:UA }
    $r = Invoke-WebRequest -Uri $Uri -Headers $Headers -TimeoutSec $Timeout -UseBasicParsing
    $ms = $r.RawContentStream; $ms.Position = 0
    return ((New-Object IO.StreamReader($ms, [Text.Encoding]::UTF8)).ReadToEnd() | ConvertFrom-Json)
}

function Invoke-CkNvd([string]$Query) {
    <# Consulta a la API 2.0 de NVD respetando su límite sin clave (una petición cada 6,5 s). #>
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $wait = 6.5 - ([DateTime]::UtcNow - $script:NvdLast).TotalSeconds
    if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]($wait * 1000)) }
    $script:NvdLast = [DateTime]::UtcNow
    $h = @{ 'User-Agent' = $script:UA }
    if ($env:NVD_API_KEY) { $h['apiKey'] = $env:NVD_API_KEY }
    for ($try = 1; $try -le 3; $try++) {
        try { return Invoke-CkJson "https://services.nvd.nist.gov/rest/json/cves/2.0?$Query" $h 60 }
        catch { $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }; if ($code -in 403, 429, 503 -and $try -lt 3) { Start-Sleep -Seconds (15 * $try) } else { throw } }
    }
}

function Get-CkKev {
    <# Catálogo KEV de CISA (vulnerabilidades explotadas activamente), con caché de 24 h. #>
    $c = Read-CkJsonCache 'kev-cache.json' 24
    if ($c) { return $c }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $k = Invoke-RestMethod 'https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json' -TimeoutSec 90 -UseBasicParsing -UserAgent $script:UA
    $slim = [pscustomobject]@{ version = $k.catalogVersion; date = $k.dateReleased; vulnerabilities = @($k.vulnerabilities | ForEach-Object { [pscustomobject]@{ cveID = $_.cveID; vendor = $_.vendorProject; product = $_.product; name = $_.vulnerabilityName; added = $_.dateAdded; due = $_.dueDate; ransomware = $_.knownRansomwareCampaignUse } }) }
    Write-CkJsonCache 'kev-cache.json' $slim
    return $slim
}

function Get-CkEpss([string[]]$Cves) {
    <# Probabilidad de explotación en los próximos 30 días (FIRST EPSS), por lotes de 50. #>
    $res = @{}
    $Cves = @($Cves | Where-Object { $_ -match '^CVE-\d{4}-\d{4,}$' } | Select-Object -Unique)
    for ($i = 0; $i -lt $Cves.Count; $i += 50) {
        $batch = $Cves[$i..([Math]::Min($i + 49, $Cves.Count - 1))] -join ','
        try { $r = Invoke-CkJson "https://api.first.org/data/v1/epss?cve=$batch" @{} 30; foreach ($d in $r.data) { $res[$d.cve] = [double]$d.epss } } catch { }
    }
    return $res
}

function ConvertTo-CkCveRow($Item, $KevIds, $Epss) {
    $c = $Item.cve
    $m = @($c.metrics.cvssMetricV40) + @($c.metrics.cvssMetricV31) + @($c.metrics.cvssMetricV30) | Where-Object { $_ } | Select-Object -First 1
    $desc = (@($c.descriptions | Where-Object lang -eq 'es') + @($c.descriptions | Where-Object lang -eq 'en') | Select-Object -First 1).value
    [pscustomobject]@{
        Id = $c.id; Score = $(if ($m) { [double]$m.cvssData.baseScore } else { $null }); Severity = $(if ($m) { [string]$m.cvssData.baseSeverity } else { 'SIN PUNTUAR' })
        Published = ([string]$c.published).Substring(0, 10); Kev = [bool]($KevIds -and $KevIds.Contains($c.id)); Epss = $(if ($Epss -and $Epss.ContainsKey($c.id)) { $Epss[$c.id] } else { $null })
        Cwe = (@($c.weaknesses | ForEach-Object { $_.description } | ForEach-Object { $_.value }) | Where-Object { $_ -match '^CWE-' } | Select-Object -Unique) -join ', '
        Description = $desc
    }
}

function Get-CkCveDetail([string]$Cve) {
    <# Ficha de un CVE: NVD + KEV + EPSS. #>
    if ($Cve -notmatch '^CVE-\d{4}-\d{4,}$') { throw 'Formato de CVE no válido (ejemplo: CVE-2024-3094).' }
    $r = Invoke-CkNvd "cveId=$Cve"
    if (-not $r.vulnerabilities) { return $null }
    $kev = Get-CkKev
    $set = New-Object 'System.Collections.Generic.HashSet[string]'; foreach ($v in $kev.vulnerabilities) { [void]$set.Add($v.cveID) }
    $row = ConvertTo-CkCveRow $r.vulnerabilities[0] $set (Get-CkEpss @($Cve))
    $k = $kev.vulnerabilities | Where-Object cveID -eq $Cve | Select-Object -First 1
    $row | Add-Member KevInfo $(if ($k) { "Añadida al catálogo KEV el $($k.added); plazo de corrección para la Administración de EE. UU.: $($k.due); usada en ransomware: $($k.ransomware)" } else { '' })
    $row | Add-Member References (@($r.vulnerabilities[0].cve.references | Select-Object -First 8 | ForEach-Object url))
    return $row
}

function ConvertTo-CkNvdVersion([string]$Version) {
    <# 26.06.00.0 -> 26.06 ; v1.2.0 -> 1.2.0 ; «Instalada 4.6.10» -> 4.6.10 #>
    $v = ($Version -replace '^(Instalada|Portable|Módulo)\s+', '' -replace '^v\.?', '').Trim()
    $v = ($v -split '[\s\-+_]')[0]
    # Solo las versiones de 4 números al estilo de Windows (26.06.00.0) se recortan; 2.3.0 se deja igual
    $four = $v.Split('.').Count -ge 4
    while ($four -and $v -match '^(.+)\.0+$' -and ($v.Split('.').Count -gt 2)) { $v = $Matches[1] }
    return $v
}

function Get-CkCvesForVersion {
    <# CVE publicados que afectan a una versión concreta (coincidencia de CPE en NVD), con caché de 24 h. #>
    param([Parameter(Mandatory)][string]$Cpe, [Parameter(Mandatory)][string]$Version)
    $v = ConvertTo-CkNvdVersion $Version
    if (-not $v) { return @() }
    $key = "$Cpe`:$v"
    $all = Read-CkJsonCache 'nvd-versiones.json' 24
    $map = @{}; if ($all) { foreach ($p in $all.PSObject.Properties) { $map[$p.Name] = $p.Value } }
    if ($map.ContainsKey($key)) { return @($map[$key]) }
    $r = Invoke-CkNvd ("virtualMatchString=" + [uri]::EscapeDataString($key) + "&resultsPerPage=200")
    $kev = Get-CkKev
    $set = New-Object 'System.Collections.Generic.HashSet[string]'; foreach ($k in $kev.vulnerabilities) { [void]$set.Add($k.cveID) }
    $ids = @($r.vulnerabilities | ForEach-Object { $_.cve.id })
    $epss = Get-CkEpss $ids
    $rows = @($r.vulnerabilities | ForEach-Object { ConvertTo-CkCveRow $_ $set $epss } | Sort-Object { if ($_.Score) { -$_.Score } else { 0 } })
    $map[$key] = $rows
    Write-CkJsonCache 'nvd-versiones.json' ([pscustomobject]$map)
    return $rows
}

function Find-CkKevForTool {
    <# Entradas de KEV del producto de una herramienta (por su CPE o su nombre). #>
    param([Parameter(Mandatory)]$Tool, $Kev)
    if (-not $Kev) { $Kev = Get-CkKev }
    $names = @()
    if ($Tool.PSObject.Properties['vuln'] -and $Tool.vuln.kev) { $names += @($Tool.vuln.kev) }
    if (-not $names) { $names += ($Tool.name -replace '\s*\(.*\)$', '') }
    @($Kev.vulnerabilities | Where-Object { $p = $_.product; @($names | Where-Object { $p -like "$_*" -or $p -eq $_ }).Count })
}

function Test-CkSecurityText([string]$Text) {
    <# ¿Las notas de una versión hablan de seguridad? Devuelve el motivo o $null. #>
    if (-not $Text) { return $null }
    $m = [regex]::Matches($Text, 'CVE-\d{4}-\d{4,}')
    if ($m.Count) { return ('corrige {0} CVE ({1}{2})' -f $m.Count, (($m | Select-Object -First 3 | ForEach-Object Value) -join ', '), $(if ($m.Count -gt 3) { '…' } else { '' })) }
    $k = [regex]::Match($Text, '(?i)security (fix|issue|update|vulnerabilit\w*)|vulnerabilit\w+|seguridad|remote code execution|\bRCE\b|privilege escalation|wnpa-sec-\d+|use-after-free|buffer overflow')
    if ($k.Success) { return "las notas de la versión mencionan «$($k.Value)»" }
    return $null
}

function Get-CkInstalledKbs {
    try { return @(Get-HotFix -ErrorAction Stop | Where-Object HotFixID | Sort-Object { $_.InstalledOn } -Descending | ForEach-Object { [pscustomobject]@{ Id = $_.HotFixID; Date = $(if ($_.InstalledOn) { $_.InstalledOn.ToString('dd/MM/yyyy') } else { '' }); Type = $_.Description } }) }
    catch { return @() }
}

function Get-CkVulnLinks {
    <# Repositorios de referencia; si hay consulta (CVE, KB, CWE, producto) el enlace abre la búsqueda hecha. #>
    param([string]$Query = '')
    $q = $Query.Trim(); $e = [uri]::EscapeDataString($q)
    $isCve = $q -match '^CVE-\d{4}-\d{4,}$'; $isKb = $q -match '^(KB)?\d{6,8}$'; $isCwe = $q -match '^CWE-(\d+)$'
    $kb = if ($isKb) { 'KB' + ($q -replace '^KB', '') } else { '' }
    @(
        [pscustomobject]@{ Name = 'MITRE CVE'; Url = $(if ($isCve) { "https://www.cve.org/CVERecord?id=$q" } else { 'https://www.cve.org/' }) }
        [pscustomobject]@{ Name = 'NVD (NIST)'; Url = $(if ($isCve) { "https://nvd.nist.gov/vuln/detail/$q" } elseif ($q) { "https://nvd.nist.gov/vuln/search/results?form_type=Basic&results_type=overview&query=$e" } else { 'https://nvd.nist.gov/' }) }
        [pscustomobject]@{ Name = 'CISA KEV'; Url = $(if ($q) { "https://www.cisa.gov/known-exploited-vulnerabilities-catalog?search_api_fulltext=$e" } else { 'https://www.cisa.gov/known-exploited-vulnerabilities-catalog' }) }
        [pscustomobject]@{ Name = 'FIRST EPSS'; Url = 'https://www.first.org/epss/' }
        [pscustomobject]@{ Name = 'OSV'; Url = $(if ($q) { "https://osv.dev/list?q=$e" } else { 'https://osv.dev/' }) }
        [pscustomobject]@{ Name = 'GitHub Advisory'; Url = $(if ($q) { "https://github.com/advisories?query=$e" } else { 'https://github.com/advisories' }) }
        [pscustomobject]@{ Name = 'Exploit-DB'; Url = $(if ($isCve) { "https://www.exploit-db.com/search?cve=$($q.Substring(4))" } elseif ($q) { "https://www.exploit-db.com/search?q=$e" } else { 'https://www.exploit-db.com/' }) }
        [pscustomobject]@{ Name = 'MSRC (Microsoft)'; Url = $(if ($isCve) { "https://msrc.microsoft.com/update-guide/vulnerability/$q" } else { 'https://msrc.microsoft.com/update-guide' }) }
        [pscustomobject]@{ Name = 'Catálogo de Microsoft Update (KB)'; Url = $(if ($kb) { "https://www.catalog.update.microsoft.com/Search.aspx?q=$kb" } elseif ($q) { "https://www.catalog.update.microsoft.com/Search.aspx?q=$e" } else { 'https://www.catalog.update.microsoft.com/' }) }
        [pscustomobject]@{ Name = 'MITRE CWE'; Url = $(if ($isCwe) { "https://cwe.mitre.org/data/definitions/$($Matches[1]).html" } else { 'https://cwe.mitre.org/' }) }
        [pscustomobject]@{ Name = 'MITRE ATT&CK'; Url = 'https://attack.mitre.org/' }
        [pscustomobject]@{ Name = 'MITRE CAPEC'; Url = 'https://capec.mitre.org/' }
        [pscustomobject]@{ Name = 'INCIBE-CERT'; Url = 'https://www.incibe.es/incibe-cert/alerta-temprana/vulnerabilidades' }
        [pscustomobject]@{ Name = 'CCN-CERT'; Url = 'https://www.ccn-cert.cni.es/es/seguridad-al-dia/alertas-ccn-cert.html' }
    )
}

function Invoke-CkVulnScan {
    <# Revisa las versiones reales de lo instalado y del kit contra NVD (por CPE) y KEV. Devuelve filas por herramienta. #>
    param([Parameter(Mandatory)]$Catalog, [hashtable]$Installed = @{}, [string]$Destination)
    $kev = Get-CkKev
    $kit = if ($Destination -and (Test-Path $Destination)) { Get-CkPortableManifest $Destination } else { @{} }
    $targets = foreach ($t in $Catalog.Tools) {
        if (-not ($t.PSObject.Properties['vuln'] -and $t.vuln.cpe)) { continue }
        if ($Installed.ContainsKey($t.id) -and $Installed[$t.id] -match '\d') { [pscustomobject]@{ Tool = $t; Version = $Installed[$t.id]; Where = 'Instalada' } }
        if ($kit.ContainsKey($t.id) -and [string]$kit[$t.id].version -match '\d') { [pscustomobject]@{ Tool = $t; Version = [string]$kit[$t.id].version; Where = 'Kit portable' } }
    }
    $n = 0; $total = @($targets).Count
    foreach ($x in $targets) {
        $n++
        if (Test-CkCancel) { break }
        Set-CkOverall ([int](100 * $n / [Math]::Max(1, $total))) ("Revisando {0} de {1}: {2}" -f $n, $total, $x.Tool.name)
        Set-CkEta ([int](($total - $n) * 7))
        $v = ConvertTo-CkNvdVersion $x.Version
        try { $cves = @(Get-CkCvesForVersion -Cpe $x.Tool.vuln.cpe -Version $v); $err = '' } catch { $cves = @(); $err = $_.Exception.Message }
        $kevTool = @(Find-CkKevForTool -Tool $x.Tool -Kev $kev)
        $top = $cves | Select-Object -First 1
        [pscustomobject]@{
            Id = $x.Tool.id; Name = $x.Tool.name; Where = $x.Where; Version = $v; Count = $cves.Count
            Max = $(if ($top) { "$($top.Severity) $($top.Score)" } elseif ($err) { 'sin consultar' } else { '—' })
            InKev = @($cves | Where-Object Kev).Count; KevProduct = $kevTool.Count
            Top = (($cves | Select-Object -First 3 | ForEach-Object Id) -join ', ')
            Verdict = $(if ($err) { "No se pudo consultar NVD: $err" } elseif (@($cves | Where-Object Kev).Count) { 'ACTUALIZA YA: tiene vulnerabilidades explotadas activamente' } elseif ($cves.Count) { 'Actualiza: tiene vulnerabilidades publicadas' } else { 'Sin vulnerabilidades publicadas para esta versión' })
        }
    }
}

function Get-CkKaliUpdates {
    <# Paquetes de Kali con actualización pendiente (Kali corrige CVE publicando versiones nuevas). #>
    if ((Get-CkWslDistros) -notcontains 'kali-linux') { return $null }
    $r = Invoke-CkWslRaw @('-d', 'kali-linux', '-u', 'root', '--exec', 'bash', '-c', 'apt-get update -qq >/dev/null 2>&1; apt list --upgradable 2>/dev/null | grep -c upgradable') 300
    return [int](($r.Lines | Where-Object { $_ -match '^\d+$' } | Select-Object -Last 1))
}

Export-ModuleMember -Function Get-CkKev, Get-CkEpss, Get-CkCveDetail, ConvertTo-CkNvdVersion, Get-CkCvesForVersion, Find-CkKevForTool, Test-CkSecurityText, Get-CkInstalledKbs, Get-CkVulnLinks, Invoke-CkVulnScan, Get-CkKaliUpdates
