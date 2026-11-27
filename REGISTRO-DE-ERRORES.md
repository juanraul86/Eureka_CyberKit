# Registro de errores de Eureka_CyberKit

Cada error corregido se documenta con todo detalle:

- **Qué pasaba:** lo que veía el usuario, con el mensaje exacto.
- **Por qué:** la causa real.
- **Versiones afectadas.**
- **Cómo se ha solucionado.**
- **Cómo se evita que vuelva a pasar:** pruebas y salvaguardas.
- **Qué hacer si te ha pasado.**

Las novedades de cada versión están en [CHANGELOG.md](CHANGELOG.md). Si algo falla en la aplicación, selecciona la herramienta y pulsa **«ⓘ Por qué ha fallado»**: explica la causa y prepara un informe (sin datos personales) para consultarlo con una IA.

---

## E-001 · Las descargas al kit desde la interfaz fallaban: «El término 'Get-FileHash' no se reconoce…»

| | |
|---|---|
| Gravedad | **Crítica**: ninguna descarga al kit portable funcionaba desde la ventana |
| Versiones afectadas | 1.4.0 (sin publicar) |
| Corregido en | 1.5.0 |
| Detectado | 27/11/2026, al probar las tareas en paralelo en el equipo del autor |

**Qué pasaba.** Tras «Descargar» en modo portable, cada herramienta terminaba en error, aunque la descarga y la huella SHA-256 publicada en GitHub eran correctas:

> El término 'Get-FileHash' no se reconoce como nombre de un cmdlet, función, archivo de script o programa ejecutable.

En consola (`-SinInterfaz`) y en las pruebas automáticas funcionaba.

**Por qué.** En Windows PowerShell 5.1, `Get-FileHash` no es un cmdlet compilado. Es una función de script del módulo `Microsoft.PowerShell.Utility`, que se carga bajo demanda. Las tareas de la interfaz corren en hilos aparte (runspaces), y en ese contexto la carga bajo demanda de esa función fallaba. Se comprobó que no lo causaban las tareas en paralelo: fallaba también con una sola tarea, y en pruebas aisladas con 16 hilos simultáneos no se reproducía.

**Solución.** La huella se calcula con .NET (`Get-CkSha256`, `System.Security.Cryptography.SHA256`) en el módulo Core, sin depender de esa función. Además es algo más rápido.

**Para que no vuelva.** Prueba automática que compara `Get-CkSha256` con `Get-FileHash`, y prueba real en la interfaz: descarga de 3 herramientas con huella verificada mientras corría otra tarea.

**Si te ha pasado.** Actualiza a la 1.5.0 y repite la descarga.

---

## E-002 · El agente de Wazuh no se instalaba: código 0x8A150049 / MSI 1603

| | |
|---|---|
| Gravedad | Media: una herramienta del perfil Blue Team no se instalaba en algunos equipos |
| Versiones afectadas | 1.0.0 – 1.4.0 |
| Corregido en | 1.5.0 |
| Detectado | Rondas 4, 6 y 7 en Windows Sandbox |

**Qué pasaba.** «Agente de Wazuh: código -1978335159 (0x8A150049)» tras unos dos minutos.

**Por qué.** El registro del instalador MSI de Wazuh muestra, en la acción `CheckSvcRunning`:

> Error 2738: Could not access VBScript runtime for custom action

El instalador usa un script VBScript. Windows está retirando VBScript: ya es una característica opcional que puede no estar instalada, y Windows Sandbox no la trae. En la ronda 6, además, coincidió con otro instalador en marcha (código 1618), que no era la causa de fondo.

**Solución.**
- El catálogo marca que Wazuh necesita VBScript (`needs: vbscript`).
- Antes de instalar, Eureka_CyberKit comprueba `vbscript.dll`. Si falta, explica cómo activarlo con `DISM /Online /Add-Capability /CapabilityName:VBSCRIPT~~~~` en vez de fallar a ciegas.
- El verificador de errores reconoce el código 2738.

**Si te ha pasado.** Activa VBScript con la orden anterior (como administrador) y vuelve a instalar.

---

## E-003 · Python 3.13 no terminaba de instalarse (más de 12 minutos)

| | |
|---|---|
| Gravedad | Media |
| Versiones afectadas | 1.0.0 – 1.4.0 |
| Corregido en | 1.5.0 |

**Qué pasaba.** La instalación de Python se cortaba por tiempo. Quedaban instalados sus componentes (intérprete, biblioteca estándar, pip, Tcl/Tk), pero no el lanzador `py`.

**Por qué.** Instalábamos Python solo para el usuario (`InstallAllUsers=0`), pero su lanzador `py` se instala por defecto para todos los usuarios. En modo silencioso esa combinación se quedaba esperando.

**Solución.** Parámetros del catálogo: `Include_launcher=0 InstallLauncherAllUsers=0`, sin suite de pruebas ni documentación. En la ronda 7 se instaló y se desinstaló sin restos.

---

## E-004 · Una instalación temporal cortada por tiempo quedaba instalada al cerrar

| | |
|---|---|
| Gravedad | Media: contradice la promesa de la sesión temporal |
| Versiones afectadas | 1.2.0 – 1.4.0 |
| Corregido en | 1.5.0 |

**Qué pasaba.** Con «Sesión temporal» activada, si una instalación se cortaba por tiempo o fallaba a medias, al cerrar no se desinstalaba lo que había dejado. En la ronda 6 quedaron 6 componentes de Python en «Programas y características».

**Por qué.** La herramienta se anotaba como temporal **después** de una instalación correcta. Si no terminaba bien, no quedaba anotada.

**Solución.** Se anota **antes** de empezar a instalar. Si al final no quedó nada instalado, la limpieza lo detecta («no se encuentra») y lo quita del registro.

**Para que no vuelva.** La ronda 7 comprueba que cada herramienta figura en el registro aunque falle (`anotada-temporal`).

---

## E-005 · Kit en una unidad que no existe: «No se puede enlazar el argumento al parámetro 'Path' porque es nulo»

| | |
|---|---|
| Gravedad | Baja |
| Versiones afectadas | 1.0.0 – 1.4.0 |
| Corregido en | 1.5.0 |

**Qué pasaba.** Si la carpeta del kit estaba en una memoria USB retirada (o con otra letra), las descargas fallaban con un error interno incomprensible. Además, la ventana mostraba «No se encuentra la unidad».

**Solución.**
- Antes de descargar se comprueba la unidad y se explica: «La carpeta del kit (…) no está disponible: la unidad Q:\ no existe o no está conectada».
- La lectura del inventario del kit ignora las unidades que no existen.
- El verificador de errores tiene la explicación y la solución.

---

## E-006 · Pruebas automáticas que no se ejecutaban sin avisar

| | |
|---|---|
| Gravedad | Baja (calidad interna) |
| Versiones afectadas | 1.4.0 |
| Corregido en | 1.5.0 |

**Qué pasaba.** Algunas pruebas quedaban escritas en la misma línea que el cierre de la anterior (`}Test-It …`). PowerShell las tomaba como argumentos sobrantes y **no las ejecutaba**, sin dar ningún error. Así, una prueba de archivos `.gz` llevaba tiempo sin ejecutarse.

**Solución.** Se separaron y se añadió una prueba que falla si vuelve a aparecer ese patrón.

---

## E-007 · La máquina de Kali en Hyper-V no arrancaba: «The unsigned image's hash is not allowed (DB)»

| | |
|---|---|
| Gravedad | Media |
| Versiones afectadas | Versión de desarrollo de la 1.5.0 (no publicada) |
| Corregido en | 1.5.0 |

**Qué pasaba.** La máquina se creaba bien, pero al encenderla el firmware de Hyper-V se negaba a cargar el arranque de Kali.

**Por qué.** La imagen oficial de Kali para Hyper-V no trae un cargador firmado para Secure Boot, ni siquiera con la plantilla de la CA UEFI de terceros de Microsoft.

**Solución.** La máquina de Hyper-V se crea con Secure Boot desactivado. Es una máquina de laboratorio sin red hasta que la activas, y la imagen se verifica antes con la firma GPG y la SHA-256 de Kali. Comprobado el 27/11/2026: arranca hasta la pantalla de inicio de sesión.

**Cómo se evita que vuelva.** Una prueba automática comprueba que el módulo desactiva Secure Boot en las máquinas de Kali con Hyper-V.

---

## E-008 · La ISO de Windows PE no arranca en Hyper-V (abierto)

| | |
|---|---|
| Gravedad | Media |
| Versiones afectadas | 1.4.0 – 1.5.0 |
| Estado | **Abierto**: el USB de Windows PE se publica como experimental |

**Qué pasa.** En una máquina de generación 2 de Hyper-V, el firmware muestra «The boot loader failed» al arrancar la ISO.

**Qué se ha descartado.**
- El aviso «Press any key to boot from CD»: ya se genera con la variante *noprompt*.
- Los certificados: falla igual con Secure Boot (plantillas Microsoft Windows y UEFI CA) **y sin Secure Boot**.
- La estructura de la ISO: tiene `bootx64.efi`, BCD y `sources\boot.wim`.

**Siguiente paso (1.5.1).**
1. Generar la ISO con la firma de 2011 (`-Forzar2011`) para aislar el cargador de 2023 (`/bootex`).
2. Probar el USB en un equipo físico.

**Qué hacer mientras tanto.** Usa el USB de Kali Live o la versión portable en un USB normal.

---

## Errores de versiones anteriores (resumen)

- **Escritura en bruto (1.4.0, crítico):** un número de disco vacío podía convertirse en «disco 0». Detectado en la ronda 4 del Sandbox antes de publicar. Se rechaza un destino vacío y cualquier disco que no sea USB (o un disco virtual de pruebas), de arranque o de sistema.
- **Maester (1.4.0):** el reintento con `-SkipPublisherCheck` frente al Pester 3.4 de Windows nunca llegaba a ejecutarse.
- **Códigos negativos de winget (1.4.0):** provocaban una excepción en vez de un mensaje claro.
- **Asistente de desinstalación de Firefox (1.4.0):** aparecía en la limpieza automática. Ahora se usa su desinstalador silencioso y un vigilante cierra cualquier ventana.
