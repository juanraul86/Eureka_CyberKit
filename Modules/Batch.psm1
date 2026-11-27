# Batch.psm1 - Procesa una selección de herramientas en modo instalable o portable (lo usan la consola y la interfaz).

function Invoke-CkBatch {
    param(
        [Parameter(Mandatory)]$Catalog,
        [Parameter(Mandatory)][string[]]$Ids,
        [ValidateSet('Install', 'Portable')][string]$Mode = 'Install',
        [string]$Destination,
        [switch]$Simulate,
        [switch]$Temporary
    )
    $ids = @($Ids | Where-Object { $Catalog.ById.ContainsKey($_) } | Select-Object -Unique)
    # Carpeta del kit: destino del modo portable y, en modo instalable, de las herramientas que no tienen instalador
    if (-not $Destination) { $Destination = (Get-CkPrefs).Destination }
    $Destination = [IO.Path]::GetFullPath($Destination)
    Set-CkKitPath $Destination
    if ($Simulate -and -not (Test-Path $Destination)) { Write-CkLog "[simulación] se crearía la carpeta del kit $Destination" }
    $fallback = { param($t) (-not $t.install -or $t.install.type -eq 'page') -and $t.portable -and $t.portable.type -ne 'page' }
    if ($Mode -eq 'Install') {
        $ordered = Resolve-CkDependencies -Ids $ids -Catalog $Catalog
        $added = @($ordered | Where-Object { $ids -notcontains $_ })
        if ($added) { Write-CkLog ("Se añaden dependencias necesarias: {0}" -f (($added | ForEach-Object { $Catalog.ById[$_].name }) -join ', ')) }
        $ids = $ordered
        if (-not (Get-CkWingetPath) -and @($ids | Where-Object { $Catalog.ById[$_].install -and $Catalog.ById[$_].install.type -in 'winget', 'msstore' })) {
            Write-CkLog 'winget no está disponible en este equipo: instala «Instalador de aplicación» desde Microsoft Store. Las herramientas de winget se omitirán.' ERROR
        }
    }
    else {
        foreach ($id in $ids) {
            foreach ($d in @($Catalog.ById[$id].dependencies)) {
                if ($d -and $ids -notcontains $d) {
                    $dt = $Catalog.ById[$d]
                    Write-CkLog ("{0} necesita {1}: {2}" -f $Catalog.ById[$id].name, $dt.name, $(if ($dt.portable) { 'añádelo también al kit.' } else { 'instálalo en el equipo donde lo vayas a usar (modo instalable).' })) WARN
                }
            }
        }
    }
    $verb = if ($Mode -eq 'Install') { 'Instalación' } else { "Descarga portable en $Destination" }
    Write-CkLog ("{0}{1}: {2} herramienta(s)." -f $(if ($Simulate) { '[simulación] ' } else { '' }), $verb, @($ids).Count)
    $results = New-Object System.Collections.Generic.List[object]
    $n = 0
    $usedKit = $false
    # Sesión temporal: se anota lo que se instale ahora y no estuviera antes, para quitarlo al cerrar
    $pre = @{}; $preKit = @{}
    if ($Temporary -and $Mode -eq 'Install') {
        Write-CkLog 'Sesión temporal: lo que se instale ahora se eliminará al cerrar Eureka_CyberKit.'
        try { $pre = Get-CkInstalledState -Catalog $Catalog } catch { }
        $preKit = Get-CkPortableManifest $Destination
        $fixed = @($ids | Where-Object { (Test-CkTempPermanent $Catalog.ById[$_]) -and -not $pre.ContainsKey($_) })
        if ($fixed) { Write-CkLog ("No pueden ser temporales y quedarán instaladas: {0}" -f (($fixed | ForEach-Object { $Catalog.ById[$_].name }) -join ', ')) WARN }
    }
    # Carpeta del kit en una unidad que no existe (USB retirado, letra cambiada): mensaje claro en vez de un error interno
    if ($Mode -eq 'Portable' -and -not $Simulate) {
        $droot = try { [IO.Path]::GetPathRoot($Destination) } catch { '' }
        if (-not $droot -or -not (Test-Path -LiteralPath $droot -ErrorAction SilentlyContinue)) {
            $m = "La carpeta del kit ($Destination) no está disponible: la unidad $droot no existe o no está conectada. Conecta la memoria o elige otra carpeta."
            Write-CkLog $m ERROR
            foreach ($id in $ids) { $results.Add((New-CkResult $Catalog.ById[$id] 'Error' $m)) }
            return , $results.ToArray()
        }
    }    foreach ($id in $ids) {
        if (Test-CkCancel) { Write-CkLog 'Proceso cancelado.' WARN; break }
        $n++
        $t = $Catalog.ById[$id]
        Set-CkOverall ([int](100 * ($n - 1) / [Math]::Max(1, @($ids).Count))) ("{0} de {1}: {2}" -f $n, @($ids).Count, $t.name)
        # Se anota ANTES de instalar: si la instalación se corta (tiempo, cierre, fallo a medias) lo que deje se quita igualmente al cerrar
        $tempCand = $Temporary -and $Mode -eq 'Install' -and -not $Simulate -and (Test-CkTempEligible $t) -and -not $pre.ContainsKey($t.id) -and -not $preKit.ContainsKey($t.id)
        if ($tempCand) { Add-CkTempItem -Tool $t -Destination $Destination }
        try {
            if ($Mode -eq 'Install' -and (& $fallback $t)) {
                Write-CkLog "$($t.name) no tiene instalador: se descarga como portable en la carpeta del kit ($Destination)."
                $r = Save-CkPortable -Tool $t -Destination $Destination -Simulate:$Simulate
                $usedKit = $true
            }
            elseif ($Mode -eq 'Install') { $r = Install-CkTool -Tool $t -Simulate:$Simulate }
            else { $r = Save-CkPortable -Tool $t -Destination $Destination -Simulate:$Simulate }
        }
        catch { $r = New-CkResult $t 'Error' $_.Exception.Message; Write-CkLog "$($t.name): $($_.Exception.Message)" ERROR }
        if ($r.Status -eq 'Omitida') { Write-CkLog "$($t.name): $($r.Message)" WARN }
        if ($tempCand) {
            if ($r.Status -eq 'OK') { Write-CkLog "   $($t.name): temporal, se eliminará al cerrar." }
            else { Write-CkLog "   $($t.name): queda anotada como temporal por si dejó algo a medias; al cerrar se comprobará y se quitará." }
        }
        $results.Add($r)
    }
    if (($Mode -eq 'Portable' -or $usedKit) -and -not $Simulate -and (Test-Path $Destination)) {
        try { $f = New-CkPortableIndex -Destination $Destination -Catalog $Catalog; Write-CkLog "Índice del kit: $f" } catch { }
    }
    $ok = @($results | Where-Object Status -in 'OK', 'Simulada').Count
    $err = @($results | Where-Object Status -eq 'Error').Count
    $web = @($results | Where-Object Status -eq 'Web').Count
    $skip = @($results | Where-Object Status -eq 'Omitida').Count
    Write-CkLog ("Terminado: {0} correctas, {1} con error, {2} desde su web, {3} omitidas." -f $ok, $err, $web, $skip) $(if ($err) { 'WARN' } else { 'OK' })
    return , $results.ToArray()
}

Export-ModuleMember -Function Invoke-CkBatch
