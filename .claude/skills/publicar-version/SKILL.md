---
name: publicar-version
description: "Usar al preparar una versión nueva de Eureka_CyberKit: subir el número de versión en todos los sitios, bitácora, pruebas y release."
---

# Publicar una versión

Antes de nada, confirma con Juanra el número (x.y.z) y que se quiere publicar: subir la etiqueta publica la release y no se deshace limpiamente.

## Lista
1. Pruebas en verde en `main` (GitHub Actions) o en local:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -STA -File Tests\Run-Tests.ps1
   ```
2. Versión nueva en `Modules/Core.psm1` (`$script:Version`), `README.md`, `CHANGELOG.md` y las páginas de `Docs/` que citan la versión. Busca la anterior para no olvidar ninguna: `grep -rn "<versión anterior>" --exclude-dir=.git`.
3. `CHANGELOG.md`: sección `## x.y.z · <fecha>` con Novedades y Correcciones (con sus `E-NNN`).
4. Si hay `.github/release-notes.md`, actualízalo con lo que verá el usuario en la release.
5. Textos nuevos traducidos a los 8 idiomas.
6. PR con todo lo anterior; revisión de `revisor-eureka`; merge.
7. Publicación: La release se prepara en local: `Build/Build-Exe.ps1`, después `Build/Test-Release.ps1` (firma, Defender y VirusTotal por huella, nunca sube archivos) y `Build/New-WingetManifest.ps1`. La web de `Docs/` se publica sola con `.github/workflows/pages.yml` al cambiar `Docs/**` en main.
8. Comprueba la release: archivos adjuntos, firma (`Get-AuthenticodeSignature`) y huellas SHA-256 publicadas.

No subas etiquetas ni publiques releases sin el visto bueno explícito de Juanra.
