# Vm.psm1 - Máquinas virtuales de laboratorio (Kali Linux) con VirtualBox o Hyper-V.
#  - Imagen oficial de cdimage.kali.org verificada (SHA256SUMS firmado con la clave de Kali + SHA-256 del archivo).
#  - Se importa, se le quita la red hasta que el usuario cambie la contraseña por defecto (kali/kali), y se guarda una
#    instantánea «limpia» para volver a ella al terminar cada trabajo.
#  - Datos compartidos con Eureka_CyberKit: Evidencias (solo lectura dentro de la máquina) y Resultados (escritura);
#    lo que aparece en Resultados se lista con su SHA-256 y queda anotado en un registro de custodia.
#  - Solo se gestionan las máquinas creadas por Eureka_CyberKit (nombre «Eureka-…» y anotadas en Config\maquinas.json):
#    nunca se tocan otras máquinas del usuario.

$script:KaliVmBase = 'https://cdimage.kali.org/current/'
$script:VBox = Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'

function Get-CkVmRoot { $d = Join-Path (Get-CkDataRoot) 'Maquinas'; if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }; return $d }
function Get-CkVmListFile { Join-Path (Get-CkFolder Config) 'maquinas.json' }

function Get-CkVms {
    $f = Get-CkVmListFile
    if (-not (Test-Path $f)) { return @() }
    try { return @((Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json).vms | Where-Object { $_.Name }) } catch { return @() }
}
function Save-CkVms([object[]]$List) { ([pscustomobject]@{ vms = @($List) } | ConvertTo-Json -Depth 4) | Set-Content (Get-CkVmListFile) -Encoding UTF8 }
function Get-CkVmRecord([string]$Name) {
    $v = Get-CkVms | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if (-not $v -or $Name -notlike 'Eureka-*') { throw "La máquina '$Name' no la ha creado Eureka_CyberKit: no se toca." }
    # Defensa ante un maquinas.json manipulado: la carpeta debe estar dentro de la de máquinas de Eureka_CyberKit
    $root = [IO.Path]::GetFullPath((Get-CkVmRoot)).TrimEnd('\') + '\'
    if (-not $v.Folder -or -not ([IO.Path]::GetFullPath([string]$v.Folder) + '\').StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { throw "La carpeta registrada para '$Name' no está dentro de $root`: no se toca." }
    return $v
}

function Invoke-CkVBox {
    <# VBoxManage con la salida como texto; lanza error si falla. #>
    param([Parameter(Mandatory)][string[]]$Arguments, [switch]$Quiet)
    $ErrorActionPreference = 'Continue'
    $o = @(& $script:VBox @Arguments 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0 -and -not $Quiet) { throw "VirtualBox: $((@($o | Where-Object { $_ -match 'error' }) | Select-Object -First 2) -join ' ')" }
    return $o
}

function Get-CkVmBackends {
    <# Motores disponibles en este equipo, con lo que hace falta si no lo están. #>
    $vbs = try { [bool](Get-CimInstance Win32_ComputerSystem).HypervisorPresent } catch { $false }
    $vb = Test-Path $script:VBox
    $vbVer = if ($vb) { (Invoke-CkVBox @('--version') -Quiet | Select-Object -First 1) } else { '' }
    $hvFeat = try { (Get-CimInstance Win32_OptionalFeature -Filter "Name='Microsoft-Hyper-V-All'").InstallState -eq 1 } catch { $false }
    $hvSvc = [bool](Get-Service vmms -ErrorAction SilentlyContinue | Where-Object Status -eq 'Running')
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    @(
        [pscustomobject]@{ Id = 'virtualbox'; Name = 'VirtualBox'; Available = $vb
            Detail = $(if (-not $vb) { 'No está instalado (puedes instalarlo desde el catálogo o virtualbox.org).' } elseif ($vbs) { "Versión $vbVer. Windows tiene activa la virtualización de seguridad (Hyper-V/VBS): VirtualBox funciona sobre ella y va más lento." } else { "Versión $vbVer." })
            Note = 'Permite conectar memorias y adaptadores USB a la máquina (Wi-Fi en modo monitor) y carpetas compartidas.' }
        [pscustomobject]@{ Id = 'hyperv'; Name = 'Hyper-V'; Available = ($hvFeat -and $hvSvc)
            Detail = $(if (-not $hvFeat) { 'La característica Hyper-V no está activada (pide administrador y reinicio).' } elseif (-not $hvSvc) { 'Activada, pero falta reiniciar el equipo para que funcione.' } elseif (-not $admin) { 'Disponible. Para gestionar máquinas hace falta abrir Eureka_CyberKit como administrador (o pertenecer al grupo «Administradores de Hyper-V»).' } else { 'Disponible.' })
            Note = 'Aislamiento e instantáneas nativas de Windows; no permite pasar dispositivos USB a la máquina.' }
    )
}

function Get-CkKaliVmRelease {
    <# Imagen oficial de Kali para el motor elegido: nombre, versión, URL y SHA-256 del índice oficial. #>
    param([ValidateSet('virtualbox', 'hyperv')][string]$Backend)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $sums = (Invoke-WebRequest "$($script:KaliVmBase)SHA256SUMS" -UseBasicParsing -TimeoutSec 60).Content
    if ($sums -is [byte[]]) { $sums = [Text.Encoding]::UTF8.GetString($sums) }
    $m = [regex]::Match($sums, "(?m)^([0-9a-f]{64})\s+\*?(kali-linux-(\d{4}\.\d+[a-z]?)-$Backend-amd64\.7z)\s*$")
    if (-not $m.Success) { throw "No se encuentra la imagen de Kali para $Backend en el índice oficial." }
    [pscustomobject]@{ File = $m.Groups[2].Value; Version = $m.Groups[3].Value; Sha256 = $m.Groups[1].Value.ToUpperInvariant(); Url = "$($script:KaliVmBase)$($m.Groups[2].Value)" }
}

function Save-CkKaliVmImage {
    <# Descarga (reanudable) y verifica la imagen; la descomprime en Maquinas\imagenes\<versión>-<motor>. Devuelve la carpeta. #>
    param([ValidateSet('virtualbox', 'hyperv')][string]$Backend, [string]$LocalFile)
    $rel = Get-CkKaliVmRelease -Backend $Backend
    $img = Join-Path (Get-CkVmRoot) 'imagenes'; New-Item -ItemType Directory $img -Force | Out-Null
    $out = Join-Path $img "kali-$($rel.Version)-$Backend"
    if ((Test-Path (Join-Path $out 'verificada.txt')) -and (Get-ChildItem $out -Recurse -Include *.vbox, *.vhdx -ErrorAction SilentlyContinue)) { Write-CkLog "Imagen de Kali $($rel.Version) ($Backend) ya descargada y verificada."; return $out }
    Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue
    $file = if ($LocalFile) { $LocalFile } else { Join-Path $img $rel.File }
    # Versiones antiguas en caché: se borran para no acumular gigas
    Get-ChildItem $img -Filter 'kali-linux-*.7z' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $rel.File } | Remove-Item -Force -ErrorAction SilentlyContinue
    # Firma del índice: con GnuPG se comprueba que SHA256SUMS está firmado por la clave oficial de Kali
    $sig = try { Test-CkKaliSignature -Folder $img } catch { throw "La firma del índice oficial de Kali no es válida: $($_.Exception.Message)" }
    Write-CkLog $(if ($sig -eq 'OK') { 'Índice oficial de Kali firmado con su clave (GPG): correcto.' } else { 'GnuPG no está instalado: se verifica solo la huella SHA-256 publicada por Kali.' }) $(if ($sig -eq 'OK') { 'OK' } else { 'WARN' })
    if (-not (Test-Path $file) -or (Get-CkSha256 $file) -ne $rel.Sha256) {
        Write-CkLog "Descargando $($rel.File) (unos 3-4 GB, se puede reanudar)…"
        Save-CkLargeFile -Url $rel.Url -Path $file
    }
    $h = Get-CkSha256 $file
    if ($h -ne $rel.Sha256) { Remove-Item $file -Force -ErrorAction SilentlyContinue; throw "La huella de $($rel.File) no coincide con la publicada por Kali. Se ha borrado; vuelve a intentarlo." }
    Write-CkLog "SHA-256 de $($rel.File) correcta." OK
    Write-CkLog 'Descomprimiendo la imagen (puede tardar varios minutos)…'
    New-Item -ItemType Directory $out -Force | Out-Null
    $ErrorActionPreference = 'Continue'
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    & $tar -xf $file -C $out 2>&1 | Out-Null
    if (-not (Get-ChildItem $out -Recurse -Include *.vbox, *.vdi, *.vhdx -ErrorAction SilentlyContinue)) {
        $7z = Get-Ck7zPath
        if ($7z) { & $7z x $file "-o$out" -y | Out-Null }
    }
    if (-not (Get-ChildItem $out -Recurse -Include *.vbox, *.vdi, *.vhdx -ErrorAction SilentlyContinue)) { throw 'No se pudo descomprimir la imagen (.7z). Instala 7-Zip desde el catálogo y repite.' }
    "Kali $($rel.Version) · $Backend · SHA-256 $h · $(Get-Date -Format s)" | Set-Content (Join-Path $out 'verificada.txt') -Encoding UTF8
    # El .7z verificado se conserva como caché: la próxima máquina se crea sin volver a descargar 3-4 GB
    return $out
}

function New-CkVmFolders([string]$Name) {
    $b = Join-Path (Get-CkVmRoot) $Name
    foreach ($s in 'Evidencias', 'Resultados') { New-Item -ItemType Directory (Join-Path $b $s) -Force | Out-Null }
    return $b
}

function New-CkKaliVm {
    <# Crea la máquina a partir de la imagen verificada: red desconectada, carpetas compartidas e instantánea «limpia». #>
    param([ValidateSet('virtualbox', 'hyperv')][string]$Backend, [Parameter(Mandatory)][string]$ImageFolder, [string]$Name = 'Eureka-Kali', [int]$MemoryMB = 4096, [int]$Cpus = 2)
    if ($Name -notlike 'Eureka-*') { $Name = "Eureka-$Name" }
    if (Get-CkVms | Where-Object Name -eq $Name) { throw "Ya existe una máquina '$Name' creada por Eureka_CyberKit." }
    $base = New-CkVmFolders $Name
    $ev = Join-Path $base 'Evidencias'; $res = Join-Path $base 'Resultados'
    if ($Backend -eq 'virtualbox') {
        if (-not (Test-Path $script:VBox)) { throw 'VirtualBox no está instalado.' }
        if ((Invoke-CkVBox @('list', 'vms') -Quiet) -match "^`"$([regex]::Escape($Name))`"") { throw "VirtualBox ya tiene una máquina llamada '$Name'." }
        $vbox = Get-ChildItem $ImageFolder -Recurse -Filter *.vbox | Select-Object -First 1
        if (-not $vbox) { throw 'La imagen no contiene el archivo .vbox de VirtualBox.' }
        # Se mueve la máquina a su carpeta en Maquinas (la imagen descomprimida pasa a ser de esta máquina)
        $dst = Join-Path $base 'disco'; Move-Item $vbox.Directory.FullName $dst -Force
        $vf = Get-ChildItem $dst -Filter *.vbox | Select-Object -First 1
        Invoke-CkVBox @('registervm', $vf.FullName) | Out-Null
        $orig = ([xml](Get-Content $vf.FullName -Raw)).VirtualBox.Machine.name
        Invoke-CkVBox @('modifyvm', $orig, '--name', $Name) | Out-Null
        Invoke-CkVBox @('modifyvm', $Name, '--memory', "$MemoryMB", '--cpus', "$Cpus", '--cableconnected1', 'off') | Out-Null
        Invoke-CkVBox @('sharedfolder', 'add', $Name, '--name', 'evidencias', '--hostpath', $ev, '--readonly', '--automount') | Out-Null
        Invoke-CkVBox @('sharedfolder', 'add', $Name, '--name', 'resultados', '--hostpath', $res, '--automount') | Out-Null
        Invoke-CkVBox @('snapshot', $Name, 'take', 'limpia', '--description', 'Estado recién creado por Eureka_CyberKit') | Out-Null
    }
    else {
        if (-not (Get-Command New-VM -ErrorAction SilentlyContinue)) { throw 'Hyper-V no está disponible (activa la característica y reinicia).' }
        if (Get-VM -Name $Name -ErrorAction SilentlyContinue) { throw "Hyper-V ya tiene una máquina llamada '$Name'." }
        $vhd = Get-ChildItem $ImageFolder -Recurse -Filter *.vhdx | Select-Object -First 1
        if (-not $vhd) { throw 'La imagen no contiene el disco .vhdx de Hyper-V.' }
        $dst = Join-Path $base 'disco'; New-Item -ItemType Directory $dst -Force | Out-Null
        $disk = Join-Path $dst $vhd.Name; Move-Item $vhd.FullName $disk -Force
        $vm = New-VM -Name $Name -Generation 2 -MemoryStartupBytes ([int64]$MemoryMB * 1MB) -VHDPath $disk -Path $base -ErrorAction Stop
        Set-VMProcessor -VM $vm -Count $Cpus
        Set-VMMemory -VM $vm -DynamicMemoryEnabled $true -MinimumBytes 1GB -MaximumBytes ([int64]$MemoryMB * 1MB)
        # La imagen de Kali para Hyper-V no trae un cargador firmado para Secure Boot: con él activado, el firmware
        # la rechaza («The unsigned image's hash is not allowed (DB)», comprobado el 27/11/2026). Se desactiva solo
        # en esta máquina virtual (no afecta al equipo).
        Set-VMFirmware -VM $vm -EnableSecureBoot Off
        Set-VM -VM $vm -EnhancedSessionTransportType HvSocket -AutomaticCheckpointsEnabled $false
        Get-VMNetworkAdapter -VM $vm | Disconnect-VMNetworkAdapter
        Checkpoint-VM -VM $vm -SnapshotName 'limpia'
    }
    # La imagen descomprimida ya es el disco de esta máquina: se quita la carpeta para que la próxima se descomprima de nuevo
    Remove-Item $ImageFolder -Recurse -Force -ErrorAction SilentlyContinue
    $rec = [pscustomobject]@{ Name = $Name; Backend = $Backend; Image = 'kali'; Folder = $base; Created = (Get-Date).ToString('s'); Network = $false }
    Save-CkVms (@(Get-CkVms) + $rec)
    Add-CkVmCustody -Name $Name -Event 'creada' -Detail "Kali · $Backend · red desconectada hasta cambiar la contraseña por defecto"
    Write-CkLog "Máquina $Name creada ($Backend) con la red desconectada e instantánea «limpia»." OK
    return $rec
}

function Get-CkVmState {
    <# Estado e IP de una máquina de Eureka_CyberKit. #>
    param([Parameter(Mandatory)][string]$Name)
    $v = Get-CkVmRecord $Name
    if ($v.Backend -eq 'virtualbox') {
        $i = Invoke-CkVBox @('showvminfo', $Name, '--machinereadable') -Quiet
        $st = (($i | Where-Object { $_ -like 'VMState=*' }) -replace 'VMState="?([^"]*)"?', '$1')
        $ip = ((Invoke-CkVBox @('guestproperty', 'get', $Name, '/VirtualBox/GuestInfo/Net/0/V4/IP') -Quiet) -join '') -replace '^Value:\s*', ''
        $state = switch ($st) { 'running' { 'Encendida' } 'poweroff' { 'Apagada' } 'saved' { 'Guardada' } 'aborted' { 'Apagada (cierre brusco)' } default { $st } }
    }
    else {
        $vm = Get-VM -Name $Name -ErrorAction SilentlyContinue
        $state = if (-not $vm) { 'No existe' } else { switch ("$($vm.State)") { 'Running' { 'Encendida' } 'Off' { 'Apagada' } 'Saved' { 'Guardada' } default { "$($vm.State)" } } }
        $ip = if ($vm) { (@($vm.NetworkAdapters.IPAddresses | Where-Object { $_ -match '^\d+\.' }) -join ', ') } else { '' }
    }
    [pscustomobject]@{ Name = $Name; Backend = $v.Backend; State = $state; Ip = $(if ($ip -match '\d') { $ip } else { '—' }); Network = $(if ($v.Network) { 'Conectada' } else { 'Desconectada' }); Folder = $v.Folder }
}

function Start-CkVm([Parameter(Mandatory)][string]$Name) {
    $v = Get-CkVmRecord $Name
    if ($v.Backend -eq 'virtualbox') { Invoke-CkVBox @('startvm', $Name, '--type', 'gui') | Out-Null }
    else { Start-VM -Name $Name; Start-Process "$env:SystemRoot\System32\vmconnect.exe" -ArgumentList 'localhost', $Name }
    Add-CkVmCustody -Name $Name -Event 'arrancada'
}

function Stop-CkVm([Parameter(Mandatory)][string]$Name, [switch]$Force) {
    $v = Get-CkVmRecord $Name
    if ($v.Backend -eq 'virtualbox') { Invoke-CkVBox @('controlvm', $Name, $(if ($Force) { 'poweroff' } else { 'acpipowerbutton' })) -Quiet | Out-Null }
    else { if ($Force) { Stop-VM -Name $Name -TurnOff -Force } else { Stop-VM -Name $Name -Force } }
    Add-CkVmCustody -Name $Name -Event $(if ($Force) { 'apagada a la fuerza' } else { 'apagado pedido' })
}

function Restore-CkVmClean([Parameter(Mandatory)][string]$Name) {
    <# Vuelve a la instantánea «limpia». La máquina debe estar apagada. Los Resultados (en el equipo) se conservan. #>
    $v = Get-CkVmRecord $Name
    if ((Get-CkVmState $Name).State -eq 'Encendida') { throw 'Apaga la máquina antes de volver al estado limpio.' }
    if ($v.Backend -eq 'virtualbox') { Invoke-CkVBox @('snapshot', $Name, 'restore', 'limpia') | Out-Null }
    else { Restore-VMSnapshot -VMName $Name -Name 'limpia' -Confirm:$false }
    # Al volver a la instantánea la red queda como estaba al crearla: desconectada
    Save-CkVms @(Get-CkVms | ForEach-Object { if ($_.Name -eq $Name) { $_.Network = $false }; $_ })
    Add-CkVmCustody -Name $Name -Event 'vuelta a limpia' -Detail 'Se descarta todo lo hecho dentro de la máquina; los Resultados del equipo se conservan.'
}

function Enable-CkVmNetwork([Parameter(Mandatory)][string]$Name) {
    <# Conecta la red cuando el usuario confirma que ha cambiado la contraseña por defecto (kali/kali). #>
    $v = Get-CkVmRecord $Name
    if ($v.Backend -eq 'virtualbox') { Invoke-CkVBox @('controlvm', $Name, 'setlinkstate1', 'on') -Quiet | Out-Null; Invoke-CkVBox @('modifyvm', $Name, '--cableconnected1', 'on') -Quiet | Out-Null }
    else { Get-VMNetworkAdapter -VMName $Name | Connect-VMNetworkAdapter -SwitchName 'Default Switch' }
    Save-CkVms @(Get-CkVms | ForEach-Object { if ($_.Name -eq $Name) { $_.Network = $true }; $_ })
    Add-CkVmCustody -Name $Name -Event 'red conectada' -Detail 'El usuario confirma que ha cambiado la contraseña por defecto'
}

function Remove-CkVm([Parameter(Mandatory)][string]$Name) {
    <# Borra la máquina y su disco. Conserva Evidencias y Resultados en el equipo. #>
    $v = Get-CkVmRecord $Name
    if ($v.Backend -eq 'virtualbox') {
        Invoke-CkVBox @('controlvm', $Name, 'poweroff') -Quiet | Out-Null; Start-Sleep 2
        Invoke-CkVBox @('unregistervm', $Name, '--delete') | Out-Null
    }
    else { Stop-VM -Name $Name -TurnOff -Force -ErrorAction SilentlyContinue; Remove-VM -Name $Name -Force }
    Remove-Item (Join-Path $v.Folder 'disco') -Recurse -Force -ErrorAction SilentlyContinue
    Save-CkVms @(Get-CkVms | Where-Object Name -ne $Name)
    Add-CkVmCustody -Name $Name -Event 'borrada' -Detail 'Se conservan Evidencias y Resultados'
}

function Add-CkVmCustody {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Event, [string]$Detail, [string]$File, [string]$Sha256)
    $rec = @(Get-CkVms | Where-Object Name -eq $Name) | Select-Object -First 1
    $f = Join-Path $(if ($rec -and $rec.Folder) { $rec.Folder } else { Join-Path (Get-CkVmRoot) $Name }) 'custodia.csv'
    if (-not (Test-Path $f)) { New-Item -ItemType Directory (Split-Path $f) -Force | Out-Null; '"Fecha";"Evento";"Archivo";"SHA-256";"Detalle"' | Set-Content $f -Encoding UTF8 }
    ('"{0}";"{1}";"{2}";"{3}";"{4}"' -f (Get-Date).ToString('s'), $Event, $File, $Sha256, ($Detail -replace '"', "'")) | Add-Content $f -Encoding UTF8
}

function Get-CkVmResults {
    <# Archivos de Resultados con su SHA-256; los nuevos se anotan en el registro de custodia. #>
    param([Parameter(Mandatory)][string]$Name)
    $v = Get-CkVmRecord $Name
    $known = @{}
    $f = Join-Path $v.Folder 'custodia.csv'
    if (Test-Path $f) { foreach ($l in @(Import-Csv $f -Delimiter ';' -Encoding UTF8)) { if ($l.Archivo) { $known["$($l.Archivo)|$($l.'SHA-256')"] = $true } } }
    $root = Join-Path $v.Folder 'Resultados'
    foreach ($x in @(Get-ChildItem $root -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        $rel = $x.FullName.Substring($root.Length + 1)
        $h = Get-CkSha256 $x.FullName
        if (-not $known.ContainsKey("$rel|$h")) { Add-CkVmCustody -Name $Name -Event 'resultado nuevo' -File $rel -Sha256 $h }
        [pscustomobject]@{ File = $rel; Size = $x.Length; Modified = $x.LastWriteTime; Sha256 = $h }
    }
}

Export-ModuleMember -Function Get-CkVmRoot, Get-CkVms, Save-CkVms, Get-CkVmBackends, Get-CkKaliVmRelease, Save-CkKaliVmImage, New-CkKaliVm, Get-CkVmState, Start-CkVm, Stop-CkVm, Restore-CkVmClean, Enable-CkVmNetwork, Remove-CkVm, Get-CkVmResults, Add-CkVmCustody
