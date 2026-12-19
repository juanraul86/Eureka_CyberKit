# Eureka_CyberKit · guía para Claude

Eureka_CyberKit es una herramienta portable para Windows: 134 herramientas de ciberseguridad para Windows en 6 perfiles, instaladas o descargadas en portable verificada, más vulnerabilidades (NVD, KEV, EPSS), verificador de descargas, laboratorio Kali y USB forense. Forma parte de la familia Eureka (Eureka_Utils, Eureka_CyberKit y Eureka_CloudSpeed), que comparte estilo, idiomas y forma de publicar.

Responde y escribe siempre en español claro. Los textos para el usuario final se traducen a los 8 idiomas.

## Estructura
- `Eureka_CyberKit.ps1` y `Eureka_CyberKit.cmd`: punto de entrada. `UI/`: XAML (WPF). `Modules/*.psm1`: lógica, funciones con el prefijo `Ck` (por ejemplo `Get-CkVersion`).
- `Catalog/`: `Catalog/tools.json` y `Catalog/profiles.json` (validados por `Test-CkCatalog`).
- `Lang/*.tsv`: textos de la interfaz, columnas `es|en|fr|pt|eu|ca|ca-valencia|gl`.
- `Build/`: compilación del `.exe` (lanzador en C#) y firma. `Tests/Run-Tests.ps1`: pruebas.
- Versión: $script:Version en `Modules/Core.psm1`.

## Reglas del código
- Windows PowerShell 5.1, sin dependencias externas. Nada que solo funcione en PowerShell 7.
- `.ps1` y `.psm1` en **UTF-8 con BOM** (si no, las tildes se rompen en 5.1). Las pruebas lo comprueban.
- Programas de Windows siempre con su ruta completa de System32 (`$env:SystemRoot\System32\...`).
- Toda acción que modifica el equipo pide confirmación antes y dice qué va a hacer.
- Lo largo va en segundo plano (runspace) para no congelar la ventana.
- Los textos nuevos de la interfaz se añaden a `Lang/` en los 8 idiomas, con los mismos huecos `{0}`, `{1}`.
- Solo https, sin código dinámico (`Invoke-Expression`) y sin secretos en el repositorio.
- Pruebas ampliadas (usan red): `-Online` comprueba las fuentes portables y `-Winget` cada identificador de winget.
- Toda herramienta ofensiva o intrusiva lleva `warning` en el catálogo y pide confirmación. Nunca se desactiva Microsoft Defender ni se añaden exclusiones.
- Lo portable se descarga verificado (SHA-256 y firma). Una entrada sin huella o sin origen oficial no entra en el catálogo.
- Uso responsable: el código y la documentación recuerdan que solo se usa en sistemas propios, laboratorios o con autorización por escrito.

## Pruebas
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -STA -File Tests\Run-Tests.ps1
```
Solo funcionan en Windows (WPF, DPAPI, C#). En un contenedor Linux no se pueden ejecutar: dilo así («sin ejecutar las pruebas») y deja que las ejecute GitHub Actions en el PR o Juanra en su PC. Toda corrección añade la prueba que habría detectado el fallo.

## Errores y versiones
- Cada error corregido se documenta en `REGISTRO-DE-ERRORES.md` (skill `registro-de-errores`).
- Novedades en `CHANGELOG.md`. Al subir de versión, actualiza `Modules/Core.psm1` (`$script:Version`), `README.md`, `CHANGELOG.md` y las páginas de `Docs/` que citan la versión (skill `publicar-version`).
- La release se prepara en local: `Build/Build-Exe.ps1`, después `Build/Test-Release.ps1` (firma, Defender y VirusTotal por huella, nunca sube archivos) y `Build/New-WingetManifest.ps1`. La web de `Docs/` se publica sola con `.github/workflows/pages.yml` al cambiar `Docs/**` en main.

## Agentes y skills de este repositorio
- Agentes (`.claude/agents/`): `revisor-eureka` (QA independiente, solo lee), `depurador-eureka` (fallos por causa raíz), `traductor-eureka` (`Lang/*.tsv`), `catalogo-eureka` (entradas de `Catalog/`).
- Skills (`.claude/skills/`): `evidencia-y-revision`, `reglas-powershell-eureka`, `registro-de-errores`, `publicar-version`.
- MCP (`.mcp.json`): `microsoft-learn` (documentación oficial de Windows, PowerShell, Azure y .NET). Consúltalo antes de dar por buena una API, un cmdlet o un parámetro que pueda haber cambiado.

## Forma de trabajar
- Nada se da por hecho sin evidencia (skill `evidencia-y-revision`).
- Quien implementa no revisa su propio trabajo: la revisión la hace `revisor-eureka` en un contexto nuevo, lanzada por quien coordina.
- Commits y PR en español, con lo que cambia y cómo se ha probado.
