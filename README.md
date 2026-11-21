# Inventari (iOS)

Versión para iPhone del programa de inventario de la tienda (antes `Inventari.exe`, Python/Tkinter).

- **Escanear** con la cámara: dos motores a la vez (AVFoundation + Vision), consenso de varias lecturas,
  dígito de control EAN/UPC, zoom según la distancia mínima de enfoque, toque para enfocar, linterna.
  También acepta código escrito a mano o lector Bluetooth (teclado).
- **Catálogo** por defecto dentro de la app (`catalogo.xls`). Se puede importar otro: `.xls` Excel 97-2003,
  el `.XLS`/`.CSV` de Octan tal cual (BIFF2 crudo / CSV con comillas sin escapar) o un CSV normal.
- **Recuento** que se guarda solo, con deshacer, edición y borrado. Inventarios anteriores archivados.
- **Exportar** `inventariDDMMAA.txt` (`código;cantidad;ddmmaa;hhmmss`, CRLF, igual que el programa de PC)
  para importar en Octan, y el PDF «Informe d'Inventari».

## Compilar

El catálogo tiene datos de la empresa y **no se sube a GitHub** (`.gitignore`).

1. `git push` → GitHub Actions (`macos-15`, XcodeGen, sin firmar) genera el artefacto `Inventari-ipa`.
2. `bash tools/make-ipa.sh` → descarga ese build, le mete `catalogo.xls` y deja
   `Desktop\USB\Projecte Inventari Final\App iOS\Inventari.ipa`.
3. Instalar en el iPhone con Signulous.

Icono: `powershell -File tools\make-icon.ps1 -Out ios\App\Assets.xcassets\AppIcon.appiconset\icon-1024.png`.
