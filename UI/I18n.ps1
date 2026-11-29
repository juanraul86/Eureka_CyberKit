# I18n.ps1 - Idioma de la interfaz de Eureka_CyberKit (mismo formato que Eureka_Utils).
# Las traducciones están en Lang\*.tsv (se leen todos): una fila por texto (columna "es" = texto original) y una
# columna por idioma, separadas por "|"; \n es un salto de línea y {0}, {1}… los huecos. Si falta una traducción se
# muestra el español (y en valenciano, primero el catalán). El motor está en UI\Rows.cs (CyberKit.I18n).
# Se traducen la ventana, los avisos, el estado y la ayuda de errores. Las fichas del catálogo, el registro y la
# consola quedan en español.

$script:Languages = @(
    [pscustomobject]@{ Code = 'es';          Name = 'Español';   Culture = 'es-ES' }
    [pscustomobject]@{ Code = 'en';          Name = 'English';   Culture = 'en-US' }
    [pscustomobject]@{ Code = 'eu';          Name = 'Euskara';   Culture = 'eu-ES' }
    [pscustomobject]@{ Code = 'ca';          Name = 'Català';    Culture = 'ca-ES' }
    [pscustomobject]@{ Code = 'ca-valencia'; Name = 'Valencià';  Culture = 'ca-ES-valencia' }
    [pscustomobject]@{ Code = 'gl';          Name = 'Galego';    Culture = 'gl-ES' }
    [pscustomobject]@{ Code = 'fr';          Name = 'Français';  Culture = 'fr-FR' }
    [pscustomobject]@{ Code = 'pt';          Name = 'Português'; Culture = 'pt-PT' }
)
$script:I18n = @{ Records = (New-Object System.Collections.ArrayList); ByObj = @{}; Grids = @(); Converter = $null }

function T([Parameter(Position = 0)][string]$Text) { return [CyberKit.I18n]::T($Text) }

function Import-CkTranslations([Parameter(Mandatory)][string]$Root) {
    [CyberKit.I18n]::Clear()
    foreach ($file in @(Get-ChildItem (Join-Path $Root 'Lang') -Filter '*.tsv' -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $lines = [IO.File]::ReadAllLines($file.FullName, [Text.Encoding]::UTF8)
        if (-not $lines.Count) { continue }
        $header = @($lines[0].Split('|') | ForEach-Object { $_.Trim() })
        for ($i = 1; $i -lt $lines.Count; $i++) {
            $l = $lines[$i]
            if (-not $l.Trim() -or $l.StartsWith('#')) { continue }
            $c = $l.Split('|'); $es = $c[0].Trim().Replace('\n', "`n")
            for ($j = 1; $j -lt [Math]::Min($c.Count, $header.Count); $j++) {
                $v = $c[$j].Trim().Replace('\n', "`n")
                if (-not $v -and $header[$j] -eq 'ca-valencia') { $v = $c[[array]::IndexOf($header, 'ca')].Trim().Replace('\n', "`n") }   # hereda del catalán
                if ($v) { [CyberKit.I18n]::Add($header[$j], $es, $v) }
            }
        }
    }
}

function Get-CkDefaultLanguage {
    $ui = (Get-UICulture).Name
    if ($ui -eq 'ca-ES-valencia') { return 'ca-valencia' }
    $two = $ui.Split('-')[0]
    if (@($script:Languages | Where-Object Code -eq $two)) { return $two }
    return 'es'
}

function Add-CkI18nRecord($Obj, $Dp, [bool]$Watch = $true) {
    # Guarda el texto original. Si el programa lo cambia después, el texto nuevo pasa a ser el original y se traduce solo.
    $v = $Obj.GetValue($Dp)
    $rec = @{ O = $Obj; D = $Dp; Es = $(if ($v -is [string]) { $v } else { '' }); Last = $(if ($v -is [string]) { $v } else { '' }) }
    [void]$script:I18n.Records.Add($rec)
    if ($Watch) {
        $h = [Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($Obj)
        if (-not $script:I18n.ByObj.ContainsKey($h)) { $script:I18n.ByObj[$h] = New-Object System.Collections.ArrayList }
        [void]$script:I18n.ByObj[$h].Add($rec)
        $desc = [System.ComponentModel.DependencyPropertyDescriptor]::FromProperty($Dp, $Obj.GetType())
        $desc.AddValueChanged($Obj, { param($s, $e) foreach ($r in @($script:I18n.ByObj[[Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($s)])) { if ($r -and [object]::ReferenceEquals($r.O, $s)) { Update-CkI18nRecord $r } } })
    }
}

function Update-CkI18nRecord($Rec) {
    $v = $Rec.O.GetValue($Rec.D)
    if ($v -isnot [string] -or $v -ceq $Rec.Last) { return }
    $Rec.Es = $v; $n = [CyberKit.I18n]::T($v); $Rec.Last = $n
    if ($n -cne $v) { $Rec.O.SetValue($Rec.D, $n) }
}

function Register-CkI18nTree($Node, [string[]]$TextBoxes = @()) {
    <# Recorre el árbol lógico y registra los textos traducibles (los cuadros de texto, solo los indicados por nombre). #>
    if ($Node -isnot [System.Windows.DependencyObject]) { return }
    if ($Node -is [System.Windows.Controls.TextBlock]) { if ($Node.Inlines.Count -le 1) { Add-CkI18nRecord $Node ([System.Windows.Controls.TextBlock]::TextProperty) } }
    elseif ($Node -is [System.Windows.Controls.TextBox]) { if ($TextBoxes -contains $Node.Name) { Add-CkI18nRecord $Node ([System.Windows.Controls.TextBox]::TextProperty) } }
    elseif ($Node -is [System.Windows.Controls.ContentControl] -and $Node -isnot [System.Windows.Window]) {
        if ($Node -is [System.Windows.Controls.HeaderedContentControl]) { Add-CkI18nRecord $Node ([System.Windows.Controls.HeaderedContentControl]::HeaderProperty) }
        if ($Node.Content -isnot [System.Windows.DependencyObject]) { Add-CkI18nRecord $Node ([System.Windows.Controls.ContentControl]::ContentProperty) }
    }
    if ($Node -is [System.Windows.FrameworkElement]) {
        Add-CkI18nRecord $Node ([System.Windows.FrameworkElement]::ToolTipProperty) ([bool]$Node.Name)
        if ($Node -is [System.Windows.Controls.TextBox] -and $Node.Tag -is [string]) { Add-CkI18nRecord $Node ([System.Windows.FrameworkElement]::TagProperty) $false }   # texto de ayuda dentro del cuadro
    }
    if ($Node -is [System.Windows.Controls.DataGrid]) {
        foreach ($c in $Node.Columns) {
            if ($c.Header -is [string]) { Add-CkI18nRecord $c ([System.Windows.Controls.DataGridColumn]::HeaderProperty) $false }
            if ($c -is [System.Windows.Controls.DataGridTextColumn] -and $c.Binding.Path.Path -in 'Category', 'InstallText', 'PortableText', 'State', 'Status', 'Priority', 'Reason', 'Where', 'Verdict', 'Exe', 'Size', 'Signature', 'Max') {
                $b = New-Object System.Windows.Data.Binding $c.Binding.Path.Path; $b.Converter = $script:I18n.Converter; $c.Binding = $b
            }
        }
        $script:I18n.Grids += @($Node)
    }
    foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($Node)) { Register-CkI18nTree $child $TextBoxes }
}

function Update-CkI18nTree {
    <# Aplica el idioma actual a todos los textos registrados. #>
    foreach ($r in $script:I18n.Records) {
        if (-not $r.Es) { continue }
        $n = [CyberKit.I18n]::T($r.Es)
        if ($n -cne $r.Last) { $r.Last = $n; $r.O.SetValue($r.D, $n) }
    }
    foreach ($g in @($script:I18n.Grids)) { try { $g.Items.Refresh() } catch { } }
}
