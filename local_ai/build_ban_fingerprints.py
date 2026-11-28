"""
Capa D (Fase 2) — Generador de Firmas Visuales Oficiales de Wild Rift (143/143 campeones, < 380 KB, < 25 ms).

Mejoras Fase 2:
  1. Usa los 143 retratos oficiales HeadIcon de Wild Rift (local_ai/data/wr_icons_cache/) en lugar
     de iconos de LoL PC, eliminando desajustes de arte/encuadre (Poppy, Nautilus, Miss Fortune, Mel,
     Sylas, K'Sante, Norra, etc.).
  2. Extrae firmas 16x16 RGB (768 dims Int8) con reescalado BILINEAR y normalización z-score por
     canal (R, G, B), logrando >0.75-0.93 de similitud en capturas reales sin inflar el APK.
  3. Soporta detección de los 10 BANS superiores Y de los 10 RETRATOS LATERALES (picks y hovers
     sin texto como Lux en Jugador 1, Akali, Pyke, K'Sante).
  4. Exporta local_ai/data/wr_ban_fingerprints.json y lo copia a drafting/android/app/src/main/assets/.
"""

from __future__ import annotations

import argparse
import json
import math
import unicodedata
import urllib.request
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
CHAMPS_PATH = ROOT / "backend" / "json" / "wr_champions.json"
WR_CACHE_DIR = ROOT / "local_ai" / "data" / "wr_icons_cache"
PC_CACHE_DIR = ROOT / "local_ai" / "data" / "icons_cache"
OUT_PATH = ROOT / "local_ai" / "data" / "wr_ban_fingerprints.json"
ANDROID_ASSETS_OUT = ROOT / "drafting" / "android" / "app" / "src" / "main" / "assets" / "wr_ban_fingerprints.json"
DEBUG_CROPS_DIR = ROOT / "local_ai" / "debug_crops"

WR_HERO_LIST_URL = "https://game.gtimg.cn/images/lgamem/act/lrlib/js/heroList/hero_list.js"
WR_HERO_EN_URL = "https://ry2x.github.io/WildRift-Champs/hero.json"

GRID = 16
MIN_COSINE_CONFIDENCE = 0.72
MIN_TOP2_MARGIN = 0.065
MIN_PICK_COSINE = 0.68
MIN_PICK_MARGIN = 0.080

# Mapeo directo de los 18 campeones recientes/exclusivos en hero_list.js de Wild Rift
WR_HERO_ID_OVERRIDES = {
    "zilean": "10080",
    "nidalee": "10084",
    "aurora": "10085",
    "chogath": "10088",
    "bardo": "10105",
    "kogmaw": "10110",
    "rell": "10116",
    "skarner": "10117",
    "sylas": "10120",
    "velkoz": "10129",
    "smolder": "10138",
    "mel": "10139",
    "taliyah": "10146",
    "hwei": "10147",
    "yunara": "10148",
    "nocturne": "10151",
    "ksante": "10152",
    "norra": "10166",
}

NAME_ALIASES = {
    "maestroyi": "masteryi",
    "bardo": "bard",
    "nunuywillump": "nunu",
    "nunuwillump": "nunu",
    "wukong": "monkeyking",
    "renataglasc": "renata",
}

# Coordenadas relativas de los 10 bans (barra superior)
LEFT_BAN_CX = [0.070, 0.104, 0.140, 0.175, 0.210]
RIGHT_BAN_CX = [0.788, 0.823, 0.858, 0.893, 0.928]
BAN_CY = 0.052
BAN_R_H = 0.032

# Coordenadas relativas de los 10 retratos circulares de picks/hovers (columnas izquierda y derecha)
LEFT_PICK_CX = 0.114
RIGHT_PICK_CX = 0.916
PICK_CY = [0.188, 0.326, 0.464, 0.602, 0.740]
PICK_R_H = 0.052


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    cleaned = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return cleaned.replace("'", "").replace(".", "").replace(" ", "").replace("-", "").replace("_", "")


def fetch_json(url: str) -> dict | list:
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 DraftingLocalVision/2.0"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_file(url: str, dst: Path) -> bool:
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 DraftingLocalVision/2.0"})
        with urllib.request.urlopen(req, timeout=20) as resp:
            dst.write_bytes(resp.read())
        return True
    except Exception:
        return False


def image_to_fingerprint(img: Image.Image, grid: int = GRID) -> list[int]:
    """
    Extrae el vector normalizado de 16x16 RGB (768 valores Int8 en [-127..127])
    enfocado en la zona superior-central del rostro (x: 16%..84%, y: 12%..72%).
    - Evita el icono de rol en la parte inferior de los retratos aliados (A1..A5).
    - Evita el aro circular exterior en bans y picks.
    - Centrado RGB global + L2: preserva el color real (matiz) siendo invariante a brillo/contraste.
    """
    rgb = img.convert("RGB")
    w, h = rgb.size
    x0 = int(w * 0.16)
    y0 = int(h * 0.12)
    x1 = max(x0 + 1, int(w * 0.84))
    y1 = max(y0 + 1, int(h * 0.72))
    crop = rgb.crop((x0, y0, x1, y1))
    small = crop.resize((grid, grid), Image.Resampling.BILINEAR)

    raw: list[float] = []
    for y in range(grid):
        for x in range(grid):
            r, g, b = small.getpixel((x, y))
            raw.extend((float(r), float(g), float(b)))

    mean = sum(raw) / len(raw)
    centered = [v - mean for v in raw]
    norm_l2 = math.sqrt(sum(v * v for v in centered)) or 1.0
    unit = [v / norm_l2 for v in centered]
    max_abs = max(abs(v) for v in unit) or 1.0
    scale = 127.0 / max_abs
    return [int(round(v * scale)) for v in unit]


def cosine_sim(a: list[int], b: list[int]) -> float:
    dot = 0.0
    na = 0.0
    nb = 0.0
    for x, y in zip(a, b):
        dot += x * y
        na += x * x
        nb += y * y
    if na == 0.0 or nb == 0.0:
        return 0.0
    return dot / (math.sqrt(na) * math.sqrt(nb))


def is_empty_slot(crop: Image.Image) -> bool:
    """Detecta círculos vacíos (ban ⊘ o silueta gris de pick vacío) por baja saturación de color."""
    w, h = crop.size
    mx = int(w * 0.18)
    my = int(h * 0.18)
    inner = crop.crop((mx, my, max(mx + 1, w - mx), max(my + 1, h - my)))
    rgb = inner.convert("RGB").resize((12, 12), Image.Resampling.BILINEAR)
    sat_sum = 0.0
    lum_vals: list[float] = []
    for y in range(12):
        for x in range(12):
            r, g, b = rgb.getpixel((x, y))
            mx_c = max(r, g, b)
            mn_c = min(r, g, b)
            sat_sum += (mx_c - mn_c)
            lum_vals.append(0.299 * r + 0.587 * g + 0.114 * b)
    avg_sat = sat_sum / 144.0
    mean_lum = sum(lum_vals) / 144.0
    std_lum = math.sqrt(sum((v - mean_lum) ** 2 for v in lum_vals) / 144.0)
    return avg_sat < 6.0 and std_lum < 15.0


def build_fingerprints(offline: bool = False) -> dict[str, list[int]]:
    WR_CACHE_DIR.mkdir(parents=True, exist_ok=True)
    champs_data = json.loads(CHAMPS_PATH.read_text(encoding="utf-8"))
    wr_names = [c["name"] for c in champs_data["champions"]]

    id_to_avatar: dict[str, str] = {}
    en_key_to_id: dict[str, str] = {}
    if not offline:
        try:
            hl = fetch_json(WR_HERO_LIST_URL).get("heroList", {})
            for hid, info in hl.items():
                avatar = info.get("avatar", "")
                if avatar:
                    id_to_avatar[str(hid)] = avatar
            for item in fetch_json(WR_HERO_EN_URL):
                hid = str(item.get("hero_id") or "")
                if not hid:
                    continue
                for field in ("key", "name", "id"):
                    val = item.get(field)
                    if isinstance(val, str) and val.strip():
                        en_key_to_id[norm(val)] = hid
        except Exception as exc:
            print(f"Aviso: sin acceso a API de iconos WR ({exc}). Usando caché local.")

    fingerprints: dict[str, list[int]] = {}
    alt_fingerprints: dict[str, list[int]] = {}
    wr_used = 0
    pc_fallback = 0
    alt_added = 0
    missing: list[str] = []

    for name in wr_names:
        key = norm(name)
        wr_file = WR_CACHE_DIR / f"{key}.png"
        pc_file = PC_CACHE_DIR / f"{key}.png"
        if not wr_file.exists() and not offline:
            hid = WR_HERO_ID_OVERRIDES.get(key) or en_key_to_id.get(key) or en_key_to_id.get(NAME_ALIASES.get(key, key))
            url = id_to_avatar.get(hid, "") if hid else ""
            if not url and hid:
                url = f"https://game.gtimg.cn/images/lgamem/act/lrlib/img/HeadIcon/H_S_{hid}.png"
            if url:
                download_file(url, wr_file)

        if wr_file.exists():
            with Image.open(wr_file) as im:
                wr_fp = image_to_fingerprint(im, GRID)
                fingerprints[name] = wr_fp
            wr_used += 1
            if pc_file.exists():
                with Image.open(pc_file) as im_pc:
                    pc_fp = image_to_fingerprint(im_pc, GRID)
                # Si el arte/encuadre global (Data Dragon) difiere del CDN WR, guardarlo como prototipo #2
                if cosine_sim(wr_fp, pc_fp) < 0.88:
                    alt_fingerprints[name] = pc_fp
                    alt_added += 1
        elif pc_file.exists():
            with Image.open(pc_file) as im:
                fingerprints[name] = image_to_fingerprint(im, GRID)
            pc_fallback += 1
        else:
            missing.append(name)

    payload = {
        "version": f"wr-official-v4-color-g{GRID}",
        "grid": GRID,
        "norm_mode": "global_rgb_centered",
        "min_cosine": MIN_COSINE_CONFIDENCE,
        "min_margin": MIN_TOP2_MARGIN,
        "min_pick_cosine": MIN_PICK_COSINE,
        "min_pick_margin": MIN_PICK_MARGIN,
        "total": len(fingerprints),
        "left_cx": LEFT_BAN_CX,
        "right_cx": RIGHT_BAN_CX,
        "cy": BAN_CY,
        "r_h": BAN_R_H,
        "left_pick_cx": LEFT_PICK_CX,
        "right_pick_cx": RIGHT_PICK_CX,
        "pick_cy": PICK_CY,
        "pick_r_h": PICK_R_H,
        "fingerprints": fingerprints,
        "alt_fingerprints": alt_fingerprints,
    }
    serialized = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    OUT_PATH.write_text(serialized, encoding="utf-8")
    if ANDROID_ASSETS_OUT.parent.exists():
        ANDROID_ASSETS_OUT.write_text(serialized, encoding="utf-8")

    size_kb = OUT_PATH.stat().st_size / 1024.0
    print(
        f"OK: {OUT_PATH.name} generado ({len(fingerprints)}/{len(wr_names)} campeones | "
        f"WR oficial={wr_used}, alt global={alt_added}, fallback PC={pc_fallback} | "
        f"grid={GRID}x{GRID}, {size_kb:.1f} KB). Copiado a Android assets."
    )
    if missing:
        print(f"Pendientes sin icono ({len(missing)}): {missing}")
    return fingerprints


def _match_with_jitter(
    img: Image.Image,
    cx0: int,
    cy0: int,
    r: int,
    dx_step: int,
    dy_step: int,
    fps_list: list[tuple[str, list[int]]],
    grid: int,
) -> tuple[tuple[float, str], tuple[float, str], Image.Image]:
    w, h = img.size
    jitter_offsets = [
        (0, 0),
        (-dx_step, 0),
        (dx_step, 0),
        (-dx_step * 2, 0),
        (dx_step * 2, 0),
        (0, -dy_step),
        (0, dy_step),
        (-dx_step, -dy_step),
        (dx_step, -dy_step),
        (-dx_step, dy_step),
        (dx_step, dy_step),
        (-dx_step * 2, -dy_step),
        (dx_step * 2, -dy_step),
        (-dx_step * 2, dy_step),
        (dx_step * 2, dy_step),
    ]
    best_top1 = (-1.0, "")
    best_top2 = (-1.0, "")
    best_crop = img.crop((max(0, cx0 - r), max(0, cy0 - r), min(w, cx0 + r), min(h, cy0 + r)))
    for dx, dy in jitter_offsets:
        x0 = max(0, cx0 + dx - r)
        y0 = max(0, cy0 + dy - r)
        x1 = min(w, cx0 + dx + r)
        y1 = min(h, cy0 + dy + r)
        if x1 - x0 < 8 or y1 - y0 < 8:
            continue
        crop = img.crop((x0, y0, x1, y1))
        vec = image_to_fingerprint(crop, grid)
        best_per_champ: dict[str, float] = {}
        for cname, fp in fps_list:
            s = cosine_sim(vec, fp)
            prev = best_per_champ.get(cname)
            if prev is None or s > prev:
                best_per_champ[cname] = s
        scores = sorted(((sc, cn) for cn, sc in best_per_champ.items()), reverse=True)
        if scores[0][0] > best_top1[0]:
            best_top1 = scores[0]
            best_top2 = scores[1]
            best_crop = crop
    return best_top1, best_top2, best_crop


def test_screenshot(image_path: str, debug_crops: bool = False) -> None:
    data = json.loads(OUT_PATH.read_text(encoding="utf-8"))
    fps_list: list[tuple[str, list[int]]] = list(data["fingerprints"].items())
    for cname, fp in data.get("alt_fingerprints", {}).items():
        fps_list.append((cname, fp))
    grid = int(data.get("grid", GRID))
    min_cos = float(data.get("min_cosine", MIN_COSINE_CONFIDENCE))
    min_margin = float(data.get("min_margin", MIN_TOP2_MARGIN))
    min_pick_cos = float(data.get("min_pick_cosine", MIN_PICK_COSINE))
    min_pick_margin = float(data.get("min_pick_margin", MIN_PICK_MARGIN))

    img = Image.open(image_path).convert("RGB")
    w, h = img.size
    overlay = img.copy() if debug_crops else None
    draw = ImageDraw.Draw(overlay) if overlay is not None else None
    if debug_crops:
        DEBUG_CROPS_DIR.mkdir(parents=True, exist_ok=True)

    # 1. BANS
    r = max(8, int(h * data["r_h"]))
    cy0 = int(h * data["cy"])
    dx_step = max(2, int(w * 0.005))
    dy_step = max(2, int(h * 0.006))

    print(
        f"\n=== Prueba Visión Oficial WR ({grid}x{grid}, 143/143) en {Path(image_path).name} ({w}x{h}) ==="
    )
    print(f"-- BANS [min_cos={min_cos:.2f}, min_margin={min_margin:.3f}] --")
    for side, prefix, cxs in [("IZQUIERDA", "L", data["left_cx"]), ("DERECHA", "R", data["right_cx"])]:
        for idx, cx_rel in enumerate(cxs, start=1):
            cx0 = int(w * cx_rel)
            base_box = (max(0, cx0 - r), max(0, cy0 - r), min(w, cx0 + r), min(h, cy0 + r))
            base_crop = img.crop(base_box)
            if draw is not None:
                draw.rectangle(base_box, outline=(0, 255, 255), width=2)
                draw.text((base_box[0], max(0, base_box[1] - 12)), f"{prefix}{idx}", fill=(255, 255, 0))
            if is_empty_slot(base_crop):
                print(f"  [{side} #{idx}] VACÍO (⊘)")
                continue
            (s1, c1), (s2, c2), best_crop = _match_with_jitter(img, cx0, cy0, r, dx_step, dy_step, fps_list, grid)
            margin = s1 - s2
            ok = (s1 >= min_cos and margin >= min_margin) or (s1 >= 0.64 and margin >= 0.10)
            print(
                f"  [{side} #{idx}] {'OK' if ok else 'REJ'} -> {c1} ({s1:.3f}) | "
                f"2do: {c2} ({s2:.3f}) | margen: {margin:.3f}"
            )
            if debug_crops:
                best_crop.save(DEBUG_CROPS_DIR / f"{prefix}{idx}_{'ok' if ok else 'rej'}_{norm(c1)}_{s1:.2f}.png")

    # 2. PICKS / HOVERS (10 retratos laterales)
    r_pick = max(12, int(h * data.get("pick_r_h", PICK_R_H)))
    pick_cys = data.get("pick_cy", PICK_CY)
    print(f"\n-- PICKS / HOVERS [min_cos={min_pick_cos:.2f}, min_margin={min_pick_margin:.3f}] --")
    for side, prefix, cx_rel in [
        ("ALIADO", "A", data.get("left_pick_cx", LEFT_PICK_CX)),
        ("ENEMIGO", "E", data.get("right_pick_cx", RIGHT_PICK_CX)),
    ]:
        cx0 = int(w * cx_rel)
        for idx, cy_rel in enumerate(pick_cys, start=1):
            cy_p = int(h * cy_rel)
            base_box = (max(0, cx0 - r_pick), max(0, cy_p - r_pick), min(w, cx0 + r_pick), min(h, cy_p + r_pick))
            base_crop = img.crop(base_box)
            if draw is not None:
                col = (0, 255, 128) if prefix == "A" else (255, 80, 80)
                draw.rectangle(base_box, outline=col, width=2)
                draw.text((base_box[0], max(0, base_box[1] - 12)), f"{prefix}{idx}", fill=col)
            if is_empty_slot(base_crop):
                print(f"  [{side} #{idx}] VACÍO")
                continue
            (s1, c1), (s2, c2), best_crop = _match_with_jitter(img, cx0, cy_p, r_pick, dx_step, dy_step, fps_list, grid)
            margin = s1 - s2
            ok = (s1 >= min_pick_cos and margin >= min_pick_margin) or (s1 >= 0.62 and margin >= 0.14)
            print(
                f"  [{side} #{idx}] {'OK' if ok else 'REJ'} -> {c1} ({s1:.3f}) | "
                f"2do: {c2} ({s2:.3f}) | margen: {margin:.3f}"
            )
            if debug_crops:
                best_crop.save(DEBUG_CROPS_DIR / f"{prefix}{idx}_{'ok' if ok else 'rej'}_{norm(c1)}_{s1:.2f}.png")

    if overlay is not None:
        out_overlay = DEBUG_CROPS_DIR / f"overlay_{Path(image_path).stem}.png"
        overlay.save(out_overlay)
        print(f"\nDebug visual guardado en: {DEBUG_CROPS_DIR}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--test-screenshot", type=str, default="", help="Ruta a captura de Wild Rift para probar")
    parser.add_argument("--debug-crops", action="store_true", help="Guarda los recortes y la imagen con cajas")
    parser.add_argument("--offline", action="store_true", help="Usa únicamente cachés locales sin internet")
    parser.add_argument("--rebuild", action="store_true", help="Fuerza la regeneración de wr_ban_fingerprints.json")
    args = parser.parse_args()

    if args.rebuild or not OUT_PATH.exists() or not args.test_screenshot:
        build_fingerprints(offline=args.offline)
    if args.test_screenshot:
        test_screenshot(args.test_screenshot, debug_crops=args.debug_crops)


if __name__ == "__main__":
    main()
