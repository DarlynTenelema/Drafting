"""
Empaquetador del Dataset de Visión Wild Rift (144 clases = 143 campeones oficiales + EMPTY)
para entrenar WR-VisionNet (MobileNetV3-Small 96x96) en Google Colab T4 gratuito (~5 min).

Genera:
  local_ai/wr_vision_dataset.zip
    ├── labels.json            (144 clases ordenadas: EMPTY + 143 campeones)
    └── dataset/
        ├── EMPTY/             (recortes reales de slots vacíos de Captura.png + sintéticos)
        ├── Aatrox/wr.png (+ pc.png si existe)
        └── ... (143 campeones oficiales WR, incluyendo Norra)
"""

from __future__ import annotations

import json
import random
import unicodedata
import zipfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
CHAMPS_PATH = ROOT / "backend" / "json" / "wr_champions.json"
WR_CACHE_DIR = ROOT / "local_ai" / "data" / "wr_icons_cache"
PC_CACHE_DIR = ROOT / "local_ai" / "data" / "icons_cache"
SAMPLE_SCREENSHOT = ROOT / "Captura.png"
OUT_ZIP = ROOT / "local_ai" / "wr_vision_dataset.zip"

EMPTY_CLASS = "EMPTY"


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    cleaned = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return cleaned.replace("'", "").replace(".", "").replace(" ", "").replace("-", "").replace("_", "")


def generate_synthetic_empty_images() -> list[tuple[str, Image.Image]]:
    """Genera variantes sintéticas de slots vacíos (casco gris, ban ⊘, fondo azul oscuro UI)."""
    rng = random.Random(42)
    out: list[tuple[str, Image.Image]] = []

    # 1. Recortes reales de slots vacíos desde Captura.png (A2, E3, E4, E5)
    if SAMPLE_SCREENSHOT.exists():
        img = Image.open(SAMPLE_SCREENSHOT).convert("RGB")
        w, h = img.size
        r_pick = max(12, int(h * 0.052))
        empty_coords = [
            ("real_A2", int(w * 0.114), int(h * 0.326)),
            ("real_E3", int(w * 0.916), int(h * 0.464)),
            ("real_E4", int(w * 0.916), int(h * 0.602)),
            ("real_E5", int(w * 0.916), int(h * 0.740)),
        ]
        for tag, cx, cy in empty_coords:
            crop = img.crop((max(0, cx - r_pick), max(0, cy - r_pick), min(w, cx + r_pick), min(h, cy + r_pick)))
            out.append((f"{tag}.png", crop.resize((128, 128), Image.Resampling.BILINEAR)))
            # Variante con leve desplazamiento para más diversidad
            crop2 = img.crop((max(0, cx - r_pick + 5), max(0, cy - r_pick - 4), min(w, cx + r_pick + 5), min(h, cy + r_pick - 4)))
            out.append((f"{tag}_shift.png", crop2.resize((128, 128), Image.Resampling.BILINEAR)))

    # 2. Círculos vacíos sintéticos (ban vacío ⊘, aro azul aliado vacío, aro rojo enemigo vacío)
    bg_colors = [
        (11, 18, 34),
        (16, 26, 48),
        (22, 34, 58),
        (14, 22, 40),
        (18, 28, 44),
        (8, 14, 26),
    ]
    ring_colors = [
        (45, 78, 122),   # azul aliado vacío
        (135, 42, 52),   # rojo enemigo vacío
        (72, 84, 102),   # gris ban vacío
        (95, 110, 130),  # gris claro
    ]

    for idx in range(18):
        bg = bg_colors[idx % len(bg_colors)]
        ring = ring_colors[idx % len(ring_colors)]
        im = Image.new("RGB", (128, 128), bg)
        draw = ImageDraw.Draw(im)
        # Fondo interior ligeramente distinto
        inner_bg = tuple(max(0, min(255, c + rng.randint(-6, 10))) for c in bg)
        draw.ellipse((8, 8, 120, 120), fill=inner_bg, outline=ring, width=rng.randint(3, 6))
        if idx % 3 == 0:
            # Símbolo ⊘ de ban vacío
            draw.ellipse((34, 34, 94, 94), outline=(85, 95, 112), width=4)
            draw.line((42, 42, 86, 86), fill=(85, 95, 112), width=4)
        elif idx % 3 == 1:
            # Silueta de casco/escudo central tenue
            draw.polygon([(64, 36), (86, 52), (80, 88), (64, 98), (48, 88), (42, 52)], fill=(52, 66, 86))
            draw.line((64, 42, 64, 92), fill=inner_bg, width=4)
        im = im.filter(ImageFilter.GaussianBlur(radius=rng.uniform(0.3, 1.0)))
        out.append((f"synth_empty_{idx:02d}.png", im))

    return out


def build_zip() -> None:
    champs_data = json.loads(CHAMPS_PATH.read_text(encoding="utf-8"))
    wr_names = sorted({c["name"] for c in champs_data["champions"]})
    labels = [EMPTY_CLASS] + wr_names

    OUT_ZIP.parent.mkdir(parents=True, exist_ok=True)
    missing_wr: list[str] = []
    total_files = 0

    with zipfile.ZipFile(OUT_ZIP, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("labels.json", json.dumps(labels, ensure_ascii=False, indent=2))

        # 1. Clase EMPTY
        for fname, im in generate_synthetic_empty_images():
            from io import BytesIO
            buf = BytesIO()
            im.save(buf, format="PNG")
            zf.writestr(f"dataset/{EMPTY_CLASS}/{fname}", buf.getvalue())
            total_files += 1

        # 2. 143 clases de campeones oficiales Wild Rift
        for name in wr_names:
            key = norm(name)
            wr_file = WR_CACHE_DIR / f"{key}.png"
            pc_file = PC_CACHE_DIR / f"{key}.png"

            if wr_file.exists():
                zf.write(wr_file, f"dataset/{name}/wr.png")
                total_files += 1
            else:
                missing_wr.append(name)

            # Incluir también el icono PC si existe como fuente adicional (con menor peso en el notebook)
            if pc_file.exists():
                zf.write(pc_file, f"dataset/{name}/pc.png")
                total_files += 1

    size_mb = OUT_ZIP.stat().st_size / (1024 * 1024)
    print(f"OK: {OUT_ZIP} generado ({len(labels)} clases, {total_files} imágenes base, {size_mb:.2f} MB).")
    if missing_wr:
        print(f"AVISO — faltan iconos WR ({len(missing_wr)}): {missing_wr}")
    else:
        print("100% completo: los 143/143 campeones oficiales de Wild Rift + clase EMPTY incluidos.")


if __name__ == "__main__":
    build_zip()
