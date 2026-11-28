"""
Fase 2 — Generador de Embeddings Neuronales (MobileNetV3-Small ONNX, 2.92 MB) para Wild Rift y LoL.

Características:
  1. Descarga los retratos oficiales de Wild Rift (HeadIcon) para los 143 campeones desde la lista
     oficial de Wild Rift (hero_list.js + hero.json) en local_ai/data/wr_icons_cache/.
  2. Extrae embeddings semánticos de 1024 dimensiones usando mnv3s_feat_fp16.onnx (CPU, sin Colab).
  3. Genera multi-prototipos por campeón:
       - Retrato oficial Wild Rift (normal)
       - Retrato oficial Wild Rift con recorte/brillo estilo ban/hover
       - Retrato Data Dragon PC (local_ai/data/icons_cache/) como respaldo adicional
  4. Empaqueta en formato binario compacto Int8: local_ai/data/wr_champ_embeddings.bin (~400 KB)
     y copia tanto el .bin como mnv3s_feat_fp16.onnx a drafting/android/app/src/main/assets/.
  5. Permite probar bans + picks (incluyendo campeones en hover sin texto) sobre una captura real
     con --test-screenshot Captura.png --debug-crops.
"""

from __future__ import annotations

import argparse
import json
import shutil
import struct
import unicodedata
import urllib.request
from pathlib import Path

import numpy as np
import onnxruntime as ort
from PIL import Image, ImageDraw, ImageEnhance

ROOT = Path(__file__).resolve().parent.parent
CHAMPS_PATH = ROOT / "backend" / "json" / "wr_champions.json"
PC_CACHE_DIR = ROOT / "local_ai" / "data" / "icons_cache"
WR_CACHE_DIR = ROOT / "local_ai" / "data" / "wr_icons_cache"
MODEL_PATH = ROOT / "local_ai" / "models" / "mnv3s_feat_fp16.onnx"
BIN_OUT_PATH = ROOT / "local_ai" / "data" / "wr_champ_embeddings.bin"
ANDROID_ASSETS_DIR = ROOT / "drafting" / "android" / "app" / "src" / "main" / "assets"
DEBUG_DIR = ROOT / "local_ai" / "debug_neural"

MODEL_URL = "https://huggingface.co/t9749/mobilenetv3-small-features-onnx/resolve/main/mnv3s_feat_fp16.onnx"
WR_HERO_LIST_URL = "https://game.gtimg.cn/images/lgamem/act/lrlib/js/heroList/hero_list.js"
WR_HERO_EN_URL = "https://ry2x.github.io/WildRift-Champs/hero.json"

IMG_SIZE = 224
IMAGENET_MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32).reshape(3, 1, 1)
IMAGENET_STD = np.array([0.229, 0.224, 0.225], dtype=np.float32).reshape(3, 1, 1)

# Umbrales por defecto (calibrados para embeddings MobileNetV3-Small 1024-dim)
MIN_COSINE_BAN = 0.56
MIN_MARGIN_BAN = 0.035
MIN_COSINE_PICK = 0.58
MIN_MARGIN_PICK = 0.040

# Coordenadas relativas de los 10 bans (barra superior)
LEFT_BAN_CX = [0.070, 0.104, 0.140, 0.175, 0.210]
RIGHT_BAN_CX = [0.788, 0.823, 0.858, 0.893, 0.928]
BAN_CY = 0.052
BAN_R_H = 0.032

# Coordenadas relativas de los 10 retratos circulares de picks (columna izquierda y derecha)
LEFT_PICK_CX = 0.114
RIGHT_PICK_CX = 0.916
PICK_CY = [0.188, 0.326, 0.464, 0.602, 0.740]
PICK_R_H = 0.052

NAME_ALIASES = {
    "maestroyi": "masteryi",
    "bardo": "bard",
    "nunuywillump": "nunu",
    "nunuwillump": "nunu",
    "drmundo": "drmundo",
    "wukong": "monkeyking",
    "renataglasc": "renata",
}


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    cleaned = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return cleaned.replace("'", "").replace(".", "").replace(" ", "").replace("-", "").replace("_", "")


def fetch_json(url: str) -> dict | list:
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 DraftingVision/2.0"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_file(url: str, dst: Path) -> bool:
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 DraftingVision/2.0"})
        with urllib.request.urlopen(req, timeout=20) as resp:
            dst.write_bytes(resp.read())
        return True
    except Exception:
        return False


def ensure_model() -> Path:
    if not MODEL_PATH.exists():
        MODEL_PATH.parent.mkdir(parents=True, exist_ok=True)
        print(f"Descargando encoder ONNX ({MODEL_URL})...")
        if not download_file(MODEL_URL, MODEL_PATH):
            raise RuntimeError(f"No se pudo descargar {MODEL_URL}")
    return MODEL_PATH


def sync_wr_icons(wr_names: list[str], offline: bool = False) -> dict[str, Path]:
    """Descarga los iconos oficiales HeadIcon de Wild Rift para todos los campeones posibles."""
    WR_CACHE_DIR.mkdir(parents=True, exist_ok=True)
    id_to_avatar: dict[str, str] = {}
    en_key_to_id: dict[str, str] = {}

    if not offline:
        try:
            hl = fetch_json(WR_HERO_LIST_URL).get("heroList", {})
            for hid, info in hl.items():
                avatar = info.get("avatar", "")
                if avatar:
                    id_to_avatar[str(hid)] = avatar
            en_list = fetch_json(WR_HERO_EN_URL)
            for item in en_list:
                hid = str(item.get("hero_id") or "")
                if not hid:
                    continue
                for field in ("key", "name", "id"):
                    val = item.get(field)
                    if isinstance(val, str) and val.strip():
                        en_key_to_id[norm(val)] = hid
        except Exception as exc:
            print(f"Aviso: no se pudo consultar API de iconos WR ({exc}). Usando caché local.")

    found: dict[str, Path] = {}
    downloaded = 0
    for name in wr_names:
        key = norm(name)
        alias_key = NAME_ALIASES.get(key, key)
        dst = WR_CACHE_DIR / f"{key}.png"
        if not dst.exists() and not offline:
            hid = en_key_to_id.get(key) or en_key_to_id.get(alias_key)
            url = id_to_avatar.get(hid, "") if hid else ""
            if url and download_file(url, dst):
                downloaded += 1
        if dst.exists():
            found[name] = dst

    print(f"Iconos oficiales Wild Rift disponibles: {len(found)}/{len(wr_names)} (nuevos descargados: {downloaded})")
    return found


def preprocess_image(img: Image.Image, inner_margin: float = 0.12) -> np.ndarray:
    """Recorta margen circular, reescala a 224x224 y normaliza con estadísticas ImageNet (NCHW float32)."""
    rgb = img.convert("RGB")
    w, h = rgb.size
    if inner_margin > 0.0:
        mx = int(w * inner_margin)
        my = int(h * inner_margin)
        rgb = rgb.crop((mx, my, max(mx + 1, w - mx), max(my + 1, h - my)))
    resized = rgb.resize((IMG_SIZE, IMG_SIZE), Image.Resampling.BILINEAR)
    arr = np.asarray(resized, dtype=np.float32) / 255.0  # HWC
    arr = np.transpose(arr, (2, 0, 1))  # CHW
    arr = (arr - IMAGENET_MEAN) / IMAGENET_STD
    return np.expand_dims(arr, axis=0)  # 1x3x224x224


def extract_embedding(sess: ort.InferenceSession, img: Image.Image, inner_margin: float = 0.12) -> np.ndarray:
    inp_name = sess.get_inputs()[0].name
    out_name = sess.get_outputs()[0].name
    tensor = preprocess_image(img, inner_margin=inner_margin)
    vec = sess.run([out_name], {inp_name: tensor})[0][0].astype(np.float32)
    nrm = float(np.linalg.norm(vec)) or 1.0
    return vec / nrm


def quantize_int8(vec: np.ndarray) -> np.ndarray:
    max_abs = float(np.max(np.abs(vec))) or 1.0
    return np.clip(np.round((vec / max_abs) * 127.0), -127, 127).astype(np.int8)


def is_empty_slot(crop: Image.Image) -> bool:
    """Detecta slots vacíos (ban tachado o silueta gris sin campeón) por baja saturación y varianza."""
    rgb = crop.convert("RGB").resize((16, 16), Image.Resampling.BILINEAR)
    arr = np.asarray(rgb, dtype=np.float32)
    sat = np.max(arr, axis=2) - np.min(arr, axis=2)
    lum = 0.299 * arr[:, :, 0] + 0.587 * arr[:, :, 1] + 0.114 * arr[:, :, 2]
    return float(np.mean(sat)) < 15.0 and float(np.std(lum)) < 28.0


def build_embeddings(offline: bool = False) -> None:
    model_path = ensure_model()
    sess = ort.InferenceSession(str(model_path), providers=["CPUExecutionProvider"])

    champs_data = json.loads(CHAMPS_PATH.read_text(encoding="utf-8"))
    wr_names = [c["name"] for c in champs_data["champions"]]
    wr_icons = sync_wr_icons(wr_names, offline=offline)

    names_out: list[str] = []
    vecs_out: list[np.ndarray] = []
    missing: list[str] = []

    for name in wr_names:
        key = norm(name)
        wr_file = wr_icons.get(name)
        pc_file = PC_CACHE_DIR / f"{key}.png"

        added = False
        if wr_file and wr_file.exists():
            with Image.open(wr_file) as im:
                # Prototipo 1: retrato oficial Wild Rift limpio
                vecs_out.append(quantize_int8(extract_embedding(sess, im, inner_margin=0.10)))
                names_out.append(name)
                # Prototipo 2: variante ligeramente oscurecida/desaturada (efecto ban/hover)
                im_ban = ImageEnhance.Brightness(ImageEnhance.Color(im.convert("RGB")).enhance(0.75)).enhance(0.82)
                vecs_out.append(quantize_int8(extract_embedding(sess, im_ban, inner_margin=0.14)))
                names_out.append(name)
                added = True

        if pc_file.exists():
            with Image.open(pc_file) as im:
                # Prototipo 3: icono Data Dragon PC (respaldo + compatibilidad LoL PC / splash)
                vecs_out.append(quantize_int8(extract_embedding(sess, im, inner_margin=0.12)))
                names_out.append(name)
                added = True

        if not added:
            missing.append(name)

    dim = int(vecs_out[0].shape[0])
    header = {
        "version": "wr-neural-mnv3s-v1",
        "model": MODEL_PATH.name,
        "img_size": IMG_SIZE,
        "dim": dim,
        "count": len(names_out),
        "names": names_out,
        "min_cosine_ban": MIN_COSINE_BAN,
        "min_margin_ban": MIN_MARGIN_BAN,
        "min_cosine_pick": MIN_COSINE_PICK,
        "min_margin_pick": MIN_MARGIN_PICK,
        "left_ban_cx": LEFT_BAN_CX,
        "right_ban_cx": RIGHT_BAN_CX,
        "ban_cy": BAN_CY,
        "ban_r_h": BAN_R_H,
        "left_pick_cx": LEFT_PICK_CX,
        "right_pick_cx": RIGHT_PICK_CX,
        "pick_cy": PICK_CY,
        "pick_r_h": PICK_R_H,
    }
    header_bytes = json.dumps(header, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    matrix = np.vstack(vecs_out).astype(np.int8)

    BIN_OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    with BIN_OUT_PATH.open("wb") as f:
        f.write(struct.pack(">I", len(header_bytes)))
        f.write(header_bytes)
        f.write(matrix.tobytes())

    if ANDROID_ASSETS_DIR.exists():
        shutil.copy2(BIN_OUT_PATH, ANDROID_ASSETS_DIR / BIN_OUT_PATH.name)
        shutil.copy2(MODEL_PATH, ANDROID_ASSETS_DIR / MODEL_PATH.name)

    size_kb = BIN_OUT_PATH.stat().st_size / 1024.0
    print(
        f"OK: {BIN_OUT_PATH.name} generado ({len(names_out)} prototipos para "
        f"{len(set(names_out))}/{len(wr_names)} campeones, dim={dim}, {size_kb:.1f} KB). "
        f"Modelo ONNX y embeddings copiados a Android assets."
    )
    if missing:
        print(f"Pendientes sin icono ({len(missing)}): {missing}")


def load_binary_db(path: Path) -> tuple[dict, np.ndarray]:
    raw = path.read_bytes()
    header_len = struct.unpack(">I", raw[:4])[0]
    header = json.loads(raw[4 : 4 + header_len].decode("utf-8"))
    mat = np.frombuffer(raw[4 + header_len :], dtype=np.int8).reshape(header["count"], header["dim"]).astype(np.float32)
    norms = np.linalg.norm(mat, axis=1, keepdims=True)
    norms[norms < 1e-6] = 1.0
    mat = mat / norms
    return header, mat


def match_top2_by_champion(query: np.ndarray, names: list[str], mat: np.ndarray) -> tuple[tuple[float, str], tuple[float, str]]:
    sims = mat @ query
    best_per_champ: dict[str, float] = {}
    for idx, cname in enumerate(names):
        s = float(sims[idx])
        prev = best_per_champ.get(cname)
        if prev is None or s > prev:
            best_per_champ[cname] = s
    ranked = sorted(((sc, cn) for cn, sc in best_per_champ.items()), reverse=True)
    return ranked[0], ranked[1]


def test_screenshot(image_path: str, debug_crops: bool = False) -> None:
    model_path = ensure_model()
    sess = ort.InferenceSession(str(model_path), providers=["CPUExecutionProvider"])
    header, mat = load_binary_db(BIN_OUT_PATH)
    names: list[str] = header["names"]

    img = Image.open(image_path).convert("RGB")
    w, h = img.size
    overlay = img.copy() if debug_crops else None
    draw = ImageDraw.Draw(overlay) if overlay is not None else None
    if debug_crops:
        DEBUG_DIR.mkdir(parents=True, exist_ok=True)

    # 1. Probar 10 BANS
    r_ban = max(8, int(h * header["ban_r_h"]))
    cy_ban = int(h * header["ban_cy"])
    print(f"\n=== Prueba NEURAL MobileNetV3-Small en {Path(image_path).name} ({w}x{h}) ===")
    print("-- BANS (10 slots superiores) --")
    for side, prefix, cxs in [("IZQ", "L", header["left_ban_cx"]), ("DER", "R", header["right_ban_cx"])]:
        for idx, cx_rel in enumerate(cxs, start=1):
            cx = int(w * cx_rel)
            box = (max(0, cx - r_ban), max(0, cy_ban - r_ban), min(w, cx + r_ban), min(h, cy_ban + r_ban))
            crop = img.crop(box)
            if draw:
                draw.rectangle(box, outline=(0, 255, 255), width=2)
                draw.text((box[0], max(0, box[1] - 12)), f"{prefix}{idx}", fill=(255, 255, 0))
            if is_empty_slot(crop):
                print(f"  [BAN {side} #{idx}] VACÍO")
                continue
            q = extract_embedding(sess, crop, inner_margin=0.10)
            (s1, c1), (s2, c2) = match_top2_by_champion(q, names, mat)
            margin = s1 - s2
            ok = s1 >= header["min_cosine_ban"] and margin >= header["min_margin_ban"]
            print(f"  [BAN {side} #{idx}] {'OK' if ok else 'REJ'} -> {c1} ({s1:.3f}) | 2do: {c2} ({s2:.3f}) | margen: {margin:.3f}")
            if debug_crops:
                crop.save(DEBUG_DIR / f"ban_{prefix}{idx}_{norm(c1)}_{s1:.2f}.png")

    # 2. Probar 10 PICKS (columna izquierda aliados + columna derecha enemigos)
    r_pick = max(12, int(h * header["pick_r_h"]))
    print("\n-- PICKS / HOVERS (10 retratos laterales) --")
    for side, prefix, cx_rel in [("ALIADO", "A", header["left_pick_cx"]), ("ENEMIGO", "E", header["right_pick_cx"])]:
        cx = int(w * cx_rel)
        for idx, cy_rel in enumerate(header["pick_cy"], start=1):
            cy = int(h * cy_rel)
            box = (max(0, cx - r_pick), max(0, cy - r_pick), min(w, cx + r_pick), min(h, cy + r_pick))
            crop = img.crop(box)
            if draw:
                color = (0, 255, 128) if prefix == "A" else (255, 80, 80)
                draw.rectangle(box, outline=color, width=2)
                draw.text((box[0], max(0, box[1] - 12)), f"{prefix}{idx}", fill=color)
            if is_empty_slot(crop):
                print(f"  [{side} #{idx}] VACÍO")
                continue
            q = extract_embedding(sess, crop, inner_margin=0.10)
            (s1, c1), (s2, c2) = match_top2_by_champion(q, names, mat)
            margin = s1 - s2
            ok = s1 >= header["min_cosine_pick"] and margin >= header["min_margin_pick"]
            print(f"  [{side} #{idx}] {'OK' if ok else 'REJ'} -> {c1} ({s1:.3f}) | 2do: {c2} ({s2:.3f}) | margen: {margin:.3f}")
            if debug_crops:
                crop.save(DEBUG_DIR / f"pick_{prefix}{idx}_{norm(c1)}_{s1:.2f}.png")

    if overlay is not None:
        overlay.save(DEBUG_DIR / f"overlay_neural_{Path(image_path).stem}.png")
        print(f"\nDebug neural guardado en: {DEBUG_DIR}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--offline", action="store_true", help="No consultar internet; usar solo cachés locales")
    parser.add_argument("--rebuild", action="store_true", help="Forzar regeneración de wr_champ_embeddings.bin")
    parser.add_argument("--test-screenshot", type=str, default="", help="Probar bans y picks sobre una captura real")
    parser.add_argument("--debug-crops", action="store_true", help="Guardar recortes y overlay visual")
    args = parser.parse_args()

    if args.rebuild or not BIN_OUT_PATH.exists() or not args.test_screenshot:
        build_embeddings(offline=args.offline)
    if args.test_screenshot:
        test_screenshot(args.test_screenshot, debug_crops=args.debug_crops)


if __name__ == "__main__":
    main()
