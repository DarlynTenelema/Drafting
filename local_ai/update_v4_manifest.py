#!/usr/bin/env python3
"""
Recalcula los SHA-256, bytes y conteo de campeones en `website/data/v4/manifest.json`
después de editar cualquier JSON manualmente (ej. pruebas críticas de quitar/agregar
un campeón, runa u objeto).

Uso:
    python local_ai/update_v4_manifest.py
    python local_ai/update_v4_manifest.py --patch 7.3i --sync-assets
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
V4_DIR = ROOT / "website" / "data" / "v4"
MANIFEST_PATH = V4_DIR / "manifest.json"
FLUTTER_ASSETS_V4 = ROOT / "drafting" / "assets" / "v4"
ANDROID_ASSETS_V4 = ROOT / "drafting" / "android" / "app" / "src" / "main" / "assets" / "v4"


def main() -> None:
    parser = argparse.ArgumentParser(description="Actualiza SHA-256 y metadatos de website/data/v4/manifest.json")
    parser.add_argument("--patch", default="", help="Opcional: actualizar el campo patch (ej. 7.3i)")
    parser.add_argument(
        "--sync-assets",
        action="store_true",
        help="Copia los JSONs actualizados también a drafting/assets/v4 y android/assets/v4",
    )
    args = parser.parse_args()

    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    if args.patch.strip():
        manifest["patch"] = args.patch.strip()

    total_bytes = 0
    changed = []
    for rel_path, meta in manifest.get("files", {}).items():
        fpath = V4_DIR / rel_path
        if not fpath.exists():
            print(f"[WARN] Archivo listado no existe: {rel_path}")
            continue
        raw = fpath.read_bytes()
        new_sha = hashlib.sha256(raw).hexdigest()
        old_sha = meta.get("sha256", "")
        if new_sha != old_sha:
            changed.append(rel_path)
        meta["sha256"] = new_sha
        meta["bytes"] = len(raw)
        total_bytes += len(raw)

    champs_path = V4_DIR / "champions" / "index.json"
    if champs_path.exists():
        champs_doc = json.loads(champs_path.read_text(encoding="utf-8"))
        manifest["total_champions"] = len(champs_doc.get("champions", {}))

    manifest["total_bytes"] = total_bytes
    manifest["generated_at"] = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    MANIFEST_PATH.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    print(
        f"[OK] manifest.json actualizado | patch={manifest['patch']} | "
        f"campeones={manifest['total_champions']} | archivos cambiados={len(changed)}"
    )
    for c in changed:
        print(f"     - {c}")

    if args.sync_assets:
        for dst in (FLUTTER_ASSETS_V4, ANDROID_ASSETS_V4):
            if dst.exists():
                shutil.copytree(V4_DIR, dst, dirs_exist_ok=True)
                print(f"[OK] Sincronizado seed offline -> {dst}")


if __name__ == "__main__":
    main()
