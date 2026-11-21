"""Añade el catálogo (catalogo.xls) dentro de Inventari.app en un .ipa sin firmar.

El catálogo tiene datos de la empresa, por eso no está en GitHub: se mete aquí, en el PC,
justo antes de firmar con Signulous (que firma todo el contenido del .app, incluido este archivo).

Uso: python inject_catalog.py <entrada.ipa> <catalogo.xls> <salida.ipa>
"""
import os, sys, time, zipfile

def main():
    src, catalog, out = sys.argv[1:4]
    data = open(catalog, "rb").read()
    if data[:8] != bytes.fromhex("d0cf11e0a1b11ae1") and data[:2] not in (b"\x09\x08", b"\x09\x00", b"\x09\x02", b"\x09\x04"):
        sys.exit(f"{catalog} no parece un .xls")
    tmp = out + ".tmp"
    with zipfile.ZipFile(src) as zin:
        apps = {n.split("/")[1] for n in zin.namelist() if n.startswith("Payload/") and n.split("/")[1].endswith(".app")}
        if len(apps) != 1:
            sys.exit(f"IPA inesperado: {apps}")
        target = f"Payload/{apps.pop()}/catalogo.xls"
        with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
            for info in zin.infolist():
                if info.filename == target:
                    continue
                zout.writestr(info, zin.read(info.filename))      # conserva permisos (ejecutable incluido)
            zi = zipfile.ZipInfo(target, date_time=time.localtime()[:6])
            zi.create_system = 3
            zi.external_attr = 0o100644 << 16
            zi.compress_type = zipfile.ZIP_DEFLATED
            zout.writestr(zi, data)
    os.replace(tmp, out)
    with zipfile.ZipFile(out) as z:
        bad = z.testzip()
        if bad:
            sys.exit(f"ZIP dañado en {bad}")
        names = z.namelist()
        exe = [i for i in z.infolist() if i.filename.endswith(".app/Inventari")]
        mode = oct((exe[0].external_attr >> 16) & 0o777) if exe else "?"
    print(f"OK {out}: {len(names)} archivos, catálogo {len(data):,} bytes, ejecutable modo {mode}")

if __name__ == "__main__":
    main()
