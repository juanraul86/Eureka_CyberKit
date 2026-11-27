# Seguridad

## Comunicar una vulnerabilidad

Si encuentras un fallo de seguridad en Eureka_CyberKit, **no abras una incidencia pública**. Usa la opción
*Security › Report a vulnerability* de este repositorio (aviso privado de GitHub). Indica:

- la versión (aparece junto al título de la aplicación);
- los pasos para reproducirlo;
- el impacto que esperas.

Recibirás respuesta en un plazo razonable y se te reconocerá en el CHANGELOG si lo deseas.

## Versiones con soporte

Solo la última versión publicada recibe correcciones.

## Qué hace y qué no hace Eureka_CyberKit

- No necesita administrador. Cada instalador pide permiso solo si lo requiere.
- **Nunca desactiva Microsoft Defender ni añade exclusiones.** Tampoco lo hace con ninguna herramienta, aunque el antivirus la detecte.
- Descarga cada herramienta de su origen oficial:
  - verifica la SHA-256 publicada o la firma digital del fabricante;
  - anota la huella de todo lo descargado.
- El lanzador `.exe` comprueba la huella SHA-256 de cada archivo de código antes de ejecutarlo y se niega a arrancar si alguno ha sido modificado.
- La verificación con VirusTotal envía **solo la huella**, nunca el archivo.
- Las consultas de vulnerabilidades envían solo producto y versión.
- Los informes de error para IA se generan sin datos personales: usuario, equipo y rutas se sustituyen.
- Las herramientas ofensivas o intrusivas van marcadas con ⚠ y piden confirmación de que tienes autorización.
- Las máquinas virtuales:
  - arrancan sin red;
  - comparten las evidencias en solo lectura;
  - solo se gestionan las creadas por la aplicación (nombre «Eureka-…»).
- Los asistentes de USB de arranque:
  - solo escriben en discos USB o virtuales;
  - piden escribir BORRAR para confirmar.

## Comprobar una descarga

Cada versión publica la SHA-256 de sus entregables. Para calcular la del archivo que has descargado:

```powershell
Get-FileHash .\Eureka_CyberKit_Setup.exe
```

También puedes usar el verificador integrado:

```powershell
.\Eureka_CyberKit.cmd -Verificar .\Eureka_CyberKit_Setup.exe -Sha256 <huella publicada>
```
