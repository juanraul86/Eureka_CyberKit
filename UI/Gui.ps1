# Gui.ps1 - Interfaz WPF de Eureka_CyberKit (modo claro/oscuro).
# Las instalaciones y descargas corren en otro runspace; un temporizador de la interfaz recoge el registro
# y el progreso cada 200 ms, así la ventana nunca se congela.

$script:Palettes = @{
    Light = @{
        Bg = '#F3F4F6'; Surface = '#FFFFFF'; SurfaceAlt = '#F9FAFB'; Border = '#E5E7EB'; BorderStrong = '#D1D5DB'
        Text = '#1F2937'; TextMuted = '#6B7280'; Accent = '#0E7490'; AccentText = '#FFFFFF'; Header = '#0E7490'
        HeaderSub = '#CDE7EE'; HeaderPill = '#0B5F75'; Danger = '#B42318'; DangerBorder = '#F4B4AE'; Hover = '#E3F1F4'
        Selection = '#D3EBF0'; Input = '#FFFFFF'; Grid = '#E5E7EB'; CodeBg = '#F3F4F6'; Nav = '#FFFFFF'
    }
    Dark  = @{
        Bg = '#0F1417'; Surface = '#182025'; SurfaceAlt = '#1D262C'; Border = '#2A353C'; BorderStrong = '#3A4851'
        Text = '#E4EAEC'; TextMuted = '#97A6AD'; Accent = '#22A3BF'; AccentText = '#FFFFFF'; Header = '#0D2A33'
        HeaderSub = '#9FC3CC'; HeaderPill = '#164452'; Danger = '#F97066'; DangerBorder = '#7A2E2A'; Hover = '#20323A'
        Selection = '#1C3B45'; Input = '#11181C'; Grid = '#2A353C'; CodeBg = '#11181C'; Nav = '#182025'
    }
}

$script:Ui = @{}
$script:G = @{ Profile = 'blue'; Session = @(); Theme = 'System'; Busy = $false; Job = $null; Jobs = (New-Object System.Collections.ArrayList); Queue = (New-Object System.Collections.ArrayList); StateJob = $null; Installed = @{}; Kit = @{}; Errors = @{} }

# ------------------------------------------------------------------ utilidades

function Get-CkBrush([string]$Hex) {
    $b = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString($Hex))
    $b.Freeze(); return $b
}

function Set-CkStatus([string]$Text) { $script:Ui.TxtStatus.Text = $Text }

function Show-CkMessage([string]$Text, [string]$Icon = 'Information') {
    [void][System.Windows.MessageBox]::Show($script:Ui.Window, (T $Text), 'Eureka_CyberKit', 'OK', $Icon)
}

function Confirm-Ck([string]$Text, [string]$Icon = 'Question') {
    return ([System.Windows.MessageBox]::Show($script:Ui.Window, (T $Text), 'Eureka_CyberKit', 'YesNo', $Icon) -eq 'Yes')
}

function Test-CkSystemDark {
    $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction SilentlyContinue).AppsUseLightTheme
    return ($v -eq 0)
}

function Set-CkTheme([string]$Mode = 'System') {
    $effective = $Mode
    if ($Mode -eq 'System') { $effective = $(if (Test-CkSystemDark) { 'Dark' } else { 'Light' }) }
    $pal = $script:Palettes[$effective]
    $res = [System.Windows.Application]::Current.Resources
    foreach ($k in $pal.Keys) {
        if ($res.Contains($k)) { $res.Remove($k) }
        $res.Add($k, (Get-CkBrush $pal[$k]))
    }
    $script:G.Theme = $Mode
    $script:Ui.BtnTheme.Content = @{ System = 'Tema: sistema'; Light = 'Tema: claro'; Dark = 'Tema: oscuro' }[$Mode]
    try {
        $h = (New-Object System.Windows.Interop.WindowInteropHelper $script:Ui.Window).Handle
        if ($h -ne [IntPtr]::Zero) { [CyberKit.Native]::DarkTitleBar($h, ($effective -eq 'Dark')) }
    }
    catch { }
}

function Open-CkUrl([string]$Url) {
    if ($Url -match '^https://') { Start-Process $Url } else { Set-CkStatus "Dirección no válida: $Url" }
}

function Get-CkDest {
    $d = $script:Ui.TxtDest.Text.Trim()
    if (-not $d) { $d = Get-CkFolder Kit; $script:Ui.TxtDest.Text = $d }
    return $d
}

function Select-CkFolder([string]$Initial) {
    Add-Type -AssemblyName System.Windows.Forms
    $f = New-Object System.Windows.Forms.FolderBrowserDialog
    $f.Description = T 'Carpeta donde se guardará el kit portable (puede ser un USB)'
    $f.ShowNewFolderButton = $true
    if ($Initial -and (Test-Path $Initial)) { $f.SelectedPath = $Initial }
    if ($f.ShowDialog() -eq 'OK') { return $f.SelectedPath }
    return $null
}

# ------------------------------------------------------------------ filas y filtros

function Initialize-CkRows {
    $script:Rows = New-Object 'System.Collections.ObjectModel.ObservableCollection[CyberKit.ToolRow]'
    $script:RowById = @{}
    foreach ($t in ($script:Cat.Tools | Sort-Object name)) {
        $r = New-Object CyberKit.ToolRow
        $r.Id = $t.id; $r.Name = $t.name; $r.Category = $t.category
        $r.InstallText = Get-CkInstallLabel $t
        $r.PortableText = Get-CkPortableLabel $t
        $r.Warn = $(if ($t.warning) { '⚠' } else { '' })
        $r.CanInstall = [bool]$t.install
        $r.CanPortable = [bool]$t.portable
        $r.Search = (@($t.name, $t.category, $t.description, $t.id) -join ' ')
        $script:Rows.Add($r)
        $script:RowById[$t.id] = $r
    }
    $script:View = [System.Windows.Data.CollectionViewSource]::GetDefaultView($script:Rows)
    $script:View.Filter = [Predicate[object]] { param($r) $r.Visible }
    $script:Ui.GridTools.ItemsSource = $script:View
    foreach ($r in $script:Rows) {
        $r.add_PropertyChanged({ param($s, $e) if ($e.PropertyName -eq 'Selected') { Update-CkCount } })
    }
}

function Get-CkProfileIds {
    if ($script:G.Profile -eq '*') { return @($script:Cat.Tools | ForEach-Object id) }
    return @((Get-CkProfile -Catalog $script:Cat -Id $script:G.Profile).tools)
}

function Update-CkFilter {
    $ids = @{}; foreach ($i in Get-CkProfileIds) { $ids[$i] = $true }
    $q = $script:Ui.TxtSearch.Text.Trim()
    $cat = if ($script:Ui.CmbCategory.SelectedItem) { [string]$script:Ui.CmbCategory.SelectedItem.Tag } else { '' }
    $flt = if ($script:Ui.CmbFilter.SelectedItem) { [string]$script:Ui.CmbFilter.SelectedItem.Tag } else { 'all' }
    foreach ($r in $script:Rows) {
        $ok = $ids.ContainsKey($r.Id)
        if ($ok -and $cat) { $ok = $r.Category -eq $cat }
        if ($ok -and $q) { $ok = $r.Search.IndexOf($q, [StringComparison]::CurrentCultureIgnoreCase) -ge 0 }
        if ($ok) {
            switch ($flt) {
                'install' { $ok = $r.CanInstall }
                'portable' { $ok = $r.CanPortable -and $script:Cat.ById[$r.Id].portable.type -ne 'page' }
                'missing' { $ok = -not $r.State }
                'warn' { $ok = [bool]$r.Warn }
            }
        }
        $r.Visible = $ok
    }
    $script:View.Refresh()
    Update-CkCount
}

function Update-CkCount {
    $sel = @($script:Rows | Where-Object Selected)
    $vis = @($script:Rows | Where-Object Visible).Count
    $other = @($sel | Where-Object { -not $_.Visible }).Count
    $script:Ui.TxtCount.Text = ('{0} visibles{1}' -f $vis, $(if ($other) { " · +$other en otros perfiles" } else { '' }))
    $script:Ui.BtnRun.Content = $(if ($script:Ui.RadPortable.IsChecked) { "Descargar {0} seleccionada(s)" } else { "Instalar {0} seleccionada(s)" }) -f $sel.Count
    $script:Ui.BtnRun.IsEnabled = ($sel.Count -gt 0)
}

function Show-CkProfile([string]$Id) {
    $script:G.Profile = $Id
    if ($Id -eq '*') {
        $script:Ui.TxtProfileName.Text = 'Todas las herramientas'
        $script:Ui.TxtProfileDesc.Text = "Catálogo completo: $(@($script:Cat.Tools).Count) herramientas de los seis perfiles."
        $script:Ui.TxtAdvice.Text = 'Usa el buscador y los filtros para encontrar una herramienta concreta. La estrella (★) indica las recomendadas cuando eliges un perfil.'
        $rec = @()
    }
    else {
        $p = Get-CkProfile -Catalog $script:Cat -Id $Id
        $script:Ui.TxtProfileName.Text = $p.name
        $script:Ui.TxtProfileDesc.Text = $p.description
        $script:Ui.TxtAdvice.Text = $p.advice
        $rec = @($p.recommended)
    }
    foreach ($r in $script:Rows) { $r.Star = $(if ($rec -contains $r.Id) { '★' } else { '' }) }
    $script:Ui.BtnSaveCustom.Visibility = $(if ($Id -eq 'custom') { 'Visible' } else { 'Collapsed' })
    $script:Ui.BtnRecommended.Visibility = $(if ($Id -eq 'custom') { 'Collapsed' } else { 'Visible' })
    # Categorías presentes en el perfil
    $ids = Get-CkProfileIds
    $cats = @($ids | ForEach-Object { $script:Cat.ById[$_].category } | Sort-Object -Unique)
    $script:Ui.CmbCategory.Items.Clear()
    [void]$script:Ui.CmbCategory.Items.Add((New-CkItem 'Todas las categorías' ''))
    foreach ($c in $cats) { [void]$script:Ui.CmbCategory.Items.Add((New-CkItem $c $c)) }
    $script:Ui.CmbCategory.SelectedIndex = 0
    Show-CkView 'tools'
    Update-CkFilter
}

function New-CkItem([string]$Text, $Tag) {
    $i = New-Object System.Windows.Controls.ComboBoxItem
    $i.Uid = $Text; $i.Content = T $Text; $i.Tag = $Tag   # Uid guarda el texto original para cambiar de idioma
    return $i
}

function Show-CkToolsNav {
    <# Vuelve a la vista de herramientas del perfil actual (para ver el registro de un proceso lanzado desde el kit). #>
    if ($script:G.Profile -eq '*') { $script:Ui.NavAll.IsChecked = $true } else { Select-CkNavProfile $script:G.Profile }
    Show-CkView 'tools'
}

function Update-CkSessionNav {
    <# Como una sesión: el menú muestra solo los perfiles activos («MI SESIÓN»); se cambian con «Cambiar de perfil…». #>
    $u = $script:Ui
    $u.NavSession.Children.Clear(); $script:NavButtons = @{}
    foreach ($id in $script:G.Session) {
        $p = Get-CkProfile -Catalog $script:Cat -Id $id
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $u.Window.FindResource('NavItem')
        $tb = New-Object System.Windows.Controls.TextBlock; $tb.Text = T $p.name; $tb.TextWrapping = 'Wrap'; $rb.Content = $tb; $rb.Tag = $p.id; $rb.ToolTip = T $p.description
        $rb.Add_Checked({ param($s) Show-CkProfile ([string]$s.Tag) })
        [void]$u.NavSession.Children.Add($rb)
        $script:NavButtons[$p.id] = $rb
    }
}

function Select-CkNavProfile([string]$Id) {
    if (@($script:G.Session) -notcontains $Id) { $script:G.Session = @($script:G.Session) + $Id; Update-CkSessionNav }
    $script:G.Profile = $Id
    if ($script:NavButtons[$Id].IsChecked) { Show-CkProfile $Id } else { $script:NavButtons[$Id].IsChecked = $true }
}

function Show-CkView([string]$Name) {
    $script:Ui.ViewTools.Visibility = $(if ($Name -eq 'tools') { 'Visible' } else { 'Collapsed' })
    $script:Ui.ViewKit.Visibility = $(if ($Name -eq 'kit') { 'Visible' } else { 'Collapsed' })
    $script:Ui.ViewHelp.Visibility = $(if ($Name -eq 'help') { 'Visible' } else { 'Collapsed' })
    $script:Ui.ViewWelcome.Visibility = $(if ($Name -eq 'welcome') { 'Visible' } else { 'Collapsed' })
    $script:Ui.ViewUpdates.Visibility = $(if ($Name -eq 'updates') { 'Visible' } else { 'Collapsed' })
    $script:Ui.ViewVulns.Visibility = $(if ($Name -eq 'vulns') { 'Visible' } else { 'Collapsed' })
    $script:Ui.ViewVerify.Visibility = $(if ($Name -eq 'verify') { 'Visible' } else { 'Collapsed' })
    $script:Ui.ViewVms.Visibility = $(if ($Name -eq 'vms') { 'Visible' } else { 'Collapsed' })
    if ($Name -eq 'vms') { Update-CkVmView }
    if ($Name -eq 'kit') { Update-CkKit }
    if ($Name -eq 'updates') { Update-CkUpdView }
    if ($Name -eq 'vulns') { Show-CkVulnView }
}

# ------------------------------------------------------------------ detalle

function Update-CkDetail {
    $r = $script:Ui.GridTools.SelectedItem
    $u = $script:Ui
    if (-not $r) {
        $u.TxtDetName.Text = 'Selecciona una herramienta'
        foreach ($n in 'TxtDetMeta', 'TxtDetDesc', 'TxtDetWarn', 'TxtDetInstall', 'TxtDetPortable', 'TxtDetReq', 'TxtDetNotes') { $u[$n].Text = '' }
        $u.TxtDetDesc.Text = 'Haz clic en una fila para ver qué hace, cómo se instala o descarga, sus requisitos y avisos.'
        foreach ($n in 'BrdDetWarn', 'LblDetReq', 'LblDetNotes', 'LblDetInstall', 'LblDetPortable') { $u[$n].Visibility = 'Collapsed' }
        foreach ($b in 'BtnDetWeb', 'BtnDetOpen', 'BtnDetInstall', 'BtnDetPortable', 'BtnDetUninstall') { $u[$b].IsEnabled = $false }
        $u.BtnDetError.Visibility = 'Collapsed'
        return
    }
    $t = $script:Cat.ById[$r.Id]
    $u.LblDetInstall.Visibility = 'Visible'; $u.LblDetPortable.Visibility = 'Visible'
    $u.TxtDetName.Text = $t.name
    $u.TxtDetMeta.Text = "$($t.category) · $($t.license)"
    $u.TxtDetDesc.Text = $t.description
    $u.BrdDetWarn.Visibility = $(if ($t.warning) { 'Visible' } else { 'Collapsed' })
    $u.TxtDetWarn.Text = $(if ($t.warning) { "⚠ $($t.warning)" } else { '' })
    $u.TxtDetInstall.Text = $(if (-not $t.install) { 'No tiene instalador.' } else {
            switch ($t.install.type) {
                'winget' { "winget install --id $($t.install.id)" } 'msstore' { "Microsoft Store ($($t.install.id)) mediante winget" }
                'psgallery' { "Install-Module $($t.install.module) -Scope CurrentUser" } 'feature' { "Característica de Windows: $($t.install.name) (pide administrador)" }
                'page' { "Se descarga desde su web: $($t.install.url)" }
                'wslcore' { 'wsl --install --no-distribution (pide administrador; puede pedir reiniciar)' }
                'wsldistro' { "wsl --install -d $($t.install.distro) y preparación con apt (sin que tengas que hacer nada)" }
                'wslapt' { "Dentro de Kali (WSL), como root: apt-get install de $(@($t.install.packages).Count) paquetes:`n" + (@($t.install.packages) -join ', ') }
                'recipe' { 'Configuración automática: Eureka_CyberKit lo hace por ti al pulsar Instalar.' }
            } })
    $u.TxtDetPortable.Text = $(if (-not $t.portable) { 'No tiene versión portable.' } else {
            switch ($t.portable.type) {
                'github' { "Última versión publicada en github.com/$($t.portable.repo) (se verifica la SHA-256 si GitHub la publica)" }
                'githubsource' { "Código fuente de la última versión de github.com/$($t.portable.repo)" }
                'url' { "Descarga oficial: $($t.portable.url)" }
                'psgallery' { "Save-Module $($t.portable.module) a la carpeta del kit" }
                'page' { "Se descarga desde su web: $($t.portable.url)" }
            } })
    $u.TxtDetReq.Text = [string]$t.requires
    $u.LblDetReq.Visibility = $(if ($t.requires) { 'Visible' } else { 'Collapsed' })
    $deps = @($t.dependencies | Where-Object { $_ } | ForEach-Object { $script:Cat.ById[$_].name })
    $notes = @($t.notes, $(if ($deps) { 'Depende de: ' + ($deps -join ', ') + ' (se añade sola al instalar).' })) | Where-Object { $_ }
    $u.TxtDetNotes.Text = ($notes -join "`n")
    $u.LblDetNotes.Visibility = $(if ($notes) { 'Visible' } else { 'Collapsed' })
    $u.BtnDetWeb.IsEnabled = $true
    $u.BtnDetError.Visibility = $(if ($script:G.Errors.ContainsKey($t.id)) { 'Visible' } else { 'Collapsed' })
    $isRecipe = $t.install -and $t.install.type -in 'recipe', 'wsldistro', 'wslapt'
    $u.BtnDetOpen.IsEnabled = $script:G.Kit.ContainsKey($t.id) -or ($isRecipe -and $script:G.Installed.ContainsKey($t.id))
    $u.BtnDetInstall.Content = $(if ($t.install -and $t.install.type -eq 'recipe' -and $t.install.recipe -eq 'security-check') { 'Revisar ahora' } else { 'Instalar' })
    $u.BtnDetInstall.IsEnabled = [bool]$t.install
    $u.BtnDetPortable.IsEnabled = [bool]$t.portable
    $u.BtnDetUninstall.IsEnabled = $script:G.Installed.ContainsKey($t.id) -and $t.install -and ($t.install.type -in 'winget', 'msstore', 'psgallery', 'wslapt', 'wsldistro' -or ($t.install.type -eq 'recipe' -and $t.install.recipe -in 'sysmon-config', 'sandbox-lab', 'firefox-osint'))
}

# ------------------------------------------------------------------ estado (instalado / en el kit)

function Update-CkStateColumn {
    foreach ($r in $script:Rows) {
        $parts = @()
        if ($script:G.Installed.ContainsKey($r.Id)) { $parts += $script:G.Installed[$r.Id] }
        if ($script:G.Kit.ContainsKey($r.Id)) { $v = [string]$script:G.Kit[$r.Id].version; $parts += ('Portable ' + $v).Trim() }
        if ($script:G.TempIds -and $script:G.TempIds.ContainsKey($r.Id)) { $parts += 'temporal' }
        $upd = Get-CkUpdLabel $r.Id
        $r.State = $(if ($upd) { $upd } else { $parts -join ' · ' })
    }
    if ($script:Ui.CmbFilter.SelectedItem -and $script:Ui.CmbFilter.SelectedItem.Tag -eq 'missing') { Update-CkFilter }
}

function Update-CkKitState {
    try { $script:G.Kit = Get-CkPortableManifest -Destination (Get-CkDest) } catch { $script:G.Kit = @{} }
    Update-CkStateColumn
}

function Start-CkStateScan {
    if ($script:G.StateJob) { return }
    # Mientras tanto se muestra lo último que se comprobó (se sustituye en cuanto termina la comprobación real)
    if (-not $script:G.Installed.Count) {
        try {
            $c = Get-Content (Join-Path (Get-CkFolder Config) 'estado-instalado.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
            foreach ($p in $c.PSObject.Properties) { $script:G.Installed[$p.Name] = [string]$p.Value }
            if ($script:G.Installed.Count) { Update-CkStateColumn }
        } catch { }
    }
    Set-CkStatus 'Comprobando qué herramientas están instaladas (winget)…'
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
            param($root)
            foreach ($m in 'Core', 'Catalog', 'Install', 'Portable', 'Recipes') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
            Get-CkInstalledState -Catalog (Get-CkCatalog)
        }).AddArgument($script:Root)
    $script:G.StateJob = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

# ------------------------------------------------------------------ trabajos en segundo plano

function Start-CkWorker {
    <# Kind: batch (instalar/descargar), update (actualizar lo instalado), uninstall. #>
    param([string]$Kind, [string[]]$Ids = @(), [string]$Mode = 'Install', [string]$Destination = '', [bool]$Simulate = $false, [bool]$Temporary = $false, [switch]$FromQueue)
    # Tareas en paralelo: descargas al kit, análisis y simulaciones corren a la vez (hasta 3). Lo que ejecuta
    # instaladores (Windows solo admite un MSI a la vez) espera en cola y arranca solo al terminar el anterior.
    $req = @{ Kind = $Kind; Ids = $Ids; Mode = $Mode; Destination = $Destination; Simulate = $Simulate; Temporary = $Temporary }
    $lane = Get-CkJobLane $Kind $Mode $Simulate
    $busyLane = @($script:G.Jobs | Where-Object { $_.Lane -eq 'install' }).Count -gt 0 -or ($script:U.Job -and -not $Simulate -and $lane -eq 'install')
    if (($lane -eq 'install' -and $busyLane) -or $script:G.Jobs.Count -ge 3) {
        [void]$script:G.Queue.Add($req)
        Set-CkStatus ("En cola ({0}): empezará sola en cuanto termine {1}. Puedes seguir trabajando." -f (Get-CkJobLabel $req), $(if ($lane -eq 'install') { 'la instalación en curso' } else { 'alguna de las tareas en marcha' }))
        Update-CkJobsInfo
        return
    }
    $sync = [hashtable]::Synchronized(@{ Log = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'; Percent = 0; Text = ''; Overall = 0; Item = ''; Cancel = $false })
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
            param($root, $sync, $kind, $ids, $mode, $dest, $simulate, $installed, $temporary)
            $ErrorActionPreference = 'Continue'
            foreach ($m in 'Core', 'Catalog', 'Install', 'Portable', 'Recipes', 'Vulns', 'Updates', 'Session', 'Batch') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
            Set-CkLogQueue -Queue $sync.Log -Progress $sync
            $cat = Get-CkCatalog
            try {
                switch ($kind) {
                    'batch' { Invoke-CkBatch -Catalog $cat -Ids $ids -Mode $mode -Destination $dest -Simulate:$simulate -Temporary:$temporary | ForEach-Object { $_ } }
                    'cleanup' { Invoke-CkTempCleanup -Catalog $cat -Simulate:$simulate | ForEach-Object { $_ } }
                    'update' { Update-CkInstalled -Catalog $cat -State $installed -Simulate:$simulate; Write-CkLog 'Actualización terminada.' OK }
                    'uninstall' { foreach ($i in $ids) { Uninstall-CkTool -Tool $cat.ById[$i] -Simulate:$simulate -Interactive } }   # lo ha pedido el usuario con el botón
                    'updinstall' {
                        Set-CkKitPath $dest
                        $n = 0
                        foreach ($key in $ids) {
                            if (Test-CkCancel) { break }
                            $n++; Set-CkOverall ([int](100 * ($n - 1) / [Math]::Max(1, $ids.Count))) ''
                            $it = Get-CkPendingUpdates | Where-Object { "$($_.Id)|$($_.Kind)" -eq $key } | Select-Object -First 1
                            if (-not $it) { continue }
                            if ($simulate) { Write-CkLog "[simulación] Se instalaría $($it.Name) $($it.From) → $($it.To)"; New-CkResult $cat.ById[$it.Id] 'Simulada' ''; continue }
                            $r = Install-CkUpdateDownloaded -Catalog $cat -Item $it
                            if ($r.Status -eq 'OK') { Remove-CkPendingUpdate $it } else { $it.Status = 'Error'; $it.Detail = $r.Detail; Set-CkPendingUpdate $it }
                            $r
                        }
                    }
                    'vmcreate' {
                        foreach ($m in 'Usb', 'Vm') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
                        $img = Save-CkKaliVmImage -Backend $ids[0]
                        $vm = New-CkKaliVm -Backend $ids[0] -ImageFolder $img
                        Start-CkVm $vm.Name
                        Write-CkLog "$($vm.Name) arrancada. Usuario y contraseña iniciales: kali / kali. Cámbiala con «passwd» y pulsa «Ya cambié la contraseña: conectar red»." OK
                    }
                    'verify' { Import-Module (Join-Path $root 'Modules\Verify.psm1') -Force -DisableNameChecking; Test-CkDownload -Catalog $cat -Path $ids[0] -Expected $(if ($ids.Count -gt 1) { $ids[1] } else { '' }) -Online }
                    'vulnscan' {
                        Invoke-CkVulnScan -Catalog $cat -Installed $installed -Destination $dest | ForEach-Object { $_ }
                        $k = try { Get-CkKaliUpdates } catch { $null }
                        [pscustomobject]@{ KaliPending = $k }
                    }
                }
            }
            catch { Write-CkLog $_.Exception.Message ERROR }
        })
    foreach ($a in @($script:Root, $sync, $Kind, [string[]]$Ids, $Mode, $Destination, $Simulate, $script:G.Installed, $Temporary)) { [void]$ps.AddArgument($a) }
    $job = @{ PS = $ps; Handle = $ps.BeginInvoke(); Sync = $sync; Kind = $Kind; Mode = $Mode; Simulate = $Simulate; Lane = $lane; Label = (Get-CkJobLabel $req) }
    [void]$script:G.Jobs.Add($job); $script:G.Job = $job
    Set-CkBusy $true
}

function Get-CkJobLane([string]$Kind, [string]$Mode, [bool]$Simulate) {
    if ($Simulate) { return 'free' }
    if ($Kind -in 'vulnscan', 'verify', 'vmcreate' -or ($Kind -eq 'batch' -and $Mode -eq 'Portable')) { return 'free' }
    return 'install'
}

function Get-CkJobLabel($Req) {
    $n = @($Req.Ids).Count
    switch ($Req.Kind) {
        'batch' { if ($Req.Mode -eq 'Portable') { "descargar $n al kit" } else { "instalar $n" } }
        'uninstall' { 'desinstalar ' + (@($Req.Ids | ForEach-Object { $script:Cat.ById[$_].name }) -join ', ') }
        'update' { 'actualizar lo instalado' }
        'updinstall' { "instalar $n actualización(es)" }
        'cleanup' { 'quitar lo temporal' }
        'vulnscan' { 'análisis de vulnerabilidades' }
        'vmcreate' { 'levantar Kali (' + @($Req.Ids)[0] + ')' }
        'verify' { 'verificar ' + (Split-Path @($Req.Ids)[0] -Leaf) }
        default { $Req.Kind }
    }
}

function Update-CkJobsInfo {
    $run = $script:G.Jobs.Count; $q = $script:G.Queue.Count
    $script:G.JobsText = $(if ($run -gt 1 -or $q) { ('[{0} en marcha{1}] ' -f $run, $(if ($q) { " · $q en cola" } else { '' })) } else { '' })
    $script:Ui.BtnCancel.IsEnabled = ($run + $q) -gt 0
}

function Start-CkQueuedJob {
    for ($i = 0; $i -lt $script:G.Queue.Count; $i++) {
        $r = $script:G.Queue[$i]
        $lane = Get-CkJobLane $r.Kind $r.Mode $r.Simulate
        $busyLane = @($script:G.Jobs | Where-Object { $_.Lane -eq 'install' }).Count -gt 0 -or ($script:U.Job -and $lane -eq 'install')
        if ($script:G.Jobs.Count -ge 3 -or ($lane -eq 'install' -and $busyLane)) { continue }
        $script:G.Queue.RemoveAt($i)
        Add-CkLogLine ("[cola] Empieza: " + (Get-CkJobLabel $r))
        Start-CkWorker -Kind $r.Kind -Ids $r.Ids -Mode $r.Mode -Destination $r.Destination -Simulate $r.Simulate -Temporary $r.Temporary
        return
    }
}

function Set-CkBusy([bool]$On) {
    # Con tareas en paralelo nada se bloquea: Busy solo indica que hay alguna en marcha
    $script:G.Busy = $script:G.Jobs.Count -gt 0
    Update-CkJobsInfo
    $On = $script:G.Busy
    if (-not $On) { $script:Ui.PrgAll.Value = 0; $script:Ui.PrgItem.Value = 0; $script:Ui.PrgItem.IsIndeterminate = $false; $script:Ui.TxtProgress.Text = '' }
    Update-CkCount
    Update-CkDetail
}

function Add-CkLogLine([string]$Line) {
    $tb = $script:Ui.TxtLog
    $tb.AppendText($Line + "`r`n")
    if ($tb.LineCount -gt 3000) { $tb.Text = ($tb.Text -split "`r`n" | Select-Object -Last 2000) -join "`r`n" }
    $tb.ScrollToEnd()
}

function Invoke-CkTick {
    $line = $null
    foreach ($o in @($script:G.Jobs)) { if ($o -ne $script:G.Job) { while ($o.Sync.Log.TryDequeue([ref]$line)) { Add-CkLogLine $line; $o.Last = $line } } }
    foreach ($o in @($script:G.Jobs)) { if ($o.Handle.IsCompleted -and $o -ne $script:G.Job) { $script:G.Job = $o } }   # se muestra/cierra primero la que acabe
    $j = $script:G.Job
    if ($j) {
        $s = $j.Sync
        while ($s.Log.TryDequeue([ref]$line)) { Add-CkLogLine $line; $j.Last = $line }
        $script:Ui.PrgAll.Value = [Math]::Max(0, [int]$s.Overall)
        if ($s.Percent -lt 0) { $script:Ui.PrgItem.IsIndeterminate = $true } else { $script:Ui.PrgItem.IsIndeterminate = $false; $script:Ui.PrgItem.Value = [int]$s.Percent }
        $eta = if ($s.ContainsKey('Eta') -and $s.Eta -ge 0) { 'queda ' + (Format-CkDuration ([Math]::Max(1, [double]$s.Eta - ([DateTime]::UtcNow - [DateTime]$s.EtaAt).TotalSeconds))) } else { '' }
        $script:Ui.TxtProgress.Text = $script:G.JobsText + ((@($j.Label, $s.Item, $s.Text, $eta) | Where-Object { $_ }) -join '  ·  ')
        if ($j.Handle.IsCompleted) {
            $script:G.Jobs.Remove($j)
            $script:G.Job = $(if ($script:G.Jobs.Count) { $script:G.Jobs[$script:G.Jobs.Count - 1] } else { $null })
            $res = $null
            try { $res = $j.PS.EndInvoke($j.Handle) } catch { Add-CkLogLine ("ERROR: " + $_.Exception.Message) }
            foreach ($e in $j.PS.Streams.Error) { Add-CkLogLine ("ERROR: " + $e.ToString()) }
            while ($s.Log.TryDequeue([ref]$line)) { Add-CkLogLine $line }
            $j.PS.Dispose()
            Set-CkBusy $false
            $j.Raw = @($res | ForEach-Object { $_ } | Where-Object { $_ })
            Complete-CkWorker $j @($j.Raw | Where-Object { $_.PSObject.Properties['Status'] })
        }
    }
    if ($script:G.Queue.Count) { Start-CkQueuedJob }
    # Progreso de la creación de una máquina virtual, visible en su propia vista
    $vj = @($script:G.Jobs | Where-Object { $_.Kind -eq 'vmcreate' }) | Select-Object -First 1
    $script:Ui.TxtVmProgress.Text = $(if ($vj) { '⟳ ' + (([string]$vj.Last) -replace '^\d\d:\d\d:\d\d \[\w+\] ', '') } else { '' })
    $sj = $script:G.StateJob
    if ($sj -and $sj.Handle.IsCompleted) {
        $script:G.StateJob = $null
        try { $r = $sj.PS.EndInvoke($sj.Handle); if ($r -and $r[0] -is [hashtable]) { $script:G.Installed = $r[0]; try { ([pscustomobject]$r[0] | ConvertTo-Json -Compress) | Set-Content (Join-Path (Get-CkFolder Config) 'estado-instalado.json') -Encoding UTF8 } catch { } } } catch { }
        $sj.PS.Dispose()
        Update-CkKitState
        Update-CkTempInfo
        Update-CkDetail
        Set-CkStatus ("{0} herramientas del catálogo instaladas en este equipo · {1} en el kit portable." -f $script:G.Installed.Count, $script:G.Kit.Count)
        if (-not $script:U.Checked -or $script:U.Resume) { $script:U.Checked = $true; $script:U.Resume = $false; Start-CkUpdateCheck }
    }
    Invoke-CkUpdTick
    Invoke-CkDownloadTick
    Invoke-CkQueriesTick
}

function Complete-CkWorker($Job, $Results) {
    Update-CkTempInfo
    if ($Job.Kind -eq 'vulnscan') {
        $rows = @($Job.Raw | Where-Object { $_.PSObject.Properties['Verdict'] })
        $k = $Job.Raw | Where-Object { $_.PSObject.Properties['KaliPending'] } | Select-Object -First 1
        $extra = if ($k -and $null -ne $k.KaliPending) { $(if ($k.KaliPending -gt 0) { "Kali (WSL): $($k.KaliPending) paquete(s) con actualización pendiente. Kali corrige sus CVE publicando versiones nuevas: actualízalo desde «Actualizaciones» o con «Actualizar lo instalado»." } else { 'Kali (WSL): todos los paquetes al día.' }) } else { '' }
        if (-not $rows) { $extra = ("Ninguna herramienta instalada ni del kit tiene identificador CPE para consultar en NVD. $extra").Trim() }
        Complete-CkVulnScan $rows $extra
        return
    }
    if ($Job.Kind -eq 'vmcreate') { Update-CkVmView; Set-CkStatus 'Máquina lista: entra con kali / kali, cambia la contraseña (passwd) y pulsa «Ya cambié la contraseña: conectar red».'; return }
    if ($Job.Kind -eq 'verify') { Show-CkVerifyResult @($Job.Raw | Where-Object { $_.PSObject.Properties['Verdict'] } | Select-Object -First 1); return }
    if ($Job.Kind -eq 'updinstall') { Update-CkUpdView }
    if ($Job.Kind -eq 'cleanup' -and $script:G.CloseAfter) {
        $left = @(Get-CkTempItems).Count
        if ($left) { Show-CkMessage ("No se han podido quitar {0} instalación(es) temporal(es) (detalle en el registro). Se te ofrecerá de nuevo al abrir Eureka_CyberKit." -f $left) 'Warning' }
        $script:G.ForceClose = $true; $script:Ui.Window.Close(); return
    }
    $act = switch ($Job.Kind) { 'batch' { if ($Job.Mode -eq 'Portable') { 'Descargar al kit portable' } else { 'Instalar' } } 'uninstall' { 'Desinstalar' } 'update' { 'Actualizar' } 'updinstall' { 'Instalar actualización' } 'cleanup' { 'Quitar instalación temporal' } default { $Job.Kind } }
    foreach ($x in @($Results)) {
        $xid = if ($x.PSObject.Properties['Id']) { [string]$x.Id } else { '' }
        if (-not $xid) { continue }
        if ($x.Status -eq 'Error') { $script:G.Errors[$xid] = @{ Message = [string]$x.Message; Action = $act; Time = (Get-Date) } }
        elseif ($x.Status -in 'OK', 'Simulada') { [void]$script:G.Errors.Remove($xid) }
    }
    $err = @($Results | Where-Object Status -eq 'Error').Count
    $ok = @($Results | Where-Object Status -in 'OK', 'Simulada').Count
    Set-CkStatus ("Terminado: {0} correctas, {1} con error.{2}" -f $ok, $err, $(if ($err) { ' Selecciona la herramienta y pulsa «ⓘ Por qué ha fallado» para ver la causa y la solución.' } else { '' }))
    Update-CkDetail
    if (-not $Job.Simulate) {
        if ($Job.Kind -eq 'batch' -and $Job.Mode -eq 'Portable' -and -not $script:U.Resume) { Update-CkKitState; if ($script:Ui.ViewKit.Visibility -eq 'Visible') { Update-CkKit } }
        else { Update-CkKitState; Start-CkStateScan }
    }
    $web = @($Results | Where-Object { $_.Status -eq 'Web' -and $_.Url } | Sort-Object Url -Unique)
    if ($web) {
        $names = ($web | ForEach-Object { '• ' + $_.Name }) -join "`n"
        if (Confirm-Ck ("Estas herramientas se descargan desde su web oficial (registro, servidor o instalador propio):`n`n$names`n`n¿Abrir sus páginas en el navegador?")) {
            foreach ($w in $web) { Open-CkUrl $w.Url }
        }
    }
}

# ------------------------------------------------------------------ actualizaciones automáticas
# Al iniciar se buscan versiones nuevas (winget y kit portable) y se aplican en segundo plano, de la más rápida
# a la más lenta. Cada herramienta afectada muestra «Actualizando · queda X» o «En cola · disponible en X», y si
# intentas usarla se te dice exactamente cuánto falta (cuenta atrás recalculada con la velocidad real).

$script:U = @{ Job = $null; Check = $null; Pending = $null; Checked = $false; Resume = $false; LastTick = [DateTime]::MinValue; Info = ''; InfoUntil = [DateTime]::MinValue }

function Set-CkUpdInfo([string]$Text, [int]$Seconds = 0) {
    $script:Ui.TxtUpdInfo.Text = $Text
    $script:U.InfoUntil = $(if ($Seconds -gt 0) { [DateTime]::UtcNow.AddSeconds($Seconds) } else { [DateTime]::MaxValue })
}

function Start-CkUpdateCheck([switch]$Force) {
    if ($script:U.Check -or $script:U.Job -or (-not $Force -and -not $script:Ui.ChkAutoUpdate.IsChecked)) { return }
    Set-CkUpdInfo 'Buscando actualizaciones…'
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
            param($root, $installed, $dest)
            foreach ($m in 'Core', 'Catalog', 'Install', 'Portable', 'Recipes', 'Vulns', 'Updates') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
            Set-CkLogQueue -Queue (New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]') -Progress @{ Cancel = $false }
            Invoke-CkUpdateCycle -Catalog (Get-CkCatalog) -Installed $installed -Destination $dest | ForEach-Object { $_ }
        })
    foreach ($a in @($script:Root, $script:G.Installed, (Get-CkDest))) { [void]$ps.AddArgument($a) }
    $script:U.Check = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

function Start-CkUpdateWorker($Items) {
    $sync = [hashtable]::Synchronized(@{ Log = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'; Percent = 0; Text = ''; Overall = 0; Item = ''; Cancel = $false
            Eta = -1; EtaAt = [DateTime]::UtcNow; CurrentId = ''; StopAfterCurrent = $false; Skip = [hashtable]::Synchronized(@{}); Done = [hashtable]::Synchronized(@{}); Ok = 0; Fail = 0 })
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
            param($root, $sync, $items, $dest)
            $ErrorActionPreference = 'Continue'
            foreach ($m in 'Core', 'Catalog', 'Install', 'Portable', 'Recipes', 'Vulns', 'Updates') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
            Set-CkLogQueue -Queue $sync.Log -Progress $sync
            $cat = Get-CkCatalog
            foreach ($it in $items) {
                if ($sync.Cancel -or $sync.StopAfterCurrent) { break }
                if ($sync.Skip.ContainsKey($it.Id)) { Write-CkLog "[auto] $($it.Name): actualización aplazada a petición tuya."; $sync.Done[$it.Id] = $true; continue }
                $sync.CurrentId = $it.Id; $sync.Percent = 0; $sync.Text = ''
                $sync.Eta = [int]$it.Estimate; $sync.EtaAt = [DateTime]::UtcNow
                try { $r = Invoke-CkUpdateItem -Catalog $cat -Item $it -Destination $dest; if ($r.Status -eq 'OK') { $sync.Ok++; Remove-CkPendingUpdate $it } else { $sync.Fail++ } }
                catch { $sync.Fail++; Write-CkLog "[auto] $($it.Name): $($_.Exception.Message)" WARN }
                $sync.Done[$it.Id] = $true; $sync.CurrentId = ''
            }
        })
    foreach ($a in @($script:Root, $sync, @($Items), (Get-CkDest))) { [void]$ps.AddArgument($a) }
    $script:U.Job = @{ PS = $ps; Handle = $ps.BeginInvoke(); Sync = $sync; Items = @($Items) }
    $total = ($Items | Measure-Object Estimate -Sum).Sum
    Add-CkLogLine ("[auto] {0} actualización(es) en segundo plano, tiempo estimado {1}: {2}" -f @($Items).Count, (Format-CkDuration $total), (($Items | ForEach-Object { "$($_.Name) $($_.From) → $($_.To)" }) -join ' · '))
}

function Get-CkUpdEta([string]$Id) {
    <# Cuánto falta para que $Id quede libre: @{ Kind = 'current'|'queued'; Seconds; Item; Percent } o $null. #>
    $j = $script:U.Job
    if (-not $j -or -not $Id) { return $null }
    $s = $j.Sync
    if ($s.Done.ContainsKey($Id) -or $s.Skip.ContainsKey($Id)) { return $null }
    $acc = 0.0; $first = $true
    foreach ($it in $j.Items) {
        if ($s.Done.ContainsKey($it.Id) -or $s.Skip.ContainsKey($it.Id)) { continue }
        if ($first) {
            $first = $false
            if ($it.Id -eq $s.CurrentId -and $s.Eta -ge 0) { $rem = [double]$s.Eta - ([DateTime]::UtcNow - [DateTime]$s.EtaAt).TotalSeconds } else { $rem = [double]$it.Estimate }
            $acc = [Math]::Max(1, $rem)
            if ($it.Id -eq $Id) { return @{ Kind = $(if ($it.Id -eq $s.CurrentId) { 'current' } else { 'queued' }); Seconds = $acc; Item = $it; Percent = [int]$s.Percent } }
            continue
        }
        if ($s.StopAfterCurrent) { return $null }
        $acc += [double]$it.Estimate
        if ($it.Id -eq $Id) { return @{ Kind = 'queued'; Seconds = $acc; Item = $it; Percent = 0 } }
    }
    return $null
}

function Get-CkUpdLabel([string]$Id) {
    $e = Get-CkUpdEta $Id
    if (-not $e) { return $null }
    if ($e.Kind -eq 'current') { return ('⟳ Actualizando{0} · queda {1}' -f $(if ($e.Percent -gt 0 -and $e.Percent -lt 100) { " $($e.Percent) %" } else { '' }), (Format-CkDuration $e.Seconds)) }
    return ('⏳ En cola · libre en {0}' -f (Format-CkDuration $e.Seconds))
}

function Test-CkToolFree([string]$Id, [string]$Action = 'usarla') {
    <# $true si se puede usar ya. Si se está actualizando, avisa con el tiempo exacto que falta. #>
    $e = Get-CkUpdEta $Id
    if (-not $e) { return $true }
    $t = $script:Cat.ById[$Id]
    if ($e.Kind -eq 'current') {
        Show-CkMessage ("{0} se está actualizando ahora mismo ({1} → {2}) y no se puede {3} hasta que termine.`n`nEstará disponible en {4} (a las {5:HH:mm:ss}).`n`nEl tiempo se recalcula con la velocidad real de la descarga; puedes seguir el avance en la columna «En este equipo / kit»." -f $t.name, $e.Item.From, $e.Item.To, $Action, (Format-CkDuration $e.Seconds), (Get-Date).AddSeconds($e.Seconds)) 'Information'
        return $false
    }
    if (Confirm-Ck ("{0} está en la cola de actualizaciones ({1} → {2}): se actualizaría dentro de {3}.`n`n¿Quieres {4} ya con la versión actual y dejar su actualización para la próxima vez?" -f $t.name, $e.Item.From, $e.Item.To, (Format-CkDuration $e.Seconds), $Action)) {
        $script:U.Job.Sync.Skip[$Id] = $true
        return $true
    }
    return $false
}

function Start-CkWorkerSafe {
    <# Igual que Start-CkWorker, pero si hay actualizaciones automáticas en marcha espera a que termine la actual
       (winget no admite dos instalaciones a la vez) y arranca solo. Las demás actualizaciones se reanudan después. #>
    param([string]$Kind, [string[]]$Ids = @(), [string]$Mode = 'Install', [string]$Destination = '', [bool]$Simulate = $false, [bool]$Temporary = $false)
    foreach ($i in $Ids) { $e = Get-CkUpdEta $i; if ($e -and $e.Kind -eq 'queued') { $script:U.Job.Sync.Skip[$i] = $true } }
    if ($script:U.Job -and -not $Simulate) {
        $s = $script:U.Job.Sync
        $s.StopAfterCurrent = $true
        $script:U.Pending = @{ Kind = $Kind; Ids = $Ids; Mode = $Mode; Destination = $Destination; Simulate = $Simulate; Temporary = $Temporary }
        $script:U.Resume = $true
        $cur = Get-CkUpdEta $s.CurrentId
        $wait = if ($cur) { Format-CkDuration $cur.Seconds } else { 'unos segundos' }
        $name = if ($s.CurrentId) { $script:Cat.ById[$s.CurrentId].name } else { 'una herramienta' }
        Set-CkStatus "En espera: empieza en $wait (cuando termine la actualización de $name)."
        return
    }
    Start-CkWorker -Kind $Kind -Ids $Ids -Mode $Mode -Destination $Destination -Simulate $Simulate -Temporary $Temporary
}

function Invoke-CkUpdTick {
    # Resultado de la búsqueda de actualizaciones
    $c = $script:U.Check
    if ($c -and $c.Handle.IsCompleted) {
        $script:U.Check = $null
        $items = @()
        try { $items = @($c.PS.EndInvoke($c.Handle) | Where-Object { $_ -and $_.PSObject.Properties['Estimate'] }) } catch { }
        $c.PS.Dispose()
        $crit = @($items | Where-Object { $_.Critical -and $_.Status -notin 'Pospuesta' })
        $norm = @($items | Where-Object { -not $_.Critical -and $_.Status -eq 'Pendiente de descarga' })
        Update-CkUpdView
        if (-not $items) { Set-CkUpdInfo '✓ Todo al día' 8 }
        elseif (-not $crit) { $w = @($items | Where-Object Status -eq 'Descargada').Count; if ($w) { Set-CkUpdInfo ("⬇ {0} actualización(es) descargada(s) esperan tu decisión (pestaña Actualizaciones)" -f $w) 60 } }
        elseif (@($script:G.Jobs | Where-Object { $_.Lane -eq 'install' }).Count) { $script:U.Resume = $true; Set-CkUpdInfo "$($crit.Count) actualización(es) crítica(s): se instalarán al terminar tu proceso" }
        else { Add-CkLogLine ("[auto] Críticas (se instalan sin esperar): " + (($crit | ForEach-Object { "$($_.Name) — $($_.Reason)" }) -join ' · ')); Start-CkUpdateWorker $crit }
        if ($norm) { Start-CkDownloadWorker $norm }
    }
    if ($script:U.InfoUntil -lt [DateTime]::UtcNow) { $script:Ui.TxtUpdInfo.Text = ''; $script:U.InfoUntil = [DateTime]::MaxValue }
    $j = $script:U.Job
    if (-not $j) { return }
    $s = $j.Sync
    $line = $null
    while ($s.Log.TryDequeue([ref]$line)) { Add-CkLogLine $line }
    if (([DateTime]::UtcNow - $script:U.LastTick).TotalMilliseconds -ge 900) {
        $script:U.LastTick = [DateTime]::UtcNow
        foreach ($it in $j.Items) { if ($script:RowById.ContainsKey($it.Id)) { Update-CkRowState $it.Id } }
        $left = @($j.Items | Where-Object { -not $s.Done.ContainsKey($_.Id) -and -not $s.Skip.ContainsKey($_.Id) })
        if ($s.CurrentId -and $left) {
            $cur = Get-CkUpdEta $s.CurrentId
            $last = Get-CkUpdEta $left[-1].Id
            $n = @($j.Items).Count - $left.Count + 1
            Set-CkUpdInfo ("⟳ Actualizando {0}/{1}: {2}{3} · queda {4}{5}" -f $n, @($j.Items).Count, $script:Cat.ById[$s.CurrentId].name, $(if ($s.Percent -gt 0 -and $s.Percent -lt 100) { " $($s.Percent) %" } else { '' }), $(if ($cur) { Format-CkDuration $cur.Seconds } else { '…' }), $(if ($last -and $left.Count -gt 1) { " · todo en $(Format-CkDuration $last.Seconds)" } else { '' }))
        }
    }
    if ($j.Handle.IsCompleted) {
        $script:U.Job = $null
        try { [void]$j.PS.EndInvoke($j.Handle) } catch { }
        while ($s.Log.TryDequeue([ref]$line)) { Add-CkLogLine $line }
        $j.PS.Dispose()
        foreach ($it in $j.Items) { if ($script:RowById.ContainsKey($it.Id)) { Update-CkRowState $it.Id } }
        if ($script:U.Pending) {
            $p = $script:U.Pending; $script:U.Pending = $null
            Set-CkUpdInfo 'Actualización en pausa: atendiendo tu petición'
            Start-CkWorker -Kind $p.Kind -Ids $p.Ids -Mode $p.Mode -Destination $p.Destination -Simulate $p.Simulate -Temporary ([bool]$p.Temporary)
        }
        else {
            Set-CkUpdInfo ("✓ Actualizaciones terminadas: {0} correctas{1}" -f $s.Ok, $(if ($s.Fail) { ", $($s.Fail) con error (detalle en el registro)" } else { '' })) 20
            Update-CkKitState; Start-CkStateScan
        }
    }
}

function Update-CkRowState([string]$Id) {
    $r = $script:RowById[$Id]
    $parts = @()
    if ($script:G.Installed.ContainsKey($Id)) { $parts += $script:G.Installed[$Id] }
    if ($script:G.Kit.ContainsKey($Id)) { $parts += ('Portable ' + [string]$script:G.Kit[$Id].version).Trim() }
    if ($script:G.TempIds -and $script:G.TempIds.ContainsKey($Id)) { $parts += 'temporal' }
    $upd = Get-CkUpdLabel $Id
    $r.State = $(if ($upd) { $upd } else { $parts -join ' · ' })
}

# ------------------------------------------------------------------ sesión temporal y Sandbox

function Save-CkUiPrefs {
    Save-CkPrefs ([pscustomobject]@{ Theme = $script:G.Theme; Mode = $(if ($script:Ui.RadPortable.IsChecked) { 'Portable' } else { 'Install' }); Destination = $script:Ui.TxtDest.Text; Profile = $script:G.Profile; Profiles = (@($script:G.Session) -join ','); Simulate = [bool]$script:Ui.ChkSimulate.IsChecked; AutoUpdate = [bool]$script:Ui.ChkAutoUpdate.IsChecked; AskProfile = [bool]$script:Ui.ChkWelcomeAsk.IsChecked; Language = [CyberKit.I18n]::Lang })
}

function Update-CkTempInfo {
    $items = @(Get-CkTempItems)
    $n = $items.Count
    $script:G.TempIds = @{}; foreach ($i in $items) { $script:G.TempIds[$i.id] = $true }
    if ($script:Rows) { Update-CkStateColumn }
    $script:Ui.TxtTempInfo.Text = $(if ($n) { "🧹 $n temporal(es): se quitarán al cerrar" } else { '' })
}

function Start-CkTempCleanup([bool]$CloseAfter) {
    $items = @(Get-CkTempItems)
    if (-not $items) { return $false }
    $script:G.CloseAfter = $CloseAfter
    $script:Ui.TxtLog.Clear()
    Show-CkToolsNav
    Start-CkWorkerSafe -Kind 'cleanup'
    return $true
}

function Open-CkSandbox {
    if (-not (Test-CkSandboxAvailable)) {
        if (Confirm-Ck "Windows Sandbox no está activado en este equipo.`n`nNecesita Windows 11/10 Pro, Enterprise o Education, la virtualización activada en la BIOS y un reinicio tras activarlo.`n`n¿Quieres ver la herramienta «Espacio aislado de Windows» para activarlo?") {
            $script:Ui.NavAll.IsChecked = $true
            $script:Ui.GridTools.SelectedItem = $script:RowById['sandbox']; $script:Ui.GridTools.ScrollIntoView($script:RowById['sandbox'])
        }
        return
    }
    if (Get-Process -Name 'WindowsSandboxRemoteSession', 'WindowsSandboxClient' -ErrorAction SilentlyContinue) {
        Show-CkMessage 'Ya hay un Windows Sandbox abierto y Windows solo permite uno a la vez. Ciérralo (se perderá lo que haya dentro) y vuelve a pulsar «Abrir en Sandbox».' 'Information'
        return
    }
    if (-not (Confirm-Ck "Se abrirá Eureka_CyberKit dentro de Windows Sandbox, un Windows desechable:`n`n• Todo lo que instales o descargues allí desaparece al cerrar la ventana del Sandbox.`n• Tiene Internet; la primera vez prepara winget (1-3 minutos).`n• Para conservar informes, guárdalos en C:\Intercambio (es una carpeta de tu equipo).`n• Kali/WSL no funciona dentro del Sandbox.`n`n¿Abrir?")) { return }
    try {
        $s = New-CkSandboxSession
        Start-Process $s.Wsb
        Set-CkStatus "Sandbox abierto. Carpeta de intercambio: $($s.Exchange)"
    }
    catch { Show-CkMessage "No se pudo abrir el Sandbox: $($_.Exception.Message)" 'Warning' }
}
# ------------------------------------------------------------------ pantalla inicial: elegir perfil

function Start-CkUsbWizard([string]$Script, [string]$Label) {
    <# Los asistentes de USB borran una memoria: se abren en una consola de administrador aparte, donde se elige el
       disco (solo bus USB) y se confirma escribiendo BORRAR. La interfaz nunca formatea nada por sí misma. #>
    $f = Join-Path $script:Root "USB\$Script"
    if (-not (Test-Path $f)) { Show-CkMessage 'No se encuentra la carpeta USB junto al programa.' 'Warning'; return }
    if (-not (Confirm-Ck ("Se abrirá el asistente «USB de arranque · $Label» en una consola de administrador.`n`nTe mostrará solo las memorias USB conectadas y, antes de borrar nada, te pedirá el número del disco y que escribas BORRAR. Los discos internos nunca se ofrecen.`n`nKit que se copiará: $(Get-CkDest)`n`n¿Abrirlo?"))) { return }
    $cfg = if ($env:CFG_DATA) { "`$env:CFG_DATA='$($env:CFG_DATA -replace "'", "''")'; " } else { '' }
    $cmd = "$cfg& '$($f -replace "'", "''")' -Kit '$((Get-CkDest) -replace "'", "''")'"
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $cmd }
    catch { Set-CkStatus 'Asistente de USB cancelado (no se concedió el permiso de administrador).' }
}

function Show-CkWelcome {
    $u = $script:Ui
    # Una casilla por perfil: se pueden activar varios en la misma sesión (p. ej. recoger con OSINT y gestionar con GRC)
    if ($u.PnlWelcome.Children.Count -eq 0) {
        foreach ($p in $script:Cat.Profiles) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Content = T $p.name; $cb.Tag = $p.id; $cb.Margin = '0,0,12,8'; $cb.FontSize = 14; $cb.ToolTip = T $p.description
            $cb.Add_Click({ param($s) Update-CkWelcomeDetail ([string]$s.Tag) })
            $cb.Add_GotFocus({ param($s) Update-CkWelcomeDetail ([string]$s.Tag) })
            [void]$u.PnlWelcome.Children.Add($cb)
        }
    }
    $act = @($script:G.Session | Where-Object { $_ }); if (-not $act) { $act = @('blue') }
    foreach ($cb in $u.PnlWelcome.Children) { $cb.IsChecked = ($act -contains [string]$cb.Tag) }
    Update-CkWelcomeDetail $act[0]
    $u.NavWelcome.IsChecked = $true
    Show-CkView 'welcome'
}

function Update-CkWelcomeDetail([string]$Id) {
    if (-not $Id) { return }
    $p = Get-CkProfile -Catalog $script:Cat -Id $Id
    $script:Ui.TxtWelcomeTitle.Text = $p.name
    $script:Ui.TxtWelcomeDetail.Text = $p.detail
    if ($p.PSObject.Properties['custom'] -and -not @($p.recommended).Count) { $script:Ui.TxtWelcomeRec.Text = "Todavía no has guardado tu selección: verás las $(@($p.tools).Count) herramientas del catálogo sin marcar.`n`nNada se instala hasta que pulses Instalar."; return }
    $auto = @($p.recommended | ForEach-Object { $script:Cat.ById[$_] } | Where-Object { $_.install -and $_.install.type -in 'recipe', 'wslcore', 'wsldistro', 'wslapt' } | ForEach-Object name)
    $rest = @($p.recommended | ForEach-Object { $script:Cat.ById[$_] } | Where-Object { -not ($_.install -and $_.install.type -in 'recipe', 'wslcore', 'wsldistro', 'wslapt') } | ForEach-Object name)
    $script:Ui.TxtWelcomeRec.Text = $(if ($auto) { 'Configuración: ' + ($auto -join ' · ') + "`n" } else { '' }) + 'Herramientas: ' + ($rest -join ', ') + "`n`nSe marcarán para que las revises; nada se instala hasta que pulses Instalar."
}

function Select-CkWelcomeProfile {
    $ids = @($script:Ui.PnlWelcome.Children | Where-Object IsChecked | ForEach-Object { [string]$_.Tag })
    if (-not $ids) { Show-CkMessage 'Marca al menos un perfil para la sesión.'; return }
    $rec = @($ids | ForEach-Object { (Get-CkProfile -Catalog $script:Cat -Id $_).recommended } | Sort-Object -Unique)
    foreach ($r in $script:Rows) { $r.Selected = ($rec -contains $r.Id) }
    $script:Ui.RadInstall.IsChecked = $true
    $script:G.Session = $ids
    Update-CkSessionNav
    Select-CkNavProfile $ids[0]
    $names = @($ids | ForEach-Object { (Get-CkProfile -Catalog $script:Cat -Id $_).short })
    Set-CkStatus ("Sesión con {0}: {1} recomendadas marcadas. Revísalas y pulsa Instalar." -f (($names | ForEach-Object { T $_ }) -join ' + '), $rec.Count)
}
# ------------------------------------------------------------------ máquinas virtuales

function Update-CkVmView([switch]$Refresh) {
    $u = $script:Ui
    # Detectar los motores cuesta ~1,5 s (consulta CIM): se hace una vez por sesión o al pulsar «Actualizar»
    if ($Refresh -or -not $script:G.VmBackends) { $script:G.VmBackends = @(Get-CkVmBackends) }
    $b = $script:G.VmBackends
    $u.TxtVmBackends.Text = (@($b | ForEach-Object { '{0} {1}: {2} {3}' -f $(if ($_.Available) { '✔' } else { '✖' }), $_.Name, (T $_.Detail), (T $_.Note) }) -join "`n")
    if ($u.CmbVmBackend.Items.Count -eq 0) { foreach ($x in $b) { [void]$u.CmbVmBackend.Items.Add((New-CkItem $x.Name $x.Id)) } }
    $first = @($b | Where-Object Available | Select-Object -First 1)
    if ($u.CmbVmBackend.SelectedIndex -lt 0) { $u.CmbVmBackend.SelectedIndex = $(if ($first -and $first[0].Id -eq 'hyperv') { 1 } else { 0 }) }
    $sel = if ($u.LstVms.SelectedItem) { $u.LstVms.SelectedItem.Tag } else { $null }
    $u.LstVms.Items.Clear()
    foreach ($v in @(Get-CkVms)) {
        $s = try { Get-CkVmState $v.Name } catch { [pscustomobject]@{ State = '?'; Ip = '—'; Network = '?' } }
        $it = New-Object System.Windows.Controls.ListBoxItem
        $it.Content = '{0,-22} {1,-11} {2,-24} {5} {3,-13} IP {4}' -f $v.Name, $v.Backend, (T $s.State), (T $s.Network), $s.Ip, (T 'red'); $it.Tag = $v.Name
        [void]$u.LstVms.Items.Add($it); if ($v.Name -eq $sel) { $u.LstVms.SelectedItem = $it }
    }
    if (-not $u.LstVms.Items.Count) { [void]$u.LstVms.Items.Add((T 'Todavía no hay máquinas: elige el motor y pulsa «Levantar Kali Linux».')) }
}

function Get-CkVmSelected {
    $it = $script:Ui.LstVms.SelectedItem
    if (-not $it -or -not ($it -is [System.Windows.Controls.ListBoxItem])) { Show-CkMessage 'Selecciona una máquina de la lista.'; return $null }
    return [string]$it.Tag
}

function Invoke-CkVmAction([scriptblock]$Action) {
    $n = Get-CkVmSelected; if (-not $n) { return }
    try { & $Action $n; Update-CkVmView } catch { Show-CkMessage $_.Exception.Message 'Warning' }
}

# ------------------------------------------------------------------ verificar descarga

function Show-CkVerifyResult($V) {
    $u = $script:Ui
    if (-not $V) { $u.TxtVerVerdict.Text = 'No se pudo verificar (detalle en el registro).'; return }
    $icon = @{ OK = '✔'; AVISO = '⚠'; FALLO = '✖'; INFO = 'ℹ' }
    $u.TxtVerResult.Text = (@($V.Checks | ForEach-Object { '{0} {1,-30} {2}' -f $icon[$_.Result], (T $_.Check), (T $_.Detail) }) -join "`r`n")
    $u.TxtVerVerdict.Text = $V.Verdict
    $u.TxtVerVerdict.Foreground = Get-CkBrush $(if ($V.Failures) { '#DC2626' } elseif ($V.Warnings) { '#D97706' } else { '#16A34A' })
    $script:G.VerSha = $V.Sha256
    $u.BtnVerVT.IsEnabled = [bool]$V.Sha256
    Add-CkLogLine ("[verificar] {0}: {1}" -f (Split-Path $V.Path -Leaf), $V.Verdict)
}

function Start-CkVerify {
    $p = $script:Ui.TxtVerPath.Text.Trim('" ')
    if (-not $p) { Show-CkMessage 'Elige o arrastra el archivo que quieres verificar.'; return }
    $script:Ui.TxtVerVerdict.Text = 'Verificando… (huella, firma, Defender y reputación)'; $script:Ui.TxtVerVerdict.Foreground = Get-CkBrush '#0F6CBD'
    $script:Ui.TxtVerResult.Text = ''
    Start-CkWorker -Kind 'verify' -Ids @($p, $script:Ui.TxtVerSha.Text.Trim())
}

# ------------------------------------------------------------------ verificador de errores (ⓘ Por qué ha fallado)

$script:AiProviders = @(
    [pscustomobject]@{ Id = 'claude'; Label = 'Claude'; Url = 'https://claude.ai/new' }
    [pscustomobject]@{ Id = 'copilot'; Label = 'Microsoft Copilot'; Url = 'https://copilot.microsoft.com/' }
    [pscustomobject]@{ Id = 'chatgpt'; Label = 'ChatGPT'; Url = 'https://chatgpt.com/' }
    [pscustomobject]@{ Id = 'gemini'; Label = 'Google Gemini'; Url = 'https://gemini.google.com/app' }
    [pscustomobject]@{ Id = 'perplexity'; Label = 'Perplexity'; Url = 'https://www.perplexity.ai/' }
    [pscustomobject]@{ Id = 'mistral'; Label = 'Le Chat (Mistral)'; Url = 'https://chat.mistral.ai/chat' }
    [pscustomobject]@{ Id = 'copy'; Label = 'Otra IA (solo copiar)'; Url = '' }
)

function Show-CkErrorDetail([string]$Id) {
    <# Ventana con lo que ha pasado, a qué se debe, cómo solucionarlo, datos técnicos e informe para una IA. #>
    $e = $script:G.Errors[$Id]; $tool = $script:Cat.ById[$Id]
    if (-not $e -or -not $tool) { return }
    $help = Get-CkErrorHelp -Message $e.Message
    $evidence = @(Get-CkErrorEvidence -Tool $tool)
    $envInfo = Get-CkIssueEnvironment
    $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Width="820" Height="720" MinWidth="560" MinHeight="460" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Background="{DynamicResource Bg}">
 <DockPanel>
  <Border DockPanel.Dock="Top" Background="{DynamicResource Surface}" BorderBrush="{DynamicResource Border}" BorderThickness="0,0,0,1" Padding="20,14">
   <StackPanel Orientation="Horizontal">
    <Grid Width="30" Height="30" VerticalAlignment="Top"><Ellipse Fill="#DC2626"/><TextBlock Text="i" FontFamily="Georgia" FontWeight="Bold" FontSize="18" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid>
    <StackPanel Margin="14,0,0,0"><TextBlock x:Name="DTitle" FontSize="18" FontWeight="SemiBold" Foreground="{DynamicResource Text}" TextWrapping="Wrap"/><TextBlock x:Name="DSub" Foreground="{DynamicResource TextMuted}" TextWrapping="Wrap"/></StackPanel>
   </StackPanel>
  </Border>
  <Border DockPanel.Dock="Bottom" Background="{DynamicResource Surface}" BorderBrush="{DynamicResource Border}" BorderThickness="0,1,0,0" Padding="20,12">
   <StackPanel>
    <WrapPanel>
     <TextBlock Text="Preguntar a:" VerticalAlignment="Center" Foreground="{DynamicResource Text}" Margin="0,0,8,8"/>
     <ComboBox x:Name="DAi" Width="190" Margin="0,0,8,8"/>
     <Button x:Name="DAsk" Style="{DynamicResource PrimaryButton}" Content="Preguntar a la IA" Margin="0,0,6,8"/>
     <Button x:Name="DCopy" Content="Copiar informe" Margin="0,0,6,8"/>
     <Button x:Name="DSave" Content="Guardar informe" Margin="0,0,6,8"/>
     <Button x:Name="DLog" Content="Abrir registro" Margin="0,0,6,8"/>
     <Button x:Name="DClose" Content="Cerrar" Margin="0,0,6,8"/>
    </WrapPanel>
    <TextBlock x:Name="DHint" Foreground="{DynamicResource TextMuted}" TextWrapping="Wrap" Text="Al preguntar, el informe se copia al portapapeles y se abre la web de la IA elegida: pégalo con Ctrl+V. Eureka_CyberKit no envía nada por su cuenta."/>
   </StackPanel>
  </Border>
  <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="20,10">
   <StackPanel>
    <TextBlock Text="Qué ocurre" FontWeight="SemiBold" Foreground="{DynamicResource Accent}" Margin="0,6,0,4"/>
    <TextBox x:Name="DWhat" IsReadOnly="True" BorderThickness="0" Background="Transparent" Foreground="{DynamicResource Text}" TextWrapping="Wrap"/>
    <TextBlock Text="A qué se debe" FontWeight="SemiBold" Foreground="{DynamicResource Accent}" Margin="0,14,0,4"/>
    <TextBox x:Name="DCause" IsReadOnly="True" BorderThickness="0" Background="Transparent" Foreground="{DynamicResource Text}" TextWrapping="Wrap"/>
    <TextBlock Text="Cómo solucionarlo" FontWeight="SemiBold" Foreground="{DynamicResource Accent}" Margin="0,14,0,4"/>
    <TextBox x:Name="DFix" IsReadOnly="True" BorderThickness="0" Background="Transparent" Foreground="{DynamicResource Text}" TextWrapping="Wrap"/>
    <TextBlock x:Name="HEvidence" Text="Datos técnicos" FontWeight="SemiBold" Foreground="{DynamicResource Accent}" Margin="0,14,0,4"/>
    <TextBox x:Name="DEvidence" IsReadOnly="True" FontFamily="Consolas" FontSize="12" MaxHeight="160" Background="{DynamicResource CodeBg}" Foreground="{DynamicResource Text}" BorderThickness="0" Padding="8" TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
    <DockPanel Margin="0,14,0,4"><CheckBox x:Name="DAnon" DockPanel.Dock="Right" IsChecked="True" Content="Ocultar el nombre del equipo y del usuario" VerticalAlignment="Center"/><TextBlock Text="Informe para la IA" FontWeight="SemiBold" Foreground="{DynamicResource Accent}" VerticalAlignment="Center"/></DockPanel>
    <TextBox x:Name="DReport" IsReadOnly="True" FontFamily="Consolas" FontSize="12" Height="220" Background="{DynamicResource CodeBg}" Foreground="{DynamicResource Text}" BorderThickness="0" Padding="8" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"/>
   </StackPanel>
  </ScrollViewer>
 </DockPanel>
</Window>
'@
    # Textos fijos de la ventana en el idioma elegido
    $xaml = [regex]::Replace($xaml, '(?<a>Content|Text)="(?<t>[^"{]{2,})"', { param($m) '{0}="{1}"' -f $m.Groups['a'].Value, [Security.SecurityElement]::Escape((T ([Net.WebUtility]::HtmlDecode($m.Groups['t'].Value)))) })
    $w = [Windows.Markup.XamlReader]::Parse($xaml)
    $d = @{ Window = $w }
    foreach ($m in [regex]::Matches($xaml, 'x:Name="([^"]+)"')) { $d[$m.Groups[1].Value] = $w.FindName($m.Groups[1].Value) }
    $w.Owner = $script:Ui.Window; $w.Icon = $script:Ui.Window.Icon
    $w.Title = T "$($tool.name) · por qué ha fallado"
    $d.DTitle.Text = $tool.name
    $d.DSub.Text = "{0} · {1:HH:mm} · {2}" -f (T $e.Action), $e.Time, (T $(if ($help.Known) { 'error conocido' } else { 'error no catalogado' }))
    $d.DWhat.Text = "$(T $e.Action) $($tool.name): $(T $e.Message)"
    $d.DCause.Text = T $help.Cause; $d.DFix.Text = T $help.Solution
    $d.DEvidence.Text = ($evidence -join "`r`n")
    if (-not $evidence.Count) { $d.HEvidence.Visibility = 'Collapsed'; $d.DEvidence.Visibility = 'Collapsed' }
    foreach ($p in $script:AiProviders) { [void]$d.DAi.Items.Add((New-CkItem $p.Label $p)) }
    $last = try { (Get-Content (Join-Path (Get-CkFolder Config) 'ia.txt') -ErrorAction Stop).Trim() } catch { 'claude' }
    $d.DAi.SelectedIndex = [Math]::Max(0, [array]::IndexOf(@($script:AiProviders | ForEach-Object Id), $last))
    $script:G.Detail = @{ D = $d; Tool = $tool; E = $e; Help = $help; Ev = $evidence; Env = $envInfo }
    $render = { $s = $script:G.Detail; $s.D.DReport.Text = Get-CkErrorReport -Tool $s.Tool -Action $s.E.Action -Message $s.E.Message -Help $s.Help -Evidence $s.Ev -Environment $s.Env -Anon ([bool]$s.D.DAnon.IsChecked); if ([CyberKit.I18n]::Lang -ne 'es') { $s.D.DReport.Text += "`r`nResponde en: $(($script:Languages | Where-Object Code -eq ([CyberKit.I18n]::Lang)).Name)" } }
    & $render
    $d.DAnon.Add_Checked($render); $d.DAnon.Add_Unchecked($render)
    $d.DCopy.Add_Click({ try { [System.Windows.Clipboard]::SetText($script:G.Detail.D.DReport.Text); $script:G.Detail.D.DHint.Text = T 'Informe copiado al portapapeles.' } catch { $script:G.Detail.D.DHint.Text = T 'No se pudo copiar: selecciona el informe y pulsa Ctrl+C.' } })
    $d.DAsk.Add_Click({
            $s = $script:G.Detail; $ai = if ($s.D.DAi.SelectedItem) { $s.D.DAi.SelectedItem.Tag } else { $null }; if (-not $ai) { return }
            try { Set-Content (Join-Path (Get-CkFolder Config) 'ia.txt') $ai.Id -Encoding UTF8 } catch { }
            try { [System.Windows.Clipboard]::SetText($s.D.DReport.Text) } catch { $s.D.DHint.Text = T 'No se pudo copiar: selecciona el informe y pulsa Ctrl+C.'; return }
            if ($ai.Url) { Start-Process $ai.Url; $s.D.DHint.Text = T "Informe copiado. En $($ai.Label), pega con Ctrl+V y envía la consulta." }
            else { $s.D.DHint.Text = T 'Informe copiado al portapapeles: pégalo en la IA que prefieras con Ctrl+V.' }
        })
    $d.DSave.Add_Click({
            $s = $script:G.Detail
            $dlg = New-Object Microsoft.Win32.SaveFileDialog
            $dlg.InitialDirectory = Get-CkFolder Exportaciones
            $dlg.FileName = 'Eureka_CyberKit_error_{0}_{1}.md' -f $s.Tool.id, (Get-Date -Format 'yyyyMMdd_HHmmss')
            $dlg.Filter = 'Markdown (*.md)|*.md|Texto (*.txt)|*.txt'
            if ($dlg.ShowDialog($s.D.Window)) { [IO.File]::WriteAllText($dlg.FileName, $s.D.DReport.Text, (New-Object Text.UTF8Encoding $true)); $s.D.DHint.Text = T "Informe guardado en $($dlg.FileName)" }
        })
    $d.DLog.Add_Click({ $lf = Get-ChildItem (Get-CkFolder Registros) -Filter 'cyberkit-*.log' | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($lf) { Start-Process "$env:SystemRoot\System32\notepad.exe" $lf.FullName } })
    $d.DClose.Add_Click({ $script:G.Detail.D.Window.Close() })
    $w.Add_KeyDown({ param($s, $ev) if ($ev.Key -eq 'Escape') { $script:G.Detail.D.Window.Close() } })
    [void]$w.ShowDialog()
    $script:G.Detail = $null
}

# ------------------------------------------------------------------ acciones

function Invoke-CkRun([string[]]$Ids, [string]$Mode) {
    $Ids = @($Ids | Where-Object { $_ })
    if (-not $Ids) { return }
    $sim = [bool]$script:Ui.ChkSimulate.IsChecked
    $dest = Get-CkDest
    try { $dest = [IO.Path]::GetFullPath($dest) } catch { Show-CkMessage "La carpeta del kit no es válida: $dest" 'Warning'; return }
    $tools = @($Ids | ForEach-Object { $script:Cat.ById[$_] })
    $warn = @($tools | Where-Object warning)
    $none = @($tools | Where-Object { -not $_.portable -and -not $_.install -or ($Mode -eq 'Portable' -and -not $_.portable) })
    $toKit = @($tools | Where-Object { $Mode -eq 'Install' -and (-not $_.install -or $_.install.type -eq 'page') -and $_.portable -and $_.portable.type -ne 'page' })
    $msg = if ($Mode -eq 'Portable') { "Descargar $($tools.Count) herramienta(s) portables en:`n$dest" } else { "Instalar $($tools.Count) herramienta(s) en este equipo." }
    if ($toKit) { $msg += "`n`n$($toKit.Count) no tienen instalador y se descargarán como portables en la carpeta del kit ($dest): " + (($toKit | Select-Object -First 6 | ForEach-Object name) -join ', ') + $(if ($toKit.Count -gt 6) { '…' } else { '' }) }
    if ($none) { $msg += "`n`n$($none.Count) no tienen versión $(if ($Mode -eq 'Portable') { 'portable' } else { 'instalable' }) y se omitirán: " + (($none | Select-Object -First 6 | ForEach-Object name) -join ', ') + $(if ($none.Count -gt 6) { '…' } else { '' }) }
    if ($warn -and -not $sim) { $msg += "`n`n⚠ $($warn.Count) son ofensivas o intrusivas (" + (($warn | Select-Object -First 5 | ForEach-Object name) -join ', ') + $(if ($warn.Count -gt 5) { '…' } else { '' }) + "). Confirmas que las usarás solo en sistemas propios o con autorización por escrito." }
    if ($Mode -eq 'Install' -and -not $sim) { $msg += "`n`nAlgunos instaladores pedirán permiso de administrador (UAC)." }
    $temp = $Mode -eq 'Install' -and [bool]$script:Ui.ChkTemporary.IsChecked
    if ($temp) {
        $fixed = @($tools | Where-Object { (Test-CkTempPermanent $_) -and -not $script:G.Installed.ContainsKey($_.id) })
        $msg += "`n`nSESIÓN TEMPORAL: lo que se instale ahora se desinstalará al cerrar Eureka_CyberKit."
        if ($fixed) { $msg += " No pueden ser temporales y quedarán instaladas: " + (($fixed | ForEach-Object name) -join ', ') + '.' }
    }
    if ($sim) { $msg = "[SIMULACIÓN: no se cambia nada]`n`n" + $msg }
    if (-not (Confirm-Ck ($msg + "`n`n¿Continuar?"))) { return }
    $script:Ui.TxtLog.Clear()
    Start-CkWorkerSafe -Kind 'batch' -Ids $Ids -Mode $Mode -Destination $dest -Simulate $sim -Temporary ($temp)
}

function Get-CkKitSelection {
    $r = $script:Ui.GridKit.SelectedItem
    if (-not $r) { Show-CkMessage 'Selecciona una herramienta del kit.'; return $null }
    return $r
}

function Open-CkKitTool([string]$Id) {
    if (-not (Test-CkToolFree $Id 'abrirla')) { return }
    $dest = Get-CkDest
    $e = $script:G.Kit[$Id]
    if (-not $e) { return }
    $folder = Join-Path $dest $Id
    if (-not $e.exe) { if (Test-Path $folder) { Start-Process explorer.exe "`"$folder`"" }; return }
    $full = Join-Path $dest $e.exe
    if (-not (Test-Path $full)) { Show-CkMessage "No se encuentra $full" 'Warning'; return }
    $ext = [IO.Path]::GetExtension($full).ToLowerInvariant()
    if ($ext -in '.ps1', '.psm1', '.py') { Start-Process explorer.exe "/select,`"$full`""; return }
    # Herramientas de consola: se abren en una ventana de terminal en su carpeta
    $consoleTools = 'hayabusa', 'chainsaw', 'yara', 'osquery', 'ffuf', 'gobuster', 'nuclei', 'subfinder', 'httpx', 'amass', 'hashcat', 'john', 'capa', 'floss', 'trivy', 'grype', 'syft', 'radare2', 'velociraptor', 'pesieve', 'ytdlp', 'lgpo', 'ligolo', 'sigcheck', 'volatility3', 'depcheck', 'pwsh'
    try {
        if ($consoleTools -contains $Id) { Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList '/k', "echo $($e.name): $(Split-Path $full -Leaf) --help" -WorkingDirectory (Split-Path $full) }
        else { Start-Process -FilePath $full -WorkingDirectory (Split-Path $full) }
    }
    catch { Show-CkMessage "No se pudo abrir: $($_.Exception.Message)" 'Warning' }
}

function Update-CkKit {
    $dest = Get-CkDest
    $script:Ui.TxtKitDest.Text = $dest
    Update-CkKitState
    $list = New-Object 'System.Collections.Generic.List[CyberKit.KitRow]'
    foreach ($e in ($script:G.Kit.Values | Sort-Object name)) {
        $k = New-Object CyberKit.KitRow
        $k.Id = $e.id; $k.Name = $e.name; $k.Version = [string]$e.version
        $k.Date = $(try { ([datetime]$e.date).ToString('dd/MM/yyyy HH:mm') } catch { [string]$e.date })
        $k.Signature = $(if ($e.signature) { [string]$e.signature } else { '—' })
        $k.Exe = $(if ($e.exe) { [string]$e.exe } elseif ($e.howto) { [string]$e.howto } else { '(carpeta)' })
        $folder = Join-Path $dest $e.id
        $k.Size = $(if (Test-Path $folder) { '{0:N0} MB' -f ((Get-ChildItem $folder -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB) } else { 'falta' })
        $list.Add($k)
    }
    $script:Ui.GridKit.ItemsSource = $list
    $free = try { $root = [IO.Path]::GetPathRoot($dest); $d = New-Object IO.DriveInfo $root; ' · {0:N1} GB libres en {1}' -f ($d.AvailableFreeSpace / 1GB), $root } catch { '' }
    $script:Ui.TxtKitInfo.Text = "$($list.Count) herramientas en el kit$free"
}

# ------------------------------------------------------------------ consultas cortas en segundo plano
$script:Queries = New-Object System.Collections.ArrayList

function Start-CkQuery {
    <# Ejecuta $Script en otro runspace con los módulos cargados y llama a $OnDone (resultado, error) al terminar. #>
    param([scriptblock]$Script, [object[]]$Arguments = @(), [scriptblock]$OnDone)
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript("param(`$root, `$cfg, `$a) `$env:CFG_DATA = `$cfg; foreach (`$m in 'Core', 'Catalog', 'Install', 'Portable', 'Recipes', 'Vulns', 'Updates') { Import-Module (Join-Path `$root `"Modules\`$m.psm1`") -Force -DisableNameChecking }; Set-CkLogQueue -Queue (New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]') -Progress @{ Cancel = `$false }; & ([scriptblock]::Create(`$a[0])) @(`$a | Select-Object -Skip 1)")
    [void]$ps.AddArgument($script:Root); [void]$ps.AddArgument($env:CFG_DATA); [void]$ps.AddArgument(@($Script.ToString()) + @($Arguments))
    [void]$script:Queries.Add(@{ PS = $ps; Handle = $ps.BeginInvoke(); OnDone = $OnDone })
}

function Invoke-CkQueriesTick {
    foreach ($q in @($script:Queries)) {
        if (-not $q.Handle.IsCompleted) { continue }
        [void]$script:Queries.Remove($q)
        $res = $null; $err = $null
        try { $res = @($q.PS.EndInvoke($q.Handle)); if ($q.PS.Streams.Error.Count) { $err = $q.PS.Streams.Error[0].ToString() } } catch { $err = $_.Exception.Message }
        $q.PS.Dispose()
        try { & $q.OnDone $res $err } catch { Set-CkStatus "Error: $($_.Exception.Message)" }
    }
}

# ------------------------------------------------------------------ pestaña Actualizaciones

function Update-CkUpdView {
    $items = @(Get-CkPendingUpdates)
    $list = New-Object 'System.Collections.ObjectModel.ObservableCollection[CyberKit.UpdRow]'
    foreach ($it in ($items | Sort-Object @{ e = { -not $_.Critical } }, Name)) {
        $r = New-Object CyberKit.UpdRow
        $r.Id = $it.Id; $r.Kind = $it.Kind; $r.Name = $it.Name; $r.From = $it.From; $r.To = $it.To
        $r.Priority = $(if ($it.Critical) { '⚠ Crítica' } else { 'Normal' }); $r.Reason = $it.Reason; $r.Status = $it.Status
        $r.Size = $(if ($it.Size) { '{0:N1} MB' -f ($it.Size / 1MB) } else { '' }); $r.Notes = $it.Notes
        $r.Selected = ($it.Status -eq 'Descargada')
        $list.Add($r)
    }
    $script:Ui.GridUpdates.ItemsSource = $list
    $dl = @($items | Where-Object Status -eq 'Descargada').Count; $cr = @($items | Where-Object Critical).Count
    $script:Ui.TxtUpdSummary.Text = $(if ($items) { "$($items.Count) actualización(es): $dl descargada(s) esperando, $cr crítica(s)" } else { 'No hay actualizaciones pendientes.' })
    $script:Ui.NavUpdates.Content = $(if ($dl) { "Actualizaciones ($dl)" } else { 'Actualizaciones' })
}

function Start-CkDownloadWorker($Items) {
    <# Descarga en segundo plano las actualizaciones normales; quedan esperando en la pestaña Actualizaciones. #>
    if ($script:U.Dl -or -not $Items) { return }
    $sync = [hashtable]::Synchronized(@{ Log = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'; Percent = 0; Text = ''; Cancel = $false; Overall = 0; Item = '' })
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
            param($root, $cfg, $sync, $ids)
            $env:CFG_DATA = $cfg
            foreach ($m in 'Core', 'Catalog', 'Install', 'Portable', 'Recipes', 'Vulns', 'Updates') { Import-Module (Join-Path $root "Modules\$m.psm1") -Force -DisableNameChecking }
            Set-CkLogQueue -Queue $sync.Log -Progress $sync
            $cat = Get-CkCatalog
            foreach ($id in $ids) {
                if ($sync.Cancel) { break }
                $it = Get-CkPendingUpdates | Where-Object { "$($_.Id)|$($_.Kind)" -eq $id } | Select-Object -First 1
                if (-not $it) { continue }
                $it.Status = 'Descargando…'; Set-CkPendingUpdate $it
                try { $it = Save-CkUpdateDownload -Catalog $cat -Item $it } catch { $it.Status = 'Error'; $it.Detail = $_.Exception.Message; Write-CkLog "$($it.Name): $($_.Exception.Message)" WARN }
                Set-CkPendingUpdate $it
            }
        })
    foreach ($a in @($script:Root, $env:CFG_DATA, $sync, [string[]]@($Items | ForEach-Object { "$($_.Id)|$($_.Kind)" }))) { [void]$ps.AddArgument($a) }
    $script:U.Dl = @{ PS = $ps; Handle = $ps.BeginInvoke(); Sync = $sync; Count = @($Items).Count }
    Set-CkUpdInfo ("⬇ Descargando {0} actualización(es) normal(es) para que decidas cuándo instalarlas" -f @($Items).Count)
}

function Invoke-CkDownloadTick {
    $d = $script:U.Dl
    if (-not $d) { return }
    $line = $null
    while ($d.Sync.Log.TryDequeue([ref]$line)) { Add-CkLogLine $line }
    if (-not $d.Handle.IsCompleted) { return }
    $script:U.Dl = $null
    try { [void]$d.PS.EndInvoke($d.Handle) } catch { }
    $d.PS.Dispose()
    if ($script:Ui.ViewUpdates.Visibility -eq 'Visible') { Update-CkUpdView } else { Update-CkUpdView }
    $n = @(Get-CkPendingUpdates | Where-Object Status -eq 'Descargada').Count
    if ($n) { Set-CkUpdInfo ("⬇ {0} actualización(es) descargada(s) esperan tu decisión (pestaña Actualizaciones)" -f $n) 60 }
}

function Invoke-CkUpdInstall([string[]]$Keys) {
    if (-not $Keys) { Show-CkMessage 'Marca las actualizaciones que quieres instalar.'; return }
    if (-not (Confirm-Ck ("¿Instalar ahora {0} actualización(es)? Se usan las descargas ya verificadas y se instalan en silencio." -f $Keys.Count))) { return }
    $script:Ui.TxtLog.Clear()
    Start-CkWorkerSafe -Kind 'updinstall' -Ids $Keys
}

# ------------------------------------------------------------------ pestaña Vulnerabilidades

function Update-CkVulnLinks([string]$Query) {
    $p = $script:Ui.PnlVulnLinks
    $p.Children.Clear()
    foreach ($l in (Get-CkVulnLinks -Query $Query)) {
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $l.Name; $b.Tag = $l.Url; $b.ToolTip = $l.Url; $b.Margin = '0,0,6,6'
        $b.Add_Click({ param($s) Open-CkUrl ([string]$s.Tag) })
        [void]$p.Children.Add($b)
    }
}

function Show-CkVulnView {
    if (-not $script:VulnInit) {
        $script:VulnInit = $true
        Update-CkVulnLinks ''
        $list = New-Object 'System.Collections.Generic.List[CyberKit.KbRow]'
        foreach ($k in (Get-CkInstalledKbs)) { $r = New-Object CyberKit.KbRow; $r.Id = $k.Id; $r.Date = $k.Date; $r.Type = $k.Type; $list.Add($r) }
        $script:Ui.GridKbs.ItemsSource = $list
        $script:Ui.TxtKbResult.Text = $(if ($list.Count) { "$($list.Count) actualizaciones de Windows instaladas; la más reciente es $($list[0].Id) ($($list[0].Date))." } else { 'No se han podido leer las actualizaciones instaladas.' })
    }
}

function Invoke-CkVulnLookup {
    $q = $script:Ui.TxtVulnQuery.Text.Trim().ToUpperInvariant() -replace '\s', ''
    if (-not $q) { return }
    if ($q -match '^\d{6,8}$') { $q = "KB$q" }
    $script:Ui.TxtVulnQuery.Text = $q
    Update-CkVulnLinks $q
    $box = $script:Ui.TxtVulnResult
    if ($q -match '^CVE-\d{4}-\d{4,}$') {
        $box.Text = "Consultando $q en NVD, CISA KEV y FIRST EPSS…"
        Start-CkQuery -Script { param($c) Get-CkCveDetail $c } -Arguments @($q) -OnDone {
            param($res, $err)
            $d = @($res) | Where-Object { $_ -and $_.PSObject.Properties['Id'] } | Select-Object -First 1
            if ($err -and -not $d) { $script:Ui.TxtVulnResult.Text = "No se pudo consultar: $err"; return }
            if (-not $d) { $script:Ui.TxtVulnResult.Text = 'NVD no tiene ese CVE (puede estar reservado o pendiente de publicar).'; return }
            $script:Ui.TxtVulnResult.Text = (@(
                    "$($d.Id) · gravedad $($d.Severity) $(if ($d.Score) { $d.Score }) · publicado $($d.Published)"
                    $(if ($d.Kev) { "⚠ EXPLOTADA ACTIVAMENTE (CISA KEV). $($d.KevInfo)" } else { 'No figura en el catálogo KEV de vulnerabilidades explotadas activamente.' })
                    $(if ($null -ne $d.Epss) { 'EPSS: {0:P2} de probabilidad de explotación en los próximos 30 días.' -f $d.Epss } else { 'EPSS: sin dato.' })
                    $(if ($d.Cwe) { "Debilidad: $($d.Cwe)" })
                    ''
                    $d.Description
                    ''
                    'Referencias:'
                ) + @($d.References | ForEach-Object { "  $_" })) -join "`r`n"
        }
    }
    elseif ($q -match '^KB\d{6,8}$') {
        $hit = @(Get-CkInstalledKbs | Where-Object Id -eq $q)
        $box.Text = $(if ($hit) { "$q está INSTALADA en este equipo ($($hit[0].Date))." } else { "$q NO aparece entre las actualizaciones instaladas. Búscala en el Catálogo de Microsoft Update (botón de arriba) o en Windows Update." })
    }
    else { $box.Text = "Pulsa un repositorio para buscar «$q». Para la ficha completa aquí mismo, escribe un identificador CVE." }
}

function Complete-CkVulnScan($Rows, $Extra) {
    $list = New-Object 'System.Collections.Generic.List[CyberKit.VulnRow]'
    foreach ($x in ($Rows | Sort-Object @{ e = { -$_.InKev } }, @{ e = { -$_.Count } })) {
        $r = New-Object CyberKit.VulnRow
        $r.Name = $x.Name; $r.Where = $x.Where; $r.Version = $x.Version; $r.Count = $x.Count; $r.Max = $x.Max; $r.InKev = $x.InKev; $r.KevProduct = $x.KevProduct; $r.Top = $x.Top; $r.Verdict = $x.Verdict
        $list.Add($r)
    }
    $script:Ui.GridVulns.ItemsSource = $list
    $bad = @($Rows | Where-Object { $_.Count -gt 0 }).Count; $kev = @($Rows | Where-Object { $_.InKev -gt 0 }).Count
    $script:Ui.TxtVulnSummary.Text = "Revisadas $($Rows.Count) versiones: $bad con vulnerabilidades publicadas, $kev con alguna explotada activamente. $(Get-Date -Format 'dd/MM/yyyy HH:mm')"
    $script:Ui.TxtVulnExtra.Text = $Extra
    Set-CkStatus $script:Ui.TxtVulnSummary.Text
}


# ------------------------------------------------------------------ idioma

function Update-CkSearchText {
    # El buscador también encuentra por la categoría traducida
    foreach ($r in $script:Rows) { $t = $script:Cat.ById[$r.Id]; $r.Search = (@($t.name, $t.category, (T $t.category), $t.description, $t.id) -join ' ') }
}

function Set-CkLanguage([Parameter(Mandatory)][string]$Code) {
    [CyberKit.I18n]::Lang = $Code
    Update-CkI18nTree
    foreach ($n in 'CmbCategory', 'CmbFilter') { foreach ($i in $script:Ui[$n].Items) { $i.Content = T $i.Uid }; $s = $script:Ui[$n].SelectedIndex; $script:Ui[$n].SelectedIndex = -1; $script:Ui[$n].SelectedIndex = $s }
    foreach ($x in $script:Cat.Profiles) {
        if ($script:NavButtons.ContainsKey($x.id)) { $script:NavButtons[$x.id].Content.Text = T $x.name; $script:NavButtons[$x.id].ToolTip = T $x.description }
        foreach ($cb in $script:Ui.PnlWelcome.Children) { if ($cb.Tag -eq $x.id) { $cb.Content = T $x.name; $cb.ToolTip = T $x.description } }
    }
    Update-CkSearchText
    if ($script:Ui.ViewVms.Visibility -eq 'Visible') { Update-CkVmView } else { $script:Ui.LstVms.Items.Clear() }
    Save-CkUiPrefs
}

# ------------------------------------------------------------------ ventana

function Show-CkGui {
    param([Parameter(Mandatory)]$Catalog)
    $script:Cat = $Catalog
    $script:Root = Get-CkRoot
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
    if (-not ('CyberKit.ToolRow' -as [type])) {
        # Compilado en memoria: Smart App Control bloquea las DLL sin firmar creadas en disco
        Add-Type -Path (Join-Path $script:Root 'UI\Rows.cs') -ReferencedAssemblies 'System', 'PresentationFramework', 'PresentationCore', 'WindowsBase', 'System.Xaml' -ErrorAction Stop
    }
    if (-not [System.Windows.Application]::Current) { [void](New-Object System.Windows.Application) }
    [System.Windows.Application]::Current.ShutdownMode = 'OnExplicitShutdown'
    $theme = [Windows.Markup.XamlReader]::Parse((Get-Content (Join-Path $script:Root 'UI\Theme.xaml') -Raw -Encoding UTF8))
    [System.Windows.Application]::Current.Resources.MergedDictionaries.Add($theme)

    [xml]$x = Get-Content (Join-Path $script:Root 'UI\MainWindow.xaml') -Raw -Encoding UTF8
    $win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
    $script:Ui.Window = $win
    foreach ($n in $x.SelectNodes('//*[@*[local-name()="Name"]]')) {
        $name = ($n.Attributes | Where-Object LocalName -eq 'Name' | Select-Object -First 1).Value
        $el = $win.FindName($name)
        if ($null -ne $el) { $script:Ui[$name] = $el }
    }
    $u = $script:Ui
    $prefs = Get-CkPrefs
    # Idioma: se registran los textos originales antes de que el código los cambie; después se traducen solos
    Import-CkTranslations $script:Root
    $code = if ($prefs.Language) { [string]$prefs.Language } else { Get-CkDefaultLanguage }
    if (-not @($script:Languages | Where-Object Code -eq $code)) { $code = 'es' }
    [CyberKit.I18n]::Lang = $code
    $script:I18n.Converter = New-Object CyberKit.TrConverter
    Register-CkI18nTree $win @('TxtUpdNotes', 'TxtVmResults', 'TxtVulnResult')
    Update-CkI18nTree
    foreach ($l in $script:Languages) { $i = New-Object System.Windows.Controls.ComboBoxItem; $i.Content = $l.Name; $i.Tag = $l.Code; [void]$u.CmbLang.Items.Add($i); if ($l.Code -eq $code) { $u.CmbLang.SelectedItem = $i } }
    $u.CmbLang.Add_SelectionChanged({ $l = $script:Ui.CmbLang.SelectedItem; if ($l -and [string]$l.Tag -ne [CyberKit.I18n]::Lang) { Set-CkLanguage ([string]$l.Tag) } })
    $ico = Join-Path $script:Root 'UI\cyberkit.ico'
    if (Test-Path $ico) { try { $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $ico)) } catch { } }
    $verText = "v$(Get-CkVersion) · $(@($Catalog.Tools).Count) herramientas · $(if (Test-CkInstalled) { 'instalado' } elseif ($env:CFG_DATA) { 'portable' } else { 'carpeta' })"
    # Firma de la propia aplicación: se comprueba el script principal (lo que ejecuta PowerShell)
    $selfSig = try { Get-AuthenticodeSignature (Join-Path $script:Root 'Eureka_CyberKit.ps1') } catch { $null }
    $u.TxtVersion.Text = $verText + $(if ($selfSig -and $selfSig.Status -eq 'Valid') { ' · firmado por ' + ($selfSig.SignerCertificate.Subject -replace '^CN="?([^",]+).*', '$1') } elseif ($selfSig -and $selfSig.Status -ne 'NotSigned') { ' · ⚠ firma no válida' } else { ' · sin firmar' })
    $u.TxtVersion.ToolTip = $(if ($selfSig -and $selfSig.Status -eq 'Valid') { "Código firmado y sin modificar desde su publicación ($($selfSig.SignerCertificate.Subject))." } elseif ($selfSig -and $selfSig.Status -ne 'NotSigned') { "La firma del código no es válida ($($selfSig.Status)): vuelve a descargar Eureka_CyberKit de su web oficial." } else { 'Esta copia no está firmada digitalmente. Las versiones publicadas se firman para que Windows confíe en ellas.' })
    $u.TxtHelpPaths.Text = "Datos y preferencias: $(Get-CkDataRoot)`nRegistro de actividad: $(Get-CkFolder Registros)"

    $u.TxtDest.Text = $prefs.Destination
    $u.ChkSimulate.IsChecked = [bool]$prefs.Simulate
    if ($prefs.Mode -eq 'Portable') { $u.RadPortable.IsChecked = $true } else { $u.RadInstall.IsChecked = $true }
    $u.TxtDest.IsEnabled = [bool]$u.RadPortable.IsChecked

    foreach ($f in @(@('Todas', 'all'), @('Solo instalables', 'install'), @('Solo con descarga portable', 'portable'), @('Aún no instaladas ni en el kit', 'missing'), @('Ofensivas o con aviso ⚠', 'warn'))) { [void]$u.CmbFilter.Items.Add((New-CkItem $f[0] $f[1])) }
    $u.CmbFilter.SelectedIndex = 0

    Initialize-CkRows
    Update-CkSearchText
    Set-CkTheme $prefs.Theme

    # Menú: solo el perfil de la sesión; los demás se eligen en «Cambiar de perfil…»
    $u.BtnSaveCustom.Add_Click({
            $ids = @($script:Rows | Where-Object Selected | ForEach-Object Id)
            if (-not $ids.Count) { Show-CkMessage 'Marca primero las herramientas que quieres en tu perfil.'; return }
            Save-CkCustomProfile -Ids $ids
            (Get-CkProfile -Catalog $script:Cat -Id 'custom').recommended = $ids
            Show-CkProfile 'custom'
            Set-CkStatus ("Tu perfil personalizado tiene {0} herramienta(s). Se marcarán solas cuando lo elijas." -f $ids.Count)
        })
    $u.NavAll.Add_Checked({ Show-CkProfile '*' })
    $u.BtnDetError.Add_Click({ $r = $script:Ui.GridTools.SelectedItem; if ($r) { try { Show-CkErrorDetail $r.Id } catch { Add-CkLogLine ("ERROR: no se pudo abrir el detalle del error: " + $_.Exception.Message) } } })
    # Red de seguridad: un error inesperado en cualquier botón se registra y se explica sin cerrar la aplicación
    [System.Windows.Application]::Current.Add_DispatcherUnhandledException({
            param($s, $ev)
            $ev.Handled = $true
            $msg = $ev.Exception.Message
            try { Write-CkLog ("Error inesperado en la interfaz: $msg") ERROR } catch { }
            try { Add-CkLogLine ("ERROR inesperado: $msg (la aplicación sigue funcionando; detalle en el registro)"); Set-CkStatus 'Ha ocurrido un error inesperado; la aplicación sigue funcionando. Detalle en el registro.' } catch { }
        })
    $u.NavWelcome.Add_Checked({ Show-CkWelcome })
    $u.BtnWelcomeGo.Add_Click({ try { Select-CkWelcomeProfile } catch { Show-CkMessage "No se pudo empezar la sesión: $($_.Exception.Message) ($($_.InvocationInfo.ScriptLineNumber))" 'Error' } })
    $u.BtnWelcomeAll.Add_Click({ $script:Ui.NavAll.IsChecked = $true })
    $u.ChkAutoUpdate.IsChecked = ($prefs.AutoUpdate -ne $false)
    $u.ChkWelcomeAsk.IsChecked = ($prefs.AskProfile -ne $false)
    $u.ChkAutoUpdate.Add_Checked({ Start-CkUpdateCheck })
    $u.NavKit.Add_Checked({ Show-CkView 'kit' })
    $u.NavHelp.Add_Checked({ Show-CkView 'help' })
    $u.NavUpdates.Add_Checked({ Show-CkView 'updates' })
    $u.NavVulns.Add_Checked({ Show-CkView 'vulns' })
    $u.NavVerify.Add_Checked({ Show-CkView 'verify' })
    $u.NavVms.Add_Checked({ Show-CkView 'vms' })
    $u.BtnVmCreate.Add_Click({
            $b = $script:Ui.CmbVmBackend.SelectedItem; if (-not $b) { return }
            $be = @($script:G.VmBackends | Where-Object Id -eq $b.Tag)[0]
            if (-not $be.Available) { Show-CkMessage "$($be.Name) no está disponible: $($be.Detail)" 'Warning'; return }
            if (-not (Confirm-Ck ("⚠ Kali Linux incluye herramientas ofensivas. Úsalas solo en sistemas propios o con autorización por escrito.`n`nSe descargará la imagen oficial (3-4 GB, unos 15-25 GB al descomprimir), se verificará y se creará la máquina con {0}, con la red desconectada hasta que cambies la contraseña por defecto.`n`n¿Tienes autorización y quieres continuar?" -f $be.Name) 'Warning')) { return }
            Start-CkWorker -Kind 'vmcreate' -Ids @([string]$b.Tag)
        })
    $u.BtnVmStart.Add_Click({ Invoke-CkVmAction { param($n) Start-CkVm $n } })
    $u.BtnVmStop.Add_Click({ Invoke-CkVmAction { param($n) Stop-CkVm $n } })
    $u.BtnVmClean.Add_Click({ Invoke-CkVmAction { param($n) if (Confirm-Ck "Se descartará todo lo hecho dentro de $n desde que se creó (los Resultados del equipo se conservan). ¿Volver al estado limpio?" 'Warning') { Restore-CkVmClean $n } } })
    $u.BtnVmNet.Add_Click({ Invoke-CkVmAction { param($n) if (Confirm-Ck "¿Has cambiado ya la contraseña de kali dentro de $n (orden passwd)? Con la contraseña por defecto, cualquiera en la red podría entrar." 'Question') { Enable-CkVmNetwork $n } } })
    $u.BtnVmFolder.Add_Click({ Invoke-CkVmAction { param($n) Start-Process explorer.exe (@(Get-CkVms | Where-Object Name -eq $n)[0].Folder) } })
    $u.BtnVmResults.Add_Click({ Invoke-CkVmAction { param($n) $script:Ui.TxtVmResults.Text = (@(Get-CkVmResults $n | ForEach-Object { '{0:dd/MM HH:mm}  {1,10:N0} B  {2}  {3}' -f $_.Modified, $_.Size, $_.Sha256, $_.File }) -join "`r`n"); if (-not $script:Ui.TxtVmResults.Text) { $script:Ui.TxtVmResults.Text = 'Todavía no hay resultados. Dentro de Kali, guárdalos en la carpeta compartida «resultados».' } } })
    $u.BtnVmRefresh.Add_Click({ Update-CkVmView -Refresh })
    $u.BtnVmDelete.Add_Click({ Invoke-CkVmAction { param($n) if (Confirm-Ck "Se borrará la máquina $n y su disco (no se puede deshacer). Evidencias y Resultados se conservan en el equipo. ¿Borrar?" 'Warning') { Remove-CkVm $n } } })
    $u.BtnVerRun.Add_Click({ Start-CkVerify })
    $u.BtnVerBrowse.Add_Click({
            $d = New-Object Microsoft.Win32.OpenFileDialog; $d.Title = T 'Archivo descargado que quieres verificar'
            if ($d.ShowDialog($script:Ui.Window)) { $script:Ui.TxtVerPath.Text = $d.FileName }
        })
    $u.ViewVerify.Add_PreviewDragOver({ param($s, $e) $e.Effects = 'Copy'; $e.Handled = $true })
    $u.ViewVerify.Add_Drop({ param($s, $e) $fs = $e.Data.GetData('FileDrop'); if ($fs) { $script:Ui.TxtVerPath.Text = @($fs)[0]; Start-CkVerify } })
    $u.BtnVerVT.Add_Click({ if ($script:G.VerSha) { Open-CkUrl "https://www.virustotal.com/gui/file/$($script:G.VerSha)" } })
    $u.BtnVerFP.Add_Click({ Open-CkUrl 'https://www.microsoft.com/wdsi/filesubmission' })
    $u.BtnVerQuarantine.Add_Click({ Start-Process 'windowsdefender://threathistory' })

    # Pestaña Actualizaciones
    $u.BtnUpdCheck.Add_Click({ if ($script:U.Check -or $script:U.Job) { Show-CkMessage 'Ya hay una búsqueda o actualización en marcha.' } else { Start-CkUpdateCheck -Force } })
    $u.BtnUpdInstallSel.Add_Click({ Invoke-CkUpdInstall @($script:Ui.GridUpdates.ItemsSource | Where-Object Selected | ForEach-Object { "$($_.Id)|$($_.Kind)" }) })
    $u.BtnUpdInstallAll.Add_Click({ Invoke-CkUpdInstall @($script:Ui.GridUpdates.ItemsSource | Where-Object { $_.Status -in 'Descargada', 'Pospuesta', 'Pendiente de descarga', 'Error' } | ForEach-Object { "$($_.Id)|$($_.Kind)" }) })
    $u.BtnUpdPostpone.Add_Click({
            $sel = @($script:Ui.GridUpdates.ItemsSource | Where-Object Selected)
            if (-not $sel) { Show-CkMessage 'Marca las actualizaciones que quieres posponer.'; return }
            foreach ($r in $sel) { $it = Get-CkPendingUpdates | Where-Object { $_.Id -eq $r.Id -and $_.Kind -eq $r.Kind } | Select-Object -First 1; if ($it) { $it.Status = 'Pospuesta'; Set-CkPendingUpdate $it } }
            Update-CkUpdView
        })
    $u.GridUpdates.Add_SelectionChanged({
            $r = $script:Ui.GridUpdates.SelectedItem
            $script:Ui.TxtUpdNotes.Text = $(if ($r) { "$($r.Name) $($r.From) → $($r.To) · $($r.Priority) · $($r.Reason)`r`n`r`n$(if ($r.Notes) { $r.Notes } else { 'El fabricante no publica notas de la versión en winget/GitHub.' })" } else { '' })
        })

    # Pestaña Vulnerabilidades y parches
    $u.BtnVulnLookup.Add_Click({ Invoke-CkVulnLookup })
    $u.TxtVulnQuery.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { Invoke-CkVulnLookup } })
    $u.BtnVulnScan.Add_Click({
            if (-not (Confirm-Ck "Se consultarán en NVD (NIST) las versiones de las herramientas instaladas y del kit. Sin clave de API, NVD permite una consulta cada ~6 s, así que puede tardar unos minutos. Solo se envían nombre de producto y versión.`n`n¿Empezar?")) { return }
            $script:Ui.TxtVulnSummary.Text = 'Revisando… (puedes seguir el avance en la barra inferior)'
            Start-CkWorkerSafe -Kind 'vulnscan' -Destination (Get-CkDest)
        })
    $u.BtnKbCheck.Add_Click({ $script:Ui.TxtVulnQuery.Text = $script:Ui.TxtKbQuery.Text; Invoke-CkVulnLookup; $script:Ui.TxtKbResult.Text = $script:Ui.TxtVulnResult.Text })
    $u.BtnWinUpdate.Add_Click({ Start-Process 'ms-settings:windowsupdate' })

    # Filtros y selección
    $u.TxtSearch.Add_TextChanged({ Update-CkFilter })
    $u.CmbCategory.Add_SelectionChanged({ if ($script:Ui.CmbCategory.SelectedItem) { Update-CkFilter } })
    $u.CmbFilter.Add_SelectionChanged({ if ($script:Rows) { Update-CkFilter } })
    $u.GridTools.Add_SelectionChanged({ Update-CkDetail })
    $u.BtnRecommended.Add_Click({
            if ($script:G.Profile -eq '*') { Set-CkStatus 'Elige un perfil para marcar sus recomendadas.'; return }
            $rec = @((Get-CkProfile -Catalog $script:Cat -Id $script:G.Profile).recommended)
            foreach ($r in $script:Rows) { if ($rec -contains $r.Id) { $r.Selected = $true } }
        })
    $u.BtnAll.Add_Click({ foreach ($r in $script:Rows) { if ($r.Visible) { $r.Selected = $true } } })
    $u.BtnNone.Add_Click({ foreach ($r in $script:Rows) { $r.Selected = $false } })

    # Modo y destino
    $modeChanged = { $script:Ui.TxtDest.IsEnabled = [bool]$script:Ui.RadPortable.IsChecked; Update-CkCount }
    $u.RadInstall.Add_Checked($modeChanged)
    $u.RadPortable.Add_Checked($modeChanged)
    $u.BtnBrowse.Add_Click({ $f = Select-CkFolder (Get-CkDest); if ($f) { $script:Ui.TxtDest.Text = $f; $script:Ui.RadPortable.IsChecked = $true; Update-CkKitState } })
    $u.TxtDest.Add_LostFocus({ Update-CkKitState })

    # Acciones
    $u.BtnRun.Add_Click({
            $ids = @($script:Rows | Where-Object Selected | ForEach-Object Id)
            Invoke-CkRun $ids $(if ($script:Ui.RadPortable.IsChecked) { 'Portable' } else { 'Install' })
        })
    $u.BtnCancel.Add_Click({
            $q = $script:G.Queue.Count; $script:G.Queue.Clear()
            foreach ($o in @($script:G.Jobs)) { $o.Sync.Cancel = $true }
            Update-CkJobsInfo
            Set-CkStatus ("Cancelando {0} tarea(s) al terminar su paso actual{1}…" -f $script:G.Jobs.Count, $(if ($q) { "; $q en cola descartada(s)" } else { '' }))
        })
    $u.BtnRefresh.Add_Click({ Start-CkStateScan })
    $u.BtnUpdateAll.Add_Click({
            if (-not $script:G.Installed.Count) { Show-CkMessage 'Todavía no se ha detectado ninguna herramienta del catálogo instalada (o la detección no ha terminado).'; return }
            if (Confirm-Ck ("Buscar y aplicar actualizaciones de las {0} herramientas del catálogo instaladas en este equipo?" -f $script:G.Installed.Count)) {
                $script:Ui.TxtLog.Clear(); Start-CkWorkerSafe -Kind 'update' -Simulate ([bool]$script:Ui.ChkSimulate.IsChecked)
            }
        })
    $u.BtnExport.Add_Click({
            $rows = @($script:Rows | Where-Object Visible | ForEach-Object {
                    $t = $script:Cat.ById[$_.Id]
                    [pscustomobject]@{ Herramienta = $t.name; Id = $t.id; Categoria = $t.category; Licencia = $t.license; Instalable = $_.InstallText; Portable = $_.PortableText; Estado = $_.State; Web = $t.homepage; Aviso = [string]$t.warning; Descripcion = $t.description }
                })
            $d = New-Object Microsoft.Win32.SaveFileDialog
            $d.InitialDirectory = Get-CkFolder Exportaciones
            $d.FileName = "Eureka_CyberKit-$($script:G.Profile -replace '\*','todas')-$((Get-Date).ToString('yyyyMMdd')).csv"; $d.Filter = 'CSV (*.csv)|*.csv'
            if ($d.ShowDialog($script:Ui.Window)) {
                $rows | Export-Csv -Path $d.FileName -NoTypeInformation -Encoding UTF8 -Delimiter ';'
                Set-CkStatus "Exportado: $($d.FileName)"
            }
        })

    # Detalle
    $u.BtnDetWeb.Add_Click({ $r = $script:Ui.GridTools.SelectedItem; if ($r) { Open-CkUrl $script:Cat.ById[$r.Id].homepage } })
    $u.BtnDetOpen.Add_Click({
            $r = $script:Ui.GridTools.SelectedItem; if (-not $r) { return }
            $t = $script:Cat.ById[$r.Id]
            if ($t.install -and $t.install.type -in 'recipe', 'wsldistro', 'wslapt' -and $script:G.Installed.ContainsKey($r.Id)) { if (Test-CkToolFree $r.Id 'abrirla') { Open-CkRecipe -Tool $t } }
            else { Open-CkKitTool $r.Id }
        })
    $u.BtnDetInstall.Add_Click({ $r = $script:Ui.GridTools.SelectedItem; if ($r -and (Test-CkToolFree $r.Id 'instalarla')) { Invoke-CkRun @($r.Id) 'Install' } })
    $u.BtnDetPortable.Add_Click({ $r = $script:Ui.GridTools.SelectedItem; if ($r -and (Test-CkToolFree $r.Id 'descargarla')) { Invoke-CkRun @($r.Id) 'Portable' } })
    $u.BtnDetUninstall.Add_Click({
            $r = $script:Ui.GridTools.SelectedItem
            if ($r -and (Test-CkToolFree $r.Id 'desinstalarla') -and (Confirm-Ck $(if ($r.Id -eq 'kali') { '¿Eliminar Kali Linux de WSL? Se borrará TODO lo que haya dentro (herramientas y archivos). No se puede deshacer.' } else { "¿Desinstalar $($r.Name) de este equipo?" }) 'Warning')) { $script:Ui.TxtLog.Clear(); Start-CkWorkerSafe -Kind 'uninstall' -Ids @($r.Id) -Simulate ([bool]$script:Ui.ChkSimulate.IsChecked) }
        })

    # Kit portable
    $u.BtnKitRefresh.Add_Click({ Update-CkKit })
    $u.BtnKitBrowse.Add_Click({ $f = Select-CkFolder (Get-CkDest); if ($f) { $script:Ui.TxtDest.Text = $f; Update-CkKit } })
    $u.GridKit.Add_MouseDoubleClick({ $r = $script:Ui.GridKit.SelectedItem; if ($r) { Open-CkKitTool $r.Id } })
    $u.BtnKitOpen.Add_Click({ $r = Get-CkKitSelection; if ($r) { Open-CkKitTool $r.Id } })
    $u.BtnKitFolder.Add_Click({ $r = Get-CkKitSelection; if ($r) { $f = Join-Path (Get-CkDest) $r.Id; if (Test-Path $f) { Start-Process explorer.exe "`"$f`"" } } })
    $u.BtnKitUpdate.Add_Click({ $r = Get-CkKitSelection; if ($r) { $script:Ui.TxtLog.Clear(); Start-CkWorkerSafe -Kind 'batch' -Ids @($r.Id) -Mode 'Portable' -Destination (Get-CkDest); Show-CkToolsNav } })
    $u.BtnKitUpdateAll.Add_Click({
            $ids = @($script:G.Kit.Keys)
            if (-not $ids) { Show-CkMessage 'El kit está vacío.'; return }
            if (Confirm-Ck ("¿Descargar de nuevo la última versión de las {0} herramientas del kit?" -f $ids.Count)) { $script:Ui.TxtLog.Clear(); Start-CkWorkerSafe -Kind 'batch' -Ids $ids -Mode 'Portable' -Destination (Get-CkDest); Show-CkToolsNav }
        })
    $u.BtnKitIndex.Add_Click({
            try { $f = New-CkPortableIndex -Destination (Get-CkDest) -Catalog $script:Cat; Start-Process $f } catch { Show-CkMessage $_.Exception.Message 'Warning' }
        })
    $u.BtnKitRemove.Add_Click({
            $r = Get-CkKitSelection
            if ($r -and (Test-CkToolFree $r.Id 'quitarla del kit') -and (Confirm-Ck "¿Quitar $($r.Name) del kit? Se borrará la carpeta $(Join-Path (Get-CkDest) $r.Id)." 'Warning')) {
                try { Remove-CkPortable -Destination (Get-CkDest) -Id $r.Id; [void](New-CkPortableIndex -Destination (Get-CkDest) -Catalog $script:Cat); Update-CkKit; Set-CkStatus "$($r.Name) quitada del kit." }
                catch { Show-CkMessage $_.Exception.Message 'Warning' }
            }
        })

    # Cabecera
    $u.BtnTheme.Add_Click({ $next = @{ System = 'Light'; Light = 'Dark'; Dark = 'System' }[$script:G.Theme]; Set-CkTheme $next })
    $u.BtnSandbox.Add_Click({ Open-CkSandbox })
    $u.BtnUsbWinPE.Add_Click({ Start-CkUsbWizard 'Crear-USB-WindowsPE.ps1' 'Windows PE' })
    $u.BtnUsbKali.Add_Click({ Start-CkUsbWizard 'Crear-USB-KaliLive.ps1' 'Kali Live' })
    $u.BtnDocs.Add_Click({ $f = Join-Path $script:Root 'Docs\Manual-de-uso-e-instalacion.html'; if (Test-Path $f) { Start-Process $f } else { Show-CkMessage 'No se encuentra la carpeta Docs junto al programa.' 'Warning' } })
    $u.ChkTemporary.Add_Checked({ Set-CkStatus 'Sesión temporal activada: lo que instales ahora se desinstalará al cerrar.' })
    $u.BtnData.Add_Click({ Start-Process explorer.exe "`"$(Get-CkDataRoot)`"" })

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $timer.Add_Tick({ try { Invoke-CkTick } catch { Set-CkStatus ("Error: " + $_.Exception.Message) } })
    $timer.Start()

    $win.Add_SourceInitialized({ Set-CkTheme $script:G.Theme })
    $win.Add_ContentRendered({
            Update-CkTempInfo
            $tmp = @(Get-CkTempItems)
            if ($tmp -and (Confirm-Ck ("Quedaron {0} instalación(es) temporal(es) de una sesión anterior que no se cerró bien:`n`n{1}`n`n¿Quitarlas ahora?" -f $tmp.Count, (($tmp | ForEach-Object { '• ' + $_.name }) -join "`n")))) { [void](Start-CkTempCleanup $false) }
        })
    $win.Add_Closing({
            param($s, $e)
            if ($script:G.ForceClose) { if ($script:U.Job) { $script:U.Job.Sync.Cancel = $true }; Save-CkUiPrefs; return }
            $tmp = @(Get-CkTempItems)
            if ($tmp -and -not $script:G.Busy -and -not $script:G.CloseAfter) {
                $est = ($tmp | ForEach-Object { Get-CkTempEstimate $_ } | Measure-Object -Sum).Sum
                $ans = [System.Windows.MessageBox]::Show($script:Ui.Window, (T ("Instalaste {0} herramienta(s) en modo temporal:`n`n{1}`n`nSí: quitarlas ahora y cerrar (tiempo estimado {2}; algunos desinstaladores pueden pedir permiso de administrador).`nNo: conservarlas instaladas y cerrar.`nCancelar: seguir usando Eureka_CyberKit." -f $tmp.Count, (($tmp | ForEach-Object { '• ' + $_.name }) -join "`n"), (Format-CkDuration $est))), 'Eureka_CyberKit', 'YesNoCancel', 'Question')
                if ($ans -eq 'Cancel') { $e.Cancel = $true; return }
                if ($ans -eq 'Yes') { $e.Cancel = $true; [void](Start-CkTempCleanup $true); return }
                Clear-CkTempItems
            }
            if (($script:G.Busy -or $script:G.Queue.Count) -and -not (Confirm-Ck ("Hay {0} tarea(s) en marcha y {1} en cola. ¿Cerrar de todos modos? (lo que se esté instalando puede quedar a medias)" -f $script:G.Jobs.Count, $script:G.Queue.Count) 'Warning')) { $e.Cancel = $true; return }
            if ($script:U.Job) {
                $now = Get-CkUpdEta $script:U.Job.Sync.CurrentId
                if (-not (Confirm-Ck ("Se está actualizando {0} (quedan {1}). Si cierras ahora se interrumpirá y quedará pendiente para la próxima vez. ¿Cerrar?" -f $script:Cat.ById[$script:U.Job.Sync.CurrentId].name, $(if ($now) { Format-CkDuration $now.Seconds } else { 'unos segundos' })) 'Warning')) { $e.Cancel = $true; return }
                $script:U.Job.Sync.Cancel = $true
            }
            $script:G.Queue.Clear(); foreach ($o in @($script:G.Jobs)) { $o.Sync.Cancel = $true }
            Save-CkUiPrefs
        })
    $win.Add_Closed({ $timer.Stop(); [System.Windows.Application]::Current.Shutdown() })

    $valid = @($Catalog.Profiles | ForEach-Object id)
    $start = if ($prefs.Profile -and $valid -contains [string]$prefs.Profile) { [string]$prefs.Profile } else { 'blue' }
    $sess = @(([string]$(if ($prefs.PSObject.Properties['Profiles']) { $prefs.Profiles } else { '' })) -split ',' | Where-Object { $valid -contains $_ })
    if ($sess -notcontains $start -and $start -ne '*') { $sess = @($start) + $sess }
    $script:G.Session = @($sess | Where-Object { $_ -ne '*' })
    $script:G.Profile = $start
    Update-CkSessionNav
    if ($prefs.AskProfile -ne $false) { Show-CkWelcome }
    elseif ($prefs.Profile -eq '*') { $u.NavAll.IsChecked = $true } else { Select-CkNavProfile $start }
    Update-CkKitState
    Update-CkDetail
    Start-CkStateScan
    Add-CkLogLine "Eureka_CyberKit $(Get-CkVersion). Elige un perfil, marca herramientas y pulsa Instalar o Descargar. Uso responsable: solo en sistemas propios o con autorización."
    $win.Show()
    [void][System.Windows.Application]::Current.Run()
}