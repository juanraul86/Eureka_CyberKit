# Bitácora de versiones

El detalle de cada error corregido (qué pasaba, por qué y cómo se ha solucionado) está en [REGISTRO-DE-ERRORES.md](REGISTRO-DE-ERRORES.md).

## 1.6.0 · 29/11/2026

### Novedades
- **8 idiomas**, como en Eureka_Utils: español, inglés, francés, portugués, euskera, catalán, valenciano y gallego.
  - Se elige en la cabecera y cambia al momento, sin reiniciar. La primera vez se usa el idioma de Windows; la elección se guarda.
  - Se traducen la ventana, los perfiles, las categorías, los avisos, los estados, el verificador de descargas, las máquinas virtuales y la ayuda de «Por qué ha fallado». El buscador también encuentra por la categoría traducida.
  - Siguen en español las fichas de las herramientas, el registro, la consola y los asistentes de USB.
  - El informe para la IA pide la respuesta en el idioma elegido.
- Los archivos de idioma (`Lang\*.tsv`) entran en la comprobación de integridad del lanzador.

### Correcciones
- **[E-009]** Corregido durante el desarrollo: dos descripciones del catálogo se traducían a medias al coincidir con una plantilla corta.

### Pruebas
- 65 pruebas automáticas sin conexión (5 nuevas): formato y huecos de cada traducción, textos sin traducir en la ventana y en los mensajes, y que las fichas del catálogo no se traduzcan a medias.
- 211 de 212 en línea: la única que falla es la web de pestudio (winitor.com), que no respondía el 29/11/2026.
- Ventana real: cambio de idioma en caliente y vuelta al español.

## 1.5.1 · 27/11/2026

### Correcciones
- **[E-008]** La ISO de Windows PE no arrancaba sola: pedía pulsar una tecla, y en una máquina virtual o un equipo sin nadie delante acababa en «The boot loader failed». El ADK actual guarda los cargadores en `bootbins` y no en `fwfiles`, así que la variante sin aviso nunca se aplicaba. Ahora se aplica siempre y, si falta, el asistente se detiene con un error claro. Verificado en Hyper-V con Secure Boot (CA 2023) y sin él.

### Pruebas
- 60 de 60 pruebas automáticas sin conexión.
- ISO de Windows PE generada con el asistente y arrancada en Hyper-V con Secure Boot y sin él: muestra el menú de Eureka_CyberKit.

## 1.5.0 · 27/11/2026

### Novedades
- **Máquinas virtuales de laboratorio** (menú «Máquinas virtuales»): Kali Linux completo con un botón, en **VirtualBox** (permite pasar memorias y adaptadores USB, por ejemplo Wi-Fi en modo monitor) o **Hyper-V** (aislamiento e instantáneas nativas).
  - Imagen oficial de cdimage.kali.org verificada: índice SHA256SUMS firmado con la clave de Kali (GPG) y SHA-256 del archivo. La imagen se guarda en caché para crear otra máquina sin volver a descargarla.
  - La máquina nace **con la red desconectada** hasta que confirmas que has cambiado la contraseña por defecto (kali/kali), y con una instantánea **«limpia»** para volver a ella al terminar cada trabajo.
  - Carpetas compartidas con Eureka_CyberKit: **Evidencias** (solo lectura dentro de la máquina) y **Resultados**. Lo que aparece en Resultados se lista con su SHA-256 y queda en un **registro de custodia** (custodia.csv) junto con cada acción: creada, arrancada, vuelta a limpia, red conectada, borrada.
  - Solo gestiona las máquinas que ha creado (nombre «Eureka-…»): nunca toca otras máquinas del usuario.
- **Tareas en paralelo**: ya no hay que esperar a que termine una tarea para lanzar otra. Descargas al kit, análisis de vulnerabilidades, verificaciones, simulaciones y creación de máquinas van a la vez (hasta 3). Lo que ejecuta instaladores (Windows solo admite un MSI a la vez) **espera en cola y arranca solo**. La barra muestra «[N en marcha · M en cola]» y «Cancelar» detiene todas.
- **Verificador de errores** («ⓘ Por qué ha fallado» en el detalle de la herramienta, como en Eureka_Utils): qué ocurre, a qué se debe y cómo solucionarlo (16 tipos de error reconocidos), datos técnicos (registro de la herramienta y el paso exacto en que falló el instalador MSI) e **informe para la IA** que oculta el nombre del equipo y del usuario, con «Preguntar a» Claude, Copilot, ChatGPT, Gemini, Perplexity o Le Chat (se copia y se abre la web; no se envía nada por cuenta propia). Además, una **red de seguridad**: un error inesperado en cualquier botón se registra y se explica sin cerrar la aplicación.
- **Verificar descarga** (menú Seguridad, o `-Verificar <archivo> [-Sha256 <huella>]` en consola): SHA-256 frente a la huella publicada (GitHub la busca sola) o la que pegues, firma digital y firmante esperado, análisis con **Microsoft Defender**, detecciones previas de Defender sobre el archivo y reputación en **VirusTotal por huella** (nunca se sube el archivo; con la variable VT_API_KEY muestra el recuento de motores). Para versiones nuevas que el antivirus haya parado: botones para enviar un falso positivo a Microsoft y abrir el historial de protección. Nunca se desactiva Defender ni se añaden exclusiones. Se puede arrastrar el archivo.
- **Perfil como una sesión**: tras elegir, el menú muestra solo los perfiles de tu sesión; se pueden **activar varios a la vez** (recoger con uno y gestionar con otro) y hay un perfil **«Mi selección»** que guardas tú.
- Rendimiento: la detección de lo instalado consulta winget en paralelo con WSL y las recetas (de ~3,5 s a ~2,2 s) y la columna de estado aparece al instante con el último estado conocido.

### Correcciones
- **[E-001] Crítico:** las descargas al kit lanzadas desde la interfaz fallaban con «El término 'Get-FileHash' no se reconoce». Ahora la huella se calcula con .NET.
- **[E-002]** El agente de Wazuh no se instalaba (MSI 1603) en Windows sin VBScript. Ahora se comprueba antes y se explica cómo activarlo.
- **[E-003]** Python 3.13 se quedaba esperando en modo silencioso por su lanzador `py`. Se instala sin él.
- **[E-004]** Una instalación temporal cortada por tiempo no se anotaba y quedaba instalada al cerrar. Ahora se anota antes de empezar.
- **[E-005]** Con la carpeta del kit en una unidad que no existe (USB retirado), el error era incomprensible. Ahora se explica.
- **[E-006]** Una prueba automática no se ejecutaba porque estaba pegada a la anterior. Se ha añadido una prueba que lo impide.
- **[E-007]** La máquina de Kali en Hyper-V no arrancaba con Secure Boot, porque la imagen de Kali no está firmada. Ahora se crea sin Secure Boot.
- Asistente de Windows PE: la ISO arranca sin el aviso «Press any key».

### Seguridad y distribución
- **Lanzador endurecido:**
  - en la versión portable, la app se extrae una sola vez a una caché versionada y su integridad se comprueba en cada arranque; si se ha manipulado, se vuelve a extraer;
  - ya no pasa `-ExecutionPolicy Bypass` en la línea de órdenes: los scripts firmados se ejecutan con `RemoteSigned`.
- **Preparado para la firma de código:** `Build-Exe.ps1 -CertificateThumbprint` firma scripts y ejecutables (solo RSA, con sello de tiempo de Certum).
- La versión muestra si está firmada y por quién.
- `Build\Test-Release.ps1` comprueba antes de publicar la firma, Microsoft Defender y VirusTotal (por huella).
- `Build\New-WingetManifest.ps1` genera el manifiesto de winget.

### Pruebas
- 60 pruebas automáticas sin conexión (antes 41) y 205 de 205 en línea.
- Real en Windows Sandbox (ronda 7): Python, Wazuh, sesión temporal y desinstalaciones sin ventanas.
- Real en el equipo de desarrollo, con permiso del usuario:
  - ISO de Windows PE con el ADK: firma de arranque CA 2023, componentes, menú y directiva de discos;
  - USB de Windows PE y escritura de Kali sobre discos virtuales;
  - máquina Kali en VirtualBox de principio a fin, desde la app y dos veces seguidas con caché;
  - máquina Kali en Hyper-V: arranca hasta el inicio de sesión, vuelta a «limpia», red y borrado;
  - tareas en paralelo;
  - verificador de errores y verificador de descargas.
## 1.4.0 · 20/11/2026

- **Pestaña «Actualizaciones»**: las actualizaciones **críticas** (las notas de la versión citan un CVE o un fallo de seguridad, o el producto tiene vulnerabilidades añadidas a CISA KEV en los últimos 90 días) se instalan solas sin preguntar; las **normales** se descargan (instalador + manifiesto verificados por winget, o SHA-256 en las portables) y esperan a que pulses *Instalar seleccionadas* o *Posponer*. La instalación desde la descarga es silenciosa según el tipo de instalador (MSI, Inno, NSIS, Burn, modificador declarado). Notas de la versión de cada una.
- **Pestaña «Vulnerabilidades y parches»**: ficha de cualquier CVE (NVD + CISA KEV + FIRST EPSS + CWE), accesos a MITRE CVE, CWE, ATT&CK y CAPEC, NVD, OSV, GitHub Advisory, Exploit-DB, MSRC, Catálogo de Microsoft Update, INCIBE-CERT y CCN-CERT; **análisis de las versiones instaladas y del kit** contra NVD y KEV (38 productos con CPE verificado); KB instaladas, comprobación de una KB y enlace a Windows Update; paquetes de Kali pendientes.
- **Desinstalaciones silenciosas**: se lee en el registro cómo se instaló cada programa y se usa su modo silencioso (QuietUninstallString, MSI, Inno Setup, install4j, WiX Burn, NSIS, `helper.exe` de Firefox) antes que winget. **Las automáticas (sesión temporal, limpieza al cerrar) nunca muestran una ventana**: un vigilante cierra cualquier asistente que aparezca y lo que no tiene modo silencioso se deja instalado con aviso. Solo el botón *Desinstalar*, pulsado por el usuario, puede abrir el asistente del programa como último recurso. Durante cada desinstalación se ve una **barra con porcentaje** (estimado con lo que tardó otras veces; no pasa del 95 % hasta que termina de verdad).
- **Perfil como una sesión**: tras elegir perfil, el menú lateral muestra solo ese perfil («Mi perfil»), sin la lista de los demás; se cambia con «Cambiar de perfil…».
- **Perfil personalizado «Mi selección»**: muestra todo el catálogo, guardas las herramientas que quieras con «Guardar como mi perfil» (Config\perfil-personalizado.json) y la próxima vez se marcan solas.
- Seguridad de la escritura en bruto: se rechaza un destino vacío (que antes podía convertirse en «disco 0») y cualquier disco que no sea USB (o un VHD de pruebas), de arranque o de sistema, justo antes de abrirlo.
- Corregido: Maester no se instalaba por el conflicto con el Pester 3.4 de Windows (el reintento con `-SkipPublisherCheck` nunca llegaba a ejecutarse).
- Python se instala por usuario y sin la suite de pruebas (`override` del catálogo), que alargaba mucho la instalación.
- **USB de arranque con Windows PE**: asistente que genera Windows PE con el ADK oficial (PowerShell, WMI, BitLocker), arranque firmado con la **CA 2023** (`/bootex`), discos internos **desconectados** al arrancar (directiva SAN OfflineAll), menú con solo lectura, desbloqueo BitLocker, huellas SHA-256 y registro de custodia; memoria con partición de arranque FAT32 y de kit NTFS.
- **USB de arranque con Kali Live**: descarga la última ISO oficial con verificación **GPG** (clave de Kali) y **SHA-256**, descarga reanudable (BITS), escritura sector a sector **verificada leyendo de vuelta**, partición de **persistencia** y partición `CK_KIT` exFAT con el kit (creadas con Kali en WSL).
- Seguridad de los asistentes USB: solo se ofrecen discos en bus USB que no sean de arranque ni de sistema; se pide el número y escribir BORRAR, y se vuelve a comprobar el disco justo antes de borrarlo.
- Corregido: los códigos de error negativos de winget (HTTP 502/404 del fabricante, certificado no válido) provocaban una excepción en vez de un mensaje claro (`0xFFFFFFFF` es -1 en PowerShell).
- Corregido: las descripciones de NVD en español salían con caracteres rotos en PowerShell 5.1 (se fuerza UTF-8).
- El paquete de compilación ya no incluye las carpetas de pruebas (`Recetas`, `Sandbox-intercambio`).
- Documentación: una guía por versión (instalable, portable, USB Windows PE, USB Kali Live) e **informe de pruebas**; manual, documentación técnica, casos de uso, bitácora y revisión de seguridad actualizados.
## 1.3.0 · 20/11/2026

- **Firmante exigido** en las descargas directas sin huella publicada (14 herramientas de Microsoft, Malwarebytes, Kaspersky, O&O y Simon Tatham): si la firma no es la esperada se descarta antes de sustituir la versión anterior.
- **Kali en WSL más robusto**: regla de apt que impide módulos del núcleo (`*-dkms`) y núcleos de Linux, que no se pueden compilar en WSL (`lime-forensics-dkms` dejaba dpkg a medias y bloqueaba todo); reparación automática si ya ocurrió; un paquete que no instala nada se informa como error, no como correcto.
- **Manual de uso e instalación** y **revisión de seguridad, cumplimiento y valor** en `Docs\`; botón «Abrir el manual» en la ayuda de la app.
- Prueba completa del catálogo en Windows Sandbox (instalación, portables, configuraciones, enlaces y desinstalación); resultados en la bitácora.

## 1.2.0 · 20/11/2026

- **Sesión temporal**: casilla «Sesión temporal (se desinstala al cerrar)». Lo que se instala con ella activada y no estaba antes se anota al momento (Config\sesion-temporal.json); al cerrar, Eureka_CyberKit pregunta si quitarlo (Sí / No conservar / Cancelar) con el tiempo estimado, muestra el avance y se cierra al terminar. Si la app se cerró de golpe, lo ofrece al abrirla. La columna de estado marca lo temporal y la barra de estado cuenta cuántos hay. En consola: `-Temporal` y `-LimpiarTemporales`.
- **Abrir en Sandbox**: abre Eureka_CyberKit dentro de Windows Sandbox (copia del programa en solo lectura, red, carpeta de intercambio con escritura, preparación automática de winget). Todo lo instalado allí desaparece al cerrar el Sandbox.
- Los trabajos del usuario muestran también «queda X» en la barra de progreso.
- Corregido (detectado en la simulación de uso): el laboratorio aislado usa la carpeta del kit elegida en la sesión; la simulación avisa una sola vez de la carpeta que se crearía.
- Documentación en `Docs\`: casos de uso (con el estado de verificación de cada uno), documentación técnica y bitácora de pruebas.
- Verificado en Windows Sandbox: arranque de la app con winget preparado automáticamente y sesión temporal real (instalar y desinstalar).
- Probado de verdad: WSL (33 s, sin reinicio), Kali Linux (24 s), «Kali: auditoría» (17 s) y «Kali: OSINT» (176 s, 700 paquetes). Corregida la detección de paquetes de Kali (`wsl --exec`) y quitado `zeek` del paquete forense (roto en Kali); las pruebas `-Online` simulan con apt la instalación de cada paquete de Kali.
- «Abrir en Sandbox» avisa si ya hay un Sandbox abierto; la limpieza simulada ya no informa de elementos «pendientes»; el arranque del Sandbox deja un registro en la carpeta de intercambio.

## 1.1.0 · 20/11/2026

- **Pantalla inicial «¿Qué perfil vas a usar?»** con una descripción de cada perfil y lo que se preparará; marca las recomendadas del perfil elegido. Se puede desactivar o volver a abrir desde «Elegir perfil…».
- **Los consejos de cada perfil, hechos automáticamente** (134 herramientas):
  - WSL y **Kali Linux** instalados y preparados sin intervención, con paquetes por perfil: pentesting, malware e ingeniería inversa, forense, OSINT y auditoría (nombres comprobados contra el índice oficial de Kali).
  - Blue Team: **Sysmon** como servicio con la configuración de referencia de SwiftOnSecurity (verifica la firma de Microsoft).
  - Malware: **laboratorio aislado** en Windows Sandbox sin red ni portapapeles, con el kit y las muestras en solo lectura.
  - OSINT: **perfil de Firefox para investigar** (sin rastreo ni fugas WebRTC) y **cuaderno de Obsidian** con plantillas de evidencias.
  - Hogar: **revisión de seguridad del equipo** (solo lectura) con informe y enlace para arreglar cada punto.
- **Actualización automática al iniciar**: comprueba con una sola consulta a winget y con caché de GitHub qué hay nuevo, y actualiza en segundo plano de lo más rápido a lo más lento. Cada herramienta muestra «Actualizando · queda X» o «En cola · libre en X»; si intentas usarla, te dice cuánto falta (cuenta atrás recalculada con la velocidad real de la descarga y el historial de duraciones). Tus propias instalaciones esperan a que termine la actualización en curso y empiezan solas.
- Progreso real de winget (lectura de sus barras de descarga) y de apt dentro de Kali.

## 1.0.0 · 20/11/2026

Primera versión.

- Catálogo de 124 herramientas de ciberseguridad en 6 perfiles: Blue Team / SOC, Red Team / pentesting, análisis de malware e ingeniería inversa, vulnerabilidades y cumplimiento (GRC), OSINT / inteligencia de amenazas y usuario doméstico.
- Dos versiones de la aplicación: `Eureka_CyberKit_Portable.exe` (un solo archivo, sin instalar) y `Eureka_CyberKit_Setup.exe` (instalador por usuario sin administrador, con desinstalación desde Configuración).
- Cada herramienta, instalable (winget, Microsoft Store, PowerShell Gallery, característica de Windows) o portable (última versión oficial de GitHub o del fabricante, con verificación SHA-256 cuando GitHub la publica, firma digital anotada, inventario JSON e índice HTML).
- Detección de lo instalado, actualización con winget, simulación, cancelación, exportación a CSV y vista del kit portable.
- Avisos y confirmación para herramientas ofensivas; nunca se desactiva Defender ni se añaden exclusiones.
- Modo consola para automatizar (`-SinInterfaz`), 146 pruebas (incluidas las de fuentes en línea y paquetes de winget).
