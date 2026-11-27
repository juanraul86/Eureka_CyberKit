# Verify.psm1 - Verificador de descargas: comprueba un archivo bajado (de GitHub, del fabricante o una versión nueva
# que el antivirus haya parado) antes de usarlo:
#   1. SHA-256 frente a la huella publicada (GitHub la publica por archivo) o a la que indique el usuario.
#   2. Firma digital (Authenticode) y firmante, frente al esperado en el catálogo.
#   3. Análisis con Microsoft Defender (MpCmdRun). Nunca se desactiva Defender ni se añaden exclusiones.
#   4. Detecciones previas de Defender sobre ese archivo (si lo puso en cuarentena).
#   5. Reputación: enlace a VirusTotal por huella (solo se envía la huella, nunca el archivo) y, con clave propia
#      (variable VT_API_KEY), el recuento de motores que lo detectan.

function Find-CkToolForFile {
    <# Herramienta del catálogo a la que pertenece un archivo (por el patrón de su archivo en GitHub o por su carpeta del kit). #>
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$Path)
    $name = Split-Path $Path -Leaf
    foreach ($t in $Catalog.Tools) {
        if ($t.portable -and $t.portable.type -eq 'github' -and $t.portable.PSObject.Properties['asset'] -and $name -match $t.portable.asset) { return $t }
    }
    foreach ($t in $Catalog.Tools) { if ($Path -match ('\\' + [regex]::Escape($t.id) + '\\')) { return $t } }
    return $null
}

function Get-CkPublishedSha256 {
    <# Huella publicada en GitHub para un archivo concreto de la última versión del repositorio de la herramienta. #>
    param([Parameter(Mandatory)]$Tool, [Parameter(Mandatory)][string]$FileName)
    if (-not ($Tool.portable -and $Tool.portable.type -eq 'github')) { return $null }
    $rel = Get-CkGithubRelease $Tool.portable.repo
    if (-not $rel) { return $null }
    $a = @($rel.assets | Where-Object { $_.name -eq $FileName }) | Select-Object -First 1
    if ($a -and $a.PSObject.Properties['digest'] -and $a.digest -match '^sha256:([0-9a-fA-F]{64})$') {
        return [pscustomobject]@{ Sha256 = $Matches[1].ToUpperInvariant(); Source = "GitHub $($Tool.portable.repo) $($rel.tag_name)" }
    }
    return $null
}

function Get-CkDefenderPath {
    foreach ($p in @("$env:ProgramFiles\Windows Defender\MpCmdRun.exe") + @(Get-ChildItem "$env:ProgramData\Microsoft\Windows Defender\Platform\*\MpCmdRun.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object FullName)) {
        if ($p -and (Test-Path $p)) { return $p }
    }
    return $null
}

function Invoke-CkDefenderScan {
    <# Analiza un archivo o carpeta con Defender. Devuelve Clean / Threat / Unavailable / Error y el texto. #>
    param([Parameter(Mandatory)][string]$Path)
    $mp = Get-CkDefenderPath
    if (-not $mp) { return [pscustomobject]@{ Result = 'Unavailable'; Text = 'Microsoft Defender no está disponible (otro antivirus lo sustituye).' } }
    $ErrorActionPreference = 'Continue'
    $out = @(& $mp -Scan -ScanType 3 -File $Path 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    $code = $LASTEXITCODE
    $res = switch ($code) { 0 { 'Clean' } 2 { 'Threat' } default { 'Error' } }
    return [pscustomobject]@{ Result = $res; Text = (($out | Select-Object -Last 4) -join ' · '); Code = $code }
}

function Get-CkDefenderDetections {
    <# Detecciones de Defender que mencionan el archivo (p. ej. si lo puso en cuarentena al descargarlo). #>
    param([Parameter(Mandatory)][string]$Path)
    $leaf = Split-Path $Path -Leaf
    try {
        $th = @{}; foreach ($x in @(Get-MpThreat -ErrorAction Stop)) { $th[[string]$x.ThreatID] = $x.ThreatName }
        return @(Get-MpThreatDetection -ErrorAction Stop | Where-Object { @($_.Resources) -match [regex]::Escape($leaf) } | ForEach-Object {
                [pscustomobject]@{ Time = $_.InitialDetectionTime; Threat = $th[[string]$_.ThreatID]; Status = $_.ThreatStatusID; Resource = (@($_.Resources) -join '; ') }
            })
    }
    catch { return @() }
}

function Get-CkVirusTotalReport {
    <# Con clave propia de VirusTotal (VT_API_KEY): recuento de motores por huella. Solo se envía la huella. #>
    param([Parameter(Mandatory)][string]$Sha256)
    if (-not $env:VT_API_KEY) { return $null }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $r = Invoke-RestMethod "https://www.virustotal.com/api/v3/files/$Sha256" -Headers @{ 'x-apikey' = $env:VT_API_KEY } -TimeoutSec 30 -UseBasicParsing
        $s = $r.data.attributes.last_analysis_stats
        return [pscustomobject]@{ Malicious = [int]$s.malicious; Suspicious = [int]$s.suspicious; Harmless = [int]$s.harmless; Undetected = [int]$s.undetected; Known = $true }
    }
    catch { $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }; if ($code -eq 404) { return [pscustomobject]@{ Known = $false } }; return $null }
}

function Test-CkDownload {
    <# Verifica un archivo descargado. Devuelve un objeto con cada comprobación (Check, Result OK/AVISO/FALLO/INFO, Detail)
       y el veredicto. -Expected: huella SHA-256 que indica el usuario (tiene prioridad sobre la de GitHub). #>
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$Path, [string]$Expected, [switch]$NoDefender, [switch]$Online)
    $checks = New-Object System.Collections.Generic.List[object]
    $add = { param($c, $r, $d) $checks.Add([pscustomobject]@{ Check = $c; Result = $r; Detail = $d }) }
    $tool = Find-CkToolForFile -Catalog $Catalog -Path $Path
    $sha = $null
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        & $add 'Archivo' 'FALLO' 'No existe o no se puede abrir. Si Defender lo ha puesto en cuarentena, mira abajo sus detecciones.'
    }
    else {
        try { $sha = Get-CkSha256 $Path; & $add 'SHA-256' 'INFO' $sha }
        catch { & $add 'Archivo' 'FALLO' "No se puede leer: $($_.Exception.Message) (un antivirus puede estar bloqueándolo)." }
    }
    if ($tool) { & $add 'Herramienta' 'INFO' "$($tool.name) ($($tool.id))" }
    # 1. Huella
    if ($sha) {
        $exp = $null; $src = ''
        if ($Expected) { $exp = ($Expected -replace '[^0-9a-fA-F]', '').ToUpperInvariant(); $src = 'indicada por ti' }
        elseif ($tool -and $Online) { try { $p = Get-CkPublishedSha256 -Tool $tool -FileName (Split-Path $Path -Leaf); if ($p) { $exp = $p.Sha256; $src = $p.Source } } catch { & $add 'Huella publicada' 'AVISO' "No se pudo consultar GitHub: $($_.Exception.Message)" } }
        if ($exp -and $exp.Length -ne 64) { & $add 'Huella esperada' 'FALLO' 'La huella indicada no es un SHA-256 válido (64 caracteres hexadecimales).' }
        elseif ($exp) { if ($exp -eq $sha) { & $add 'Huella' 'OK' "Coincide con la publicada ($src)." } else { & $add 'Huella' 'FALLO' "NO coincide con la publicada ($src): $exp. No lo ejecutes." } }
        else { & $add 'Huella' 'AVISO' 'No hay huella publicada con la que comparar: pégala desde la web oficial del fabricante si la publica.' }
    }
    # 2. Firma digital
    if ($sha -and $Path -match '\.(exe|dll|msi|msix|appx|ps1|psm1|sys|cab|cat)$') {
        try {
            $s = Get-AuthenticodeSignature -LiteralPath $Path
            $who = if ($s.SignerCertificate) { $s.SignerCertificate.Subject -replace '^CN="?([^",]+)"?.*', '$1' } else { '' }
            $want = if ($tool -and $tool.portable -and $tool.portable.PSObject.Properties['signer']) { $tool.portable.signer } else { $null }
            if ($s.Status -eq 'Valid' -and $want -and $who -notmatch $want) { & $add 'Firma digital' 'FALLO' "Firmada por «$who», pero se esperaba $want." }
            elseif ($s.Status -eq 'Valid') { & $add 'Firma digital' 'OK' "Válida · firmante: $who" }
            elseif ($s.Status -eq 'NotSigned') { & $add 'Firma digital' $(if ($want) { 'FALLO' } else { 'AVISO' }) $(if ($want) { "Sin firma, y el fabricante firma sus archivos ($want)." } else { 'Sin firma digital (muchas herramientas libres no firman: la huella es lo que cuenta).' }) }
            else { & $add 'Firma digital' 'FALLO' "Estado $($s.Status): $($s.StatusMessage)" }
        }
        catch { & $add 'Firma digital' 'AVISO' $_.Exception.Message }
    }
    # Con firma válida, la falta de huella publicada no es un aviso: la firma ya garantiza que el archivo no se ha alterado
    if (@($checks | Where-Object { $_.Check -eq 'Firma digital' -and $_.Result -eq 'OK' }).Count) { foreach ($c in @($checks | Where-Object { $_.Check -eq 'Huella' -and $_.Result -eq 'AVISO' })) { $c.Result = 'INFO'; $c.Detail = 'No hay huella publicada; la firma digital válida garantiza que el archivo no se ha alterado.' } }
    # 3. Defender
    if ($sha -and -not $NoDefender) {
        $d = Invoke-CkDefenderScan -Path $Path
        switch ($d.Result) {
            'Clean' { & $add 'Microsoft Defender' 'OK' 'Sin amenazas.' }
            'Threat' { & $add 'Microsoft Defender' 'FALLO' "Detecta una amenaza: $($d.Text). Defender actúa según tu configuración (no se desactiva ni se añaden exclusiones)." }
            'Unavailable' { & $add 'Microsoft Defender' 'INFO' $d.Text }
            default { & $add 'Microsoft Defender' 'AVISO' "No se pudo analizar (código $($d.Code)): $($d.Text)" }
        }
    }
    # 4. Detecciones previas
    $det = @(Get-CkDefenderDetections -Path $Path)
    foreach ($x in $det) { & $add 'Detección previa de Defender' 'AVISO' ("{0:dd/MM/yyyy HH:mm} · {1} · {2}" -f $x.Time, $x.Threat, $x.Resource) }
    # 5. Reputación
    if ($sha) {
        $vt = if ($Online) { Get-CkVirusTotalReport -Sha256 $sha } else { $null }
        if ($vt -and $vt.Known) { & $add 'VirusTotal' $(if ($vt.Malicious -ge 3) { 'FALLO' } elseif ($vt.Malicious -or $vt.Suspicious) { 'AVISO' } else { 'OK' }) ("{0} motores lo marcan como malicioso y {1} como sospechoso ({2} sin detección)." -f $vt.Malicious, $vt.Suspicious, ($vt.Harmless + $vt.Undetected)) }
        elseif ($vt -and -not $vt.Known) { & $add 'VirusTotal' 'INFO' 'VirusTotal no conoce esta huella (archivo nuevo o poco difundido).' }
        else { & $add 'VirusTotal' 'INFO' "Consulta por huella (no se sube el archivo): https://www.virustotal.com/gui/file/$sha" }
    }
    $fail = @($checks | Where-Object Result -eq 'FALLO').Count; $warn = @($checks | Where-Object Result -eq 'AVISO').Count
    $verdict = if ($fail) { 'NO LO USES: alguna comprobación ha fallado.' }
    elseif ($det -and -not $fail) { 'Defender lo detectó antes. Si la huella coincide con la publicada y confías en la herramienta, puede ser un falso positivo: envíalo a Microsoft para revisión. Eureka_CyberKit no añade exclusiones.' }
    elseif ($warn) { 'Sin fallos, con avisos: revísalos antes de usarlo.' }
    else { 'Verificado: huella, firma y análisis correctos.' }
    [pscustomobject]@{ Path = $Path; Sha256 = $sha; Tool = $(if ($tool) { $tool.id } else { '' }); Checks = $checks.ToArray(); Verdict = $verdict; Failures = $fail; Warnings = $warn }
}

Export-ModuleMember -Function Find-CkToolForFile, Get-CkPublishedSha256, Get-CkDefenderPath, Invoke-CkDefenderScan, Get-CkDefenderDetections, Get-CkVirusTotalReport, Test-CkDownload
