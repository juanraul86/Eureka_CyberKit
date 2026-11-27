# Diagnostics.psm1 - Verificador de errores: explica por qué ha fallado una instalación, descarga o desinstalación
# (a qué se debe y cómo solucionarlo), reúne datos técnicos y prepara un informe para consultarlo con una IA.
# Mismo planteamiento que el icono ⓘ de Eureka_Utils. Nada se envía por cuenta propia: el usuario copia y pega.

# Cada regla: P = patrón del mensaje de error, C = a qué se debe, S = cómo solucionarlo. La primera que coincide gana.
$script:ErrorHelp = @(
    @{ P = 'carpeta del kit .* no est. disponible|unidad .* no existe|no est. conectada'
       C = 'La carpeta de destino del kit está en una unidad que ahora no existe: una memoria USB retirada o que ha cambiado de letra.'
       S = 'Conecta la memoria (comprueba su letra en el Explorador) o pulsa «Examinar…» y elige otra carpeta para el kit.' }
    @{ P = 'VBScript|2738'
       C = 'El instalador del programa usa VBScript, y Windows lo está retirando: en las versiones recientes es una característica opcional que puede no estar instalada (Windows Sandbox no la trae).'
       S = 'Como administrador, ejecuta: DISM /Online /Add-Capability /CapabilityName:VBSCRIPT~~~~ y vuelve a instalar. Si no quieres VBScript en el equipo, pide al fabricante un instalador que no lo use.' }
    @{ P = '1618|otra instalaci.n en curso|another installation'
       C = 'Windows solo permite un instalador MSI a la vez y había otro en marcha (una actualización de Windows, otro programa o una instalación anterior que no terminó).'
       S = 'Espera a que termine la otra instalación y vuelve a intentarlo. Si no hay ninguna a la vista, reinicia el equipo: suele quedar un msiexec colgado.' }
    @{ P = '1603|0x8A150049|Fatal error during installation'
       C = 'El instalador MSI falló con un error genérico (1603). Las causas habituales son un requisito que falta, una versión anterior a medias, falta de permisos o un antivirus que bloquea un paso.'
       S = 'Mira en «Datos técnicos» la línea anterior a «Return value 3» del registro del instalador: ahí aparece el paso que falló. Prueba a desinstalar restos de versiones anteriores, reiniciar y repetir.' }
    @{ P = 'HTTP 404|404|enlace del paquete|0x8A15010B|0x8A150107'
       C = 'El paquete de winget apunta a un enlace del fabricante que ya no existe o ha cambiado. Es un problema del manifiesto público de winget, no del equipo.'
       S = 'Suele corregirse en unos días cuando se actualiza el manifiesto. Mientras tanto, usa «Web oficial» para descargarlo a mano y compruébalo con «Verificar descarga».' }
    @{ P = 'huella|SHA-?256|hash.*(no coincide|distint|mismatch)|digest'
       C = 'El archivo descargado no coincide con la huella SHA-256 publicada. Puede ser una descarga incompleta o corrupta, una versión publicada de nuevo por el fabricante o, en el peor caso, un archivo manipulado.'
       S = 'No lo ejecutes. Vuelve a descargarlo; si la huella sigue sin coincidir, compruébalo en «Verificar descarga» y avisa al fabricante.' }
    @{ P = 'firma|firmante|Authenticode|signature'
       C = 'La firma digital del archivo no es la esperada (falta o la ha hecho otro firmante). Eureka_CyberKit lo descarta antes de sustituir la versión anterior.'
       S = 'No lo ejecutes. Comprueba en «Verificar descarga» quién lo firma y si la web oficial publica otra cosa. Si el fabricante cambió de certificado, hay que actualizar el catálogo.' }
    @{ P = 'virus|amenaza|threat|0x800700E1|0x800700E2|Defender|bloquead|quarantin|cuarentena'
       C = 'Microsoft Defender (u otro antivirus) ha bloqueado el archivo. En herramientas de seguridad es frecuente: muchas se detectan como «HackTool» aunque sean legítimas, sobre todo en versiones recién publicadas.'
       S = 'Eureka_CyberKit nunca desactiva Defender ni añade exclusiones. Comprueba la huella con «Verificar descarga» contra la publicada por el fabricante; si coincide y confías en la herramienta, decide tú si restauras el archivo desde Seguridad de Windows o envías un falso positivo a Microsoft.' }
    @{ P = 'Acceso denegado|Access is denied|0x80070005|administrador|elevat'
       C = 'La operación necesita permisos de administrador o un archivo está bloqueado por otro programa.'
       S = 'Acepta el aviso de Windows (UAC) cuando aparezca o abre Eureka_CyberKit como administrador. Cierra el programa si estaba abierto.' }
    @{ P = 'Get-FileHash|no se reconoce|is not recognized'
       C = 'Una orden interna no se encontró al ejecutar la tarea en segundo plano. Es un fallo de Eureka_CyberKit, no del equipo.'
       S = 'Actualiza Eureka_CyberKit a la última versión. Si persiste, guarda el informe y abre una incidencia.' }
    @{ P = 'TIMEOUT|M.s de \d+ min|tiempo de espera agotado|timed out'
       C = 'El instalador o la descarga tardó demasiado: suele quedarse esperando una ventana o una respuesta que en modo silencioso no llega, o la conexión es muy lenta.'
       S = 'Vuelve a intentarlo. Si se repite, instálalo desde su web oficial para ver qué pregunta el instalador. Con la sesión temporal, lo que dejase a medias se quita al cerrar.' }
    @{ P = 'certificado|SSL|TLS|trust relationship'
       C = 'No se pudo establecer una conexión segura: la fecha del equipo es incorrecta, un proxy o antivirus inspecciona el tráfico HTTPS o el certificado del servidor no es válido.'
       S = 'Comprueba la fecha y la hora del equipo y, si usas proxy corporativo, que su certificado esté instalado. No desactives la comprobación de certificados.' }
    @{ P = 'No se puede resolver|could not be resolved|conexi.n|unable to connect|No such host|\bred\b'
       C = 'No hay conexión con el servidor (sin Internet, DNS que no responde, cortafuegos o proxy).'
       S = 'Comprueba la conexión a Internet y vuelve a intentarlo. En redes corporativas puede hacer falta configurar el proxy.' }
    @{ P = 'espacio|disk full|0x80070070|not enough space'
       C = 'No queda espacio suficiente en el disco de destino.'
       S = 'Libera espacio o elige otra carpeta para el kit portable.' }
    @{ P = 'WSL|virtualizaci|0x80370102|HCS_E'
       C = 'WSL necesita la virtualización activada en la BIOS/UEFI y, a veces, un reinicio tras activarlo.'
       S = 'Activa la virtualización (Intel VT-x / AMD-V) en la BIOS, reinicia y vuelve a intentarlo.' }
    @{ P = 'NVD|403|429|rate limit'
       C = 'NVD limita las consultas sin clave a una cada ~6 segundos y responde 403/429 si se supera.'
       S = 'Espera un minuto y repite. Con una clave gratuita de NVD (variable NVD_API_KEY) el límite es mucho mayor.' }
)
$script:ErrorHelpDefault = @{ P = ''
    C = 'Eureka_CyberKit no reconoce este error todavía.'
    S = 'Revisa los datos técnicos y el registro. Puedes copiar el informe y consultarlo con la IA que prefieras.' }

function Get-CkErrorHelp {
    <# Explicación (a qué se debe) y solución de un mensaje de error. -All devuelve todas las reglas (pruebas). #>
    param([string]$Message, [switch]$All)
    if ($All) { return @($script:ErrorHelp + $script:ErrorHelpDefault) }
    foreach ($h in $script:ErrorHelp) { if ($Message -match $h.P) { return [pscustomobject]@{ Cause = $h.C; Solution = $h.S; Known = $true } } }
    return [pscustomobject]@{ Cause = $script:ErrorHelpDefault.C; Solution = $script:ErrorHelpDefault.S; Known = $false }
}

function Get-CkErrorEvidence {
    <# Datos técnicos de solo lectura: líneas del registro de la herramienta y final del registro del instalador de winget. #>
    param([Parameter(Mandatory)]$Tool)
    $l = New-Object System.Collections.Generic.List[string]
    try {
        $log = Get-ChildItem (Get-CkFolder Registros) -Filter 'cyberkit-*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($log) { foreach ($x in @(Get-Content $log.FullName -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_ -like "*$($Tool.name)*" } | Select-Object -Last 25)) { $l.Add($x) } }
        if ($Tool.install -and $Tool.install.type -eq 'winget') {
            $diag = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\DiagOutputDir'
            $f = Get-ChildItem $diag -Filter "$($Tool.install.id)*.log" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($f) {
                $txt = @(Get-Content $f.FullName -ErrorAction SilentlyContinue)
                $ix = -1; for ($i = 0; $i -lt $txt.Count; $i++) { if ($txt[$i] -match 'Return value 3') { $ix = $i; break } }
                $l.Add("--- Registro del instalador ($($f.Name)) ---")
                $part = if ($ix -ge 0) { $txt[[Math]::Max(0, $ix - 12)..$ix] } else { $txt | Select-Object -Last 15 }
                foreach ($x in $part) { if ("$x".Trim()) { $l.Add("$x".Trim()) } }
            }
        }
    }
    catch { $l.Add("No se pudieron leer los datos técnicos: $($_.Exception.Message)") }
    return $l.ToArray()
}

function Get-CkIssueEnvironment {
    <# Datos básicos del equipo para el informe (sin nombre de equipo ni usuario). #>
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $product = [string]$cv.ProductName
    if ([int]$cv.CurrentBuild -ge 22000) { $product = $product -replace 'Windows 10', 'Windows 11' }
    $wg = try { (& (Get-CkWingetPath) --version 2>$null) -join '' } catch { '' }
    [ordered]@{
        'Eureka_CyberKit' = (Get-CkVersion)
        'Windows'         = ('{0} {1} (compilación {2}.{3})' -f $product, $cv.DisplayVersion, $cv.CurrentBuild, $cv.UBR).Trim()
        'PowerShell'      = $PSVersionTable.PSVersion.ToString()
        'winget'          = $(if ($wg) { $wg } else { 'no disponible' })
        'Administrador'   = $(if (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { 'sí' } else { 'no' })
        'Idioma'          = (Get-UICulture).Name
    }
}

function Protect-CkPrivateText {
    <# Oculta el nombre del equipo, del usuario y su carpeta de perfil antes de compartir un texto. #>
    param([string]$Text)
    if (-not $Text) { return $Text }
    $t = $Text
    if ($env:USERPROFILE) { $t = $t -replace [regex]::Escape($env:USERPROFILE), 'C:\Users\usuario' }
    foreach ($p in @(@($env:COMPUTERNAME, 'PC-EJEMPLO'), @($env:USERNAME, 'usuario'), @($env:USERDOMAIN, 'DOMINIO'))) {
        if ($p[0] -and $p[0].Length -ge 3) { $t = [regex]::Replace($t, '(?<![\w])' + [regex]::Escape($p[0]) + '(?![\w])', $p[1], 'IgnoreCase') }
    }
    return $t
}

function Get-CkErrorReport {
    <# Texto listo para pegar en una IA: el error, la explicación, el equipo, los datos técnicos. #>
    param([Parameter(Mandatory)]$Tool, [string]$Action, [string]$Message, $Help, [string[]]$Evidence, $Environment, [bool]$Anon = $true)
    $sb = New-Object System.Text.StringBuilder
    $w = { param($x) [void]$sb.AppendLine($x) }
    & $w 'Ayúdame a entender y resolver este error de Eureka_CyberKit, una aplicación portable de Windows que instala y descarga herramientas de ciberseguridad (winget, PowerShell Gallery o descargas de GitHub verificadas). Dime la causa más probable, si es grave y los pasos para solucionarlo, empezando por los más sencillos y seguros. No me propongas desactivar el antivirus ni añadir exclusiones. Si necesitas más datos, dime qué comandos de PowerShell ejecutar.'
    & $w ''
    & $w '## Error'
    & $w "- Herramienta: $($Tool.name) ($($Tool.id))"
    if ($Tool.install) { & $w "- Método: $($Tool.install.type) $(if ($Tool.install.PSObject.Properties['id']) { $Tool.install.id })" }
    if ($Action) { & $w "- Acción: $Action" }
    & $w "- Mensaje: $Message"
    & $w ''
    & $w '## Explicación de Eureka_CyberKit'
    & $w "A qué se debe: $($Help.Cause)"
    & $w "Cómo solucionarlo: $($Help.Solution)"
    & $w ''
    & $w '## Equipo'
    foreach ($k in $Environment.Keys) { & $w ('- {0}: {1}' -f $k, $Environment[$k]) }
    if (@($Evidence).Count) {
        & $w ''
        & $w '## Datos técnicos'
        & $w '```'
        foreach ($x in $Evidence) { & $w $x }
        & $w '```'
    }
    $text = $sb.ToString().TrimEnd()
    if ($Anon) { $text = Protect-CkPrivateText $text }
    return $text
}

Export-ModuleMember -Function Get-CkErrorHelp, Get-CkErrorEvidence, Get-CkIssueEnvironment, Protect-CkPrivateText, Get-CkErrorReport
