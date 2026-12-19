# Eureka_CyberKit · Herramientas de ciberseguridad para Windows por perfil

[![Última versión](https://img.shields.io/github/v/release/juanraul86/Eureka_CyberKit?include_prereleases&label=versi%C3%B3n)](https://github.com/juanraul86/Eureka_CyberKit/releases)
[![Licencia MIT](https://img.shields.io/github/license/juanraul86/Eureka_CyberKit?label=licencia)](LICENSE)
![Windows 10/11](https://img.shields.io/badge/Windows-10%20%7C%2011-0F6CBD)
![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-2B5797)
[![Pruebas](https://github.com/juanraul86/Eureka_CyberKit/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/juanraul86/Eureka_CyberKit/actions/workflows/tests.yml)
[![Documentación](https://img.shields.io/badge/docs-web-6A1B9A)](https://juanraul86.github.io/Eureka_CyberKit/)

*English summary [below](#english).*

**[Web del proyecto](https://juanraul86.github.io/Eureka_CyberKit/)** · **[Descargar](https://github.com/juanraul86/Eureka_CyberKit/releases)**

**Tu laboratorio de ciberseguridad en Windows: 134 herramientas por perfil, instaladas o portables verificadas, y Kali Linux en Hyper-V con un botón.**

### Ábrelo con una línea

En PowerShell, sin instalar nada:

```powershell
irm https://juanraul86.github.io/Eureka_CyberKit/get.ps1 | iex
```

Descarga la última versión, comprueba su huella SHA-256 con la que publica GitHub y la abre ([qué hace el script](https://github.com/juanraul86/Eureka_CyberKit/blob/main/Docs/get.ps1)). ¿Windows avisa al abrirlo? [Por qué pasa y cómo comprobar que es el original](https://juanraul86.github.io/Eureka_CyberKit/por-que-windows-avisa.html).

Recopilatorio de **134 herramientas de ciberseguridad para Windows organizadas en 6 perfiles**: Blue Team y SOC, Red Team y pentesting, análisis de malware, GRC y cumplimiento, OSINT y usuario doméstico. Va en la línea de [Eureka_Utils](https://github.com/juanraul86/Eureka_Utils): eliges tu perfil, marcas lo que necesitas y Eureka_CyberKit hace una de estas dos cosas:

- lo **instala en el equipo** (winget, Microsoft Store, PowerShell Gallery o característica de Windows);
- lo **descarga en versión portable verificada** (SHA-256 y firma) a una carpeta o USB, sin tocar el sistema.

Además incluye:

- vulnerabilidades (NVD, CISA KEV, EPSS);
- verificador de descargas con Microsoft Defender y VirusTotal;
- laboratorio de **Kali Linux en VirtualBox o Hyper-V** con un botón;
- USB de arranque forense.

| Elige tu perfil | Herramientas por perfil |
|---|---|
| ![Bienvenida y elección de perfiles](Docs/img/01-bienvenida.png) | ![Catálogo de herramientas](Docs/img/02-herramientas.png) |
| **Vulnerabilidades (NVD, KEV, EPSS)** | **Kali Linux en Hyper-V, creado desde la app** |
| ![Vulnerabilidades](Docs/img/05-vulnerabilidades.png) | ![Kali en Hyper-V](Docs/img/08-kali-hyperv.png) |

> ⚠ **Uso responsable.** Muchas de estas herramientas sirven tanto para defender como para atacar. Úsalas solo en sistemas propios, en laboratorios o con autorización por escrito. Acceder, escanear o interceptar sistemas ajenos sin permiso es delito (en España, arts. 197 bis, 197 ter y 264 del Código Penal). Las herramientas ofensivas o intrusivas van marcadas con ⚠ y Eureka_CyberKit pide confirmación antes de tocarlas. Nunca desactiva Microsoft Defender ni añade exclusiones.

**Documentación:** [manual de uso e instalación](https://juanraul86.github.io/Eureka_CyberKit/Manual-de-uso-e-instalacion.html), [casos de uso por perfil](https://juanraul86.github.io/Eureka_CyberKit/Casos-de-uso.html), [documentación técnica](https://juanraul86.github.io/Eureka_CyberKit/Documentacion-tecnica.html), [revisión de seguridad, cumplimiento y valor](https://juanraul86.github.io/Eureka_CyberKit/Revision-seguridad-y-valor.html), [bitácora de pruebas](https://juanraul86.github.io/Eureka_CyberKit/Bitacora-simulacion.html) e [informe de pruebas](https://juanraul86.github.io/Eureka_CyberKit/Informe-de-pruebas.html); una guía por versión: [instalable](https://juanraul86.github.io/Eureka_CyberKit/Version-Instalable.html), [portable](https://juanraul86.github.io/Eureka_CyberKit/Version-Portable.html), [USB Windows PE](https://juanraul86.github.io/Eureka_CyberKit/Version-USB-WindowsPE.html) y [USB Kali Live](https://juanraul86.github.io/Eureka_CyberKit/Version-USB-KaliLive.html) (todo en la [web de documentación](https://juanraul86.github.io/Eureka_CyberKit/)).

## Cuatro versiones

| Versión | Archivo | Para qué |
|---|---|---|
| **Instalable** | `Eureka_CyberKit_Setup.exe` | Instalador por usuario **sin permisos de administrador** en `%LOCALAPPDATA%\Programs\Eureka_CyberKit`, con acceso en el menú Inicio (y escritorio, opcional) y entrada en *Configuración › Aplicaciones* para desinstalar. Los datos quedan en `%LOCALAPPDATA%\Eureka_CyberKit`. Admite `/silencioso`, `/escritorio` y `/desinstalar`. |
| **Portable** | `Eureka_CyberKit_Portable.exe` | Un solo archivo. No instala nada: se ejecuta desde cualquier carpeta o USB y guarda preferencias, registros y el kit junto al `.exe` (`Eureka_CyberKit_Datos`). |
| **USB de arranque · Windows PE** | `Eureka_CyberKit_USB_WindowsPE.zip` | Asistente que crea una memoria que arranca un Windows PE con tu kit, sin pasar por el Windows del equipo: discos internos desconectados y conectables en solo lectura, BitLocker, huellas SHA-256 y registro de custodia. Arranque firmado con la CA 2023. Windows PE se genera en tu equipo con el ADK oficial (no se puede redistribuir). |
| **USB de arranque · Kali Live** | `Eureka_CyberKit_USB_KaliLive.zip` | Asistente que descarga la ISO oficial de Kali verificada (SHA-256 + firma GPG), la escribe verificándola y añade persistencia y una partición `CK_KIT` con tu kit. |
También puedes descomprimir `Eureka_CyberKit.zip` y abrir `Eureka_CyberKit.cmd` (o `Eureka_CyberKit.exe`, que verifica la huella SHA-256 de cada archivo de código antes de arrancar).

## Y cada herramienta, también de dos formas

- **Instalar en este equipo**: winget (con `--silent`), Microsoft Store, `Install-Module -Scope CurrentUser` (en PowerShell 7 si lo tienes) o característica de Windows (Windows Sandbox). Queda integrada y se actualiza con *Actualizar lo instalado* (`winget upgrade`).
- **Descargar portable**: baja la **última versión oficial** (releases de GitHub o la web del fabricante) a `<kit>\<herramienta>`:
  - verifica la **SHA-256 publicada por GitHub** cuando existe y, en las descargas directas, **exige la firma digital del fabricante** (Microsoft, Malwarebytes, Kaspersky, O&O, Simon Tatham); anota la huella de todo;
  - anota la **firma digital** (Authenticode) del ejecutable;
  - extrae zip, 7z, tar.gz y gz, y sustituye la versión anterior solo cuando la nueva está completa;
  - genera `Eureka_CyberKit-portables.json` (inventario) e `INDICE.html` con enlaces relativos (funciona en un USB con cualquier letra).
- Si una herramienta **no tiene instalador** (Hayabusa, Ghidra, Nuclei…), en modo instalable se descarga automáticamente como portable en la carpeta del kit.
- Las que necesitan **registro o un servidor** (KAPE, Metasploit, MISP, OpenCTI, Greenbone…) se abren en su web oficial al terminar.

Al abrirlo te pregunta **qué perfil vas a usar**, con una descripción breve de cada uno, y marca sus recomendadas.

## Los consejos de cada perfil, ya hechos

Las recomendaciones de cada perfil no se quedan en texto: Eureka_CyberKit las aplica al instalar las recomendadas.

| Perfil | Qué deja montado |
|---|---|
| Blue Team | Sysmon como servicio con la configuración de referencia de SwiftOnSecurity (verifica la firma de Microsoft) y herramientas forenses de Linux en Kali |
| Red Team | WSL + Kali Linux instalados sin intervención y el paquete de pentesting en Kali (Metasploit, NetExec, Impacket, Responder, Evil-WinRM, BloodHound.py, Certipy, SecLists…) |
| Malware | Laboratorio aislado en Windows Sandbox (sin red, sin portapapeles, kit y muestras en solo lectura, acceso directo en el escritorio) y herramientas tipo REMnux en Kali |
| GRC | Lynis, OpenSCAP, testssl.sh, Trivy, gitleaks y TruffleHog en Kali, junto a las herramientas de Windows |
| OSINT | Perfil de Firefox solo para investigar (sin rastreo ni fugas WebRTC), cuaderno de Obsidian con plantillas de evidencias y herramientas OSINT en Kali |
| Hogar | Revisión de seguridad del equipo (solo lectura) con informe y enlace a cada ajuste |

Los paquetes de Kali se comprueban contra el índice oficial de Kali en las pruebas (`-Online`). La primera vez que abras Kali te pedirá crear tu usuario de Linux.

## Instalar sin dejar rastro

- **Sesión temporal**: marca «Sesión temporal (se desinstala al cerrar)» antes de instalar. Al cerrar Eureka_CyberKit te pregunta si quitar lo que instalaste en esa sesión (y no tenías antes), con el tiempo estimado; si la app se cerró de golpe, te lo ofrece al abrirla. WSL/Kali, características de Windows y configuraciones automáticas no pueden ser temporales. Consola: `-Temporal` y `-LimpiarTemporales`.
- **Abrir en Sandbox**: abre la app dentro de Windows Sandbox; todo lo que instales allí desaparece al cerrarlo. Prepara winget al arrancar y comparte una carpeta `Intercambio` para guardar informes. Requiere Windows Pro/Enterprise/Education con virtualización.

## Actualizaciones: críticas solas, el resto cuando tú digas

Al abrir el programa (casilla *Actualizar automáticamente al iniciar*) busca versiones nuevas de lo instalado con winget y del kit portable, y las clasifica:

- **Críticas** (las notas de la versión citan un CVE o un fallo de seguridad, o el producto tiene vulnerabilidades explotadas activamente añadidas a CISA KEV en los últimos 90 días): se instalan solas, sin preguntar, en segundo plano.
- **Normales**: se **descargan** y esperan en la pestaña **Actualizaciones** a que pulses *Instalar seleccionadas* o *Posponer*; ves las notas de cada versión. La instalación desde la descarga es silenciosa.

Mientras algo se actualiza, la columna *En este equipo / kit* muestra **«Actualizando 37 % · queda 59 s»** o **«En cola · libre en 1 min 39 s»**; si intentas usarlo, te dice cuánto falta y a qué hora estará libre. Kali se actualiza con *Actualizar lo instalado* (`apt full-upgrade`).

## Vulnerabilidades y parches

- Ficha de cualquier **CVE**: gravedad CVSS (NVD), si se explota activamente (**CISA KEV**), probabilidad de explotación (**FIRST EPSS**) y debilidad (**CWE**).
- Accesos con la búsqueda hecha a **MITRE CVE, CWE, ATT&CK y CAPEC**, NVD, OSV, GitHub Advisory, Exploit-DB, MSRC, **Catálogo de Microsoft Update (KB)**, INCIBE-CERT y CCN-CERT.
- **Analizar ahora**: cruza la versión exacta de lo instalado y del kit con NVD y KEV (solo se envían producto y versión).
- **Parches de Windows**: KB instaladas, comprobar una KB concreta y abrir Windows Update.

## Desinstalaciones silenciosas

Al quitar una herramienta (temporal o con *Desinstalar*) no se abre su asistente: Eureka_CyberKit lee en el registro cómo se instaló y usa el modo silencioso de su instalador (MSI, Inno Setup, NSIS, WiX Burn, install4j o el que declara el fabricante) antes de recurrir a winget.

## Novedades de la 1.6.0

**La interfaz, en 8 idiomas**: español, inglés, francés, portugués, euskera, catalán, valenciano y gallego. Se elige en la cabecera y cambia al momento; la primera vez se usa el idioma de Windows. Las fichas de las herramientas, el registro, la consola y la documentación siguen en español.

![Eureka_CyberKit en inglés](Docs/img/10-idioma-ingles.jpg)

## Novedades de la 1.5.0

- **Sesión de trabajo por perfil**: al empezar marcas uno o varios perfiles (por ejemplo, recoger con OSINT y analizar con Blue Team). La barra lateral muestra solo los de tu sesión en *MI SESIÓN*. Con *Cambiar de perfil…* vuelves a elegir. El perfil **«Mi selección»** guarda tu propia lista con *Guardar como mi perfil*.
- **Tareas en paralelo**: puedes lanzar una tarea sin esperar a que acabe la anterior.
  - Las descargas portables, las verificaciones, los análisis y las máquinas virtuales corren a la vez (hasta 3).
  - Las instalaciones van de una en una, en cola, porque Windows no admite dos instaladores MSI simultáneos.
- **«ⓘ Por qué ha fallado»**: cada error trae su explicación en lenguaje claro, cómo resolverlo y la evidencia (líneas del registro y del log del instalador). También genera un informe sin datos personales para pegarlo en tu asistente de IA.
- **Verificar descargas**: arrastra cualquier archivo descargado (de GitHub o de una versión nueva que tu antivirus bloquee) y Eureka_CyberKit comprueba:
  - su huella SHA-256 frente a la publicada;
  - la firma digital;
  - un análisis con Microsoft Defender;
  - la reputación en VirusTotal **solo por huella** (con `VT_API_KEY`; nunca sube el archivo).

  Si es un falso positivo, te lleva al envío a Microsoft. Por consola: `-Verificar <archivo> [-Sha256 <huella>]`.
- **Máquinas virtuales de Kali Linux** con VirtualBox o Hyper-V, levantadas con un botón:
  - usan la imagen oficial, verificada con SHA-256 y firma GPG;
  - arrancan sin red hasta que la activas;
  - comparten la carpeta de evidencias en solo lectura y una carpeta de resultados que ves desde la app;
  - dejan un punto «limpia» para volver atrás y un registro de custodia.

  Solo gestiona sus propias máquinas «Eureka-…»: nunca toca las tuyas.
- **Muestra el estado de su propia firma** junto a la versión: firmado por X, firma no válida o sin firmar.

## Smart App Control, SmartScreen y antivirus

Los ejecutables de esta versión **no están firmados todavía**, así que Smart App Control puede bloquearlos y SmartScreen mostrará «Windows protegió su PC» (*Más información › Ejecutar de todas formas*). Mientras tanto tienes tres alternativas:

- abrirlo con `irm https://juanraul86.github.io/Eureka_CyberKit/get.ps1 | iex`, que no deja la marca de «descargado de Internet» y, si Smart App Control está activado, usa el código fuente;
- descomprimir `Eureka_CyberKit.zip` y abrir `Eureka_CyberKit.cmd`;
- instalarlo con winget cuando el paquete esté aceptado, porque winget no deja la marca de «descargado de Internet».

Para comprobar que una descarga es la original, compara su SHA-256 con el de la página de la versión:

```powershell
Get-FileHash .\Eureka_CyberKit_Setup.exe
```

También puedes usar `-Verificar`.

El lanzador ya está preparado para la firma de código:
- `Build-Exe.ps1 -CertificateThumbprint <huella>` firma los scripts y los ejecutables con un certificado RSA y sello de tiempo;
- los scripts firmados se ejecutan con la directiva `RemoteSigned` en lugar de `Bypass`.
## Perfiles

| Perfil | Herramientas | Recomendadas (★) |
|---|---|---|
| **Blue Team / SOC y defensa** | 35 | Sysmon con configuración de referencia, Sysinternals Suite, Wireshark, Hayabusa, Chainsaw, YARA, Velociraptor, CyberChef, Subsistema de Windows para Linux (WSL), Kali Linux (WSL), Kali: forense y respuesta a incidentes, PowerShell 7, Notepad++, 7-Zip |
| **Red Team / pentesting y hacking ético** | 33 | Nmap, Wireshark, Burp Suite Community, ffuf, Nuclei, CyberChef, OpenVPN, Subsistema de Windows para Linux (WSL), Kali Linux (WSL), Kali: herramientas de pentesting, Python 3.13, Git, Visual Studio Code |
| **Análisis de malware e ingeniería inversa** | 36 | Laboratorio de análisis aislado, Espacio aislado de Windows (Windows Sandbox), Detect It Easy, pestudio, PE-bear, capa, FLOSS, Ghidra, x64dbg, dnSpyEx, ImHex, Process Monitor, CyberChef, Subsistema de Windows para Linux (WSL), Kali Linux (WSL), Kali: análisis de malware e ingeniería inversa, Java 21 (Eclipse Temurin JDK), 7-Zip |
| **Gestión de vulnerabilidades y cumplimiento (GRC)** | 29 | Nessus Essentials, Trivy, Syft, PingCastle, Locksmith, HardeningKitty, Policy Analyzer, LGPO, Maester, Subsistema de Windows para Linux (WSL), Kali Linux (WSL), Kali: auditoría y cumplimiento, PowerShell 7, draw.io |
| **OSINT / inteligencia de amenazas** | 27 | Firefox para investigación (perfil OSINT), Cuaderno de investigación (Obsidian), Mozilla Firefox, Obsidian, Maltego, ExifTool, yt-dlp, ShareX, CyberChef, Tor Browser, Subsistema de Windows para Linux (WSL), Kali Linux (WSL), Kali: OSINT |
| **Usuario doméstico o no técnico** | 21 | Revisión de seguridad del equipo, Bitwarden, Ente Auth, Have I Been Pwned, AdwCleaner, Microsoft Safety Scanner, UniGetUI, INCIBE · OSI y línea 017 |

Cada perfil incluye un consejo de uso (por ejemplo, trabajar siempre en máquina virtual para malware, o no instalar un segundo antivirus en tiempo real en casa). La lista completa está en [`Catalog/tools.json`](Catalog/tools.json) y los perfiles en [`Catalog/profiles.json`](Catalog/profiles.json).

## Interfaz

- Menú de perfiles, buscador, filtro por categoría y por tipo (instalables, portables, pendientes, ofensivas).
- Ficha de cada herramienta: qué hace, licencia, cómo se instala y se descarga, requisitos, dependencias y avisos.
- Columna *En este equipo / kit*: detecta lo instalado (`winget export`, módulos de PowerShell) y lo que hay en el kit.
- Modo simulación (no cambia nada), cancelación, registro en vivo y exportación de la lista a CSV.
- Vista *Kit portable*: abrir cada herramienta, su carpeta o el índice, actualizar una o todas y quitarlas.
- **8 idiomas**: español, inglés, francés, portugués, euskera, catalán, valenciano y gallego (las fichas de las herramientas, en español).
- Tema claro/oscuro. No necesita administrador: cada instalador pide permiso solo si lo requiere.

## Consola

```powershell
.\Eureka_CyberKit.cmd -SinInterfaz -Listar
.\Eureka_CyberKit.cmd -SinInterfaz -Perfil blue -Recomendadas -Modo Instalar -Simular
.\Eureka_CyberKit.cmd -SinInterfaz -Perfil malware -Modo Portable -Destino E:\KitMalware
.\Eureka_CyberKit.cmd -SinInterfaz -Herramientas cyberchef,yara,hayabusa -Modo Portable -Destino D:\IR
.\Eureka_CyberKit.cmd -SinInterfaz -Actualizar
.\Eureka_CyberKit.cmd -Verificar C:\Descargas\herramienta.zip -Sha256 <huella>   # 0 correcto · 1 avisos · 2 fallos
```

Perfiles: `blue`, `red`, `malware`, `grc`, `osint`, `home`. Código de salida 0 si todo fue bien y 1 si alguna herramienta falló. Si GitHub limita las consultas (60/hora sin cuenta), define la variable `GITHUB_TOKEN`; no se guarda en ningún sitio.

## Requisitos

Windows 10/11 con Windows PowerShell 5.1 (incluido) y winget (*Instalador de aplicación* de Microsoft Store) para el modo instalable. El modo portable solo necesita conexión a Internet.

## Compilar y probar

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File Build\Build-Exe.ps1      # Eureka_CyberKit.exe + Dist\ (portable, setup, zip, manifiesto)
powershell -NoProfile -ExecutionPolicy Bypass -STA -File Tests\Run-Tests.ps1 # pruebas sin red
powershell -NoProfile -ExecutionPolicy Bypass -STA -File Tests\Run-Tests.ps1 -Online -Winget  # + comprueba fuentes y paquetes
```

El compilador es el `csc.exe` de .NET Framework que trae Windows: no hay que descargar nada. Los `.exe` sin firmar pueden ser bloqueados por Smart App Control o mostrar el aviso de SmartScreen; `Build-Exe.ps1 -CertificateThumbprint <huella>` los firma, y `Eureka_CyberKit.cmd` funciona siempre.

Antes de publicar una versión:

```powershell
powershell -NoProfile -File Build\Test-Release.ps1          # firma, Microsoft Defender y VirusTotal (por huella) de cada entregable
powershell -NoProfile -File Build\New-WingetManifest.ps1    # manifiesto de winget en Dist\winget\<versión>
```

## Añadir una herramienta

Añade una entrada en `Catalog/tools.json` y su `id` a uno o varios perfiles de `Catalog/profiles.json`:

```json
{ "id": "mitool", "name": "Mi herramienta", "category": "Análisis estático", "license": "Libre (MIT)",
  "homepage": "https://…", "description": "Qué hace, en una o dos frases.",
  "install":  { "type": "winget", "id": "Editor.MiHerramienta" },
  "portable": { "type": "github", "repo": "editor/mitool", "asset": "windows_amd64\\.zip$", "exe": "mitool.exe" },
  "warning": "Solo si es ofensiva o intrusiva." }
```

`install.type`: `winget`, `msstore`, `psgallery`, `feature`, `page`, `wslcore`, `wsldistro`, `wslapt` (paquetes de apt dentro de una distribución) y `recipe` (configuraciones automáticas). `portable.type`: `github` (asset = expresión regular), `githubsource`, `url` (admite `sha256`), `psgallery`, `page`. Las pruebas validan el catálogo y, con `-Online -Winget`, que cada fuente siga existiendo.

## Añadir o corregir una traducción

Las traducciones están en `Lang\*.tsv`: una fila por texto, con el español en la primera columna y un idioma por columna, separados por `|`. `\n` es un salto de línea y `{0}`, `{1}`… son huecos que hay que conservar. Las pruebas avisan de los textos sin traducir y de los huecos que faltan.

## La familia Eureka

Herramientas gratuitas y de código abierto para técnicos de sistemas, de la misma familia:

- **[Eureka_Utils](https://juanraul86.github.io/Eureka_Utils/)**: prepara equipos Windows 11 listos para trabajar: software, sin bloatware, dominio o Entra ID e Intune.
- **[Eureka_CloudSpeed](https://juanraul86.github.io/Eureka_CloudSpeed/)**: ¿se ha caído Microsoft 365 o es tu red? Estado, latencia y velocidad de Azure, Microsoft 365 y AWS desde tu equipo.

## Licencia

MIT. Cada herramienta del catálogo tiene su propia licencia (indicada en su ficha); Eureka_CyberKit no redistribuye ninguna: las descarga de su origen oficial en tu equipo.

## English

**Eureka_CyberKit** is a free, open-source (MIT) **cybersecurity toolkit for Windows 10/11**. It provides 134 security tools organised into six role profiles:

- Blue Team / SOC / DFIR;
- Red Team / pentesting;
- malware analysis and reverse engineering;
- GRC and compliance;
- OSINT and threat intelligence;
- home users.

Pick your profile, tick what you need, and choose how to get each tool:

- **install** it (winget, Microsoft Store, PowerShell Gallery, Windows features);
- **download a verified portable copy** (GitHub SHA-256 digest and vendor signature) to a folder or USB stick.

Other features:

- **Updates:** critical security updates install automatically; the rest wait for you.
- **Vulnerability lookup:** NVD, CISA KEV, EPSS, CWE and MITRE ATT&CK.
- **Download verifier:** SHA-256, Authenticode signature, Microsoft Defender scan and a VirusTotal hash lookup (files are never uploaded).
- **Parallel tasks**, with a plain-language "why did it fail" helper.
- **One-click Kali Linux lab VMs** on VirtualBox or Hyper-V:
  - official image verified with GPG and SHA-256;
  - network off until you enable it;
  - read-only evidence share;
  - clean snapshot and chain-of-custody log.
- **Bootable USB builders:** Windows PE forensic USB and Kali Live.

It never disables Microsoft Defender or adds exclusions. Offensive tools are flagged ⚠ and require you to confirm you are authorised. Use them only on systems you own or are allowed to test. The interface is available in English, Spanish, French, Portuguese, Basque, Catalan, Valencian and Galician; tool descriptions and documentation are in Spanish.

**Download:** [latest release](https://github.com/juanraul86/Eureka_CyberKit/releases) (installer, portable single-file .exe, zip and USB builders). Requirements: Windows PowerShell 5.1, which ships with Windows, and winget for installs.
