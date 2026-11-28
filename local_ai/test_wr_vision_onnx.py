"""
Evaluador local de WR-VisionNet (wr_champ_classifier.onnx) en CPU para consola.

Uso:
  1) Coloca los 2 archivos descargados de Colab en:
       local_ai/models/wr_champ_classifier.onnx
       local_ai/models/wr_vision_labels.json
  2) Prueba una captura:
       python local_ai/test_wr_vision_onnx.py --test-screenshot "Captura.png"
  3) Prueba una carpeta entera con tus 10 capturas:
       python local_ai/test_wr_vision_onnx.py --test-dir "mis_capturas"
"""

from __future__ import annotations

import argparse
import json
import time
from pathlib import Path

import numpy as np
import onnxruntime as ort
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
MODEL_PATH = ROOT / "local_ai" / "models" / "wr_champ_classifier.onnx"
LABELS_PATH = ROOT / "local_ai" / "models" / "wr_vision_labels.json"

IMG_SIZE = 96
IMAGENET_MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32).reshape(3, 1, 1)
IMAGENET_STD = np.array([0.229, 0.224, 0.225], dtype=np.float32).reshape(3, 1, 1)

LEFT_BAN_CX = [0.070, 0.104, 0.140, 0.175, 0.210]
RIGHT_BAN_CX = [0.788, 0.823, 0.858, 0.893, 0.928]
BAN_CY = 0.052
BAN_R_H = 0.035

LEFT_PICK_CX = 0.114
RIGHT_PICK_CX = 0.916
PICK_CY = [0.188, 0.326, 0.464, 0.602, 0.740]
PICK_R_H = 0.054

MIN_PROB_BAN = 0.55
MIN_PROB_PICK = 0.55


def softmax(x: np.ndarray) -> np.ndarray:
    e = np.exp(x - np.max(x, axis=-1, keepdims=True))
    return e / np.sum(e, axis=-1, keepdims=True)


def preprocess_crop(crop: Image.Image) -> np.ndarray:
    resized = crop.convert("RGB").resize((IMG_SIZE, IMG_SIZE), Image.Resampling.BILINEAR)
    arr = np.asarray(resized, dtype=np.float32) / 255.0
    arr = np.transpose(arr, (2, 0, 1))
    return (arr - IMAGENET_MEAN) / IMAGENET_STD


def evaluate_screenshot(sess: ort.InferenceSession, labels: list[str], img_path: Path) -> None:
    img = Image.open(img_path).convert("RGB")
    w, h = img.size

    slots: list[tuple[str, str, Image.Image]] = []
    # 10 Bans
    r_ban = max(10, int(h * BAN_R_H))
    cy_ban = int(h * BAN_CY)
    for side, cxs in [("IZQUIERDA", LEFT_BAN_CX), ("DERECHA", RIGHT_BAN_CX)]:
        for idx, cx_rel in enumerate(cxs, 1):
            cx = int(w * cx_rel)
            crop = img.crop((max(0, cx - r_ban), max(0, cy_ban - r_ban), min(w, cx + r_ban), min(h, cy_ban + r_ban)))
            slots.append(("BAN", f"{side} #{idx}", crop))

    # 10 Picks / Hovers
    r_pick = max(14, int(h * PICK_R_H))
    for side, cx_rel in [("ALIADO", LEFT_PICK_CX), ("ENEMIGO", RIGHT_PICK_CX)]:
        cx = int(w * cx_rel)
        for idx, cy_rel in enumerate(PICK_CY, 1):
            cy = int(h * cy_rel)
            crop = img.crop((max(0, cx - r_pick), max(0, cy - r_pick), min(w, cx + r_pick), min(h, cy + r_pick)))
            slots.append(("PICK", f"{side} #{idx}", crop))

    batch = np.stack([preprocess_crop(c) for _, _, c in slots], axis=0).astype(np.float32)

    t0 = time.perf_counter()
    inp_name = sess.get_inputs()[0].name
    out_name = sess.get_outputs()[0].name
    logits = sess.run([out_name], {inp_name: batch})[0]
    probs = softmax(logits)
    elapsed_ms = (time.perf_counter() - t0) * 1000.0

    print(f"\n=== WR-VisionNet (ONNX 96x96) en {img_path.name} ({w}x{h}) — {elapsed_ms:.1f} ms para 20 slots ===")
    print("-- BANS --")
    printed_picks = False
    for i, (kind, tag, _) in enumerate(slots):
        if kind == "PICK" and not printed_picks:
            print("\n-- PICKS / HOVERS --")
            printed_picks = True
        row = probs[i]
        top2 = np.argsort(row)[::-1][:2]
        c1, p1 = labels[int(top2[0])], float(row[int(top2[0])])
        c2, p2 = labels[int(top2[1])], float(row[int(top2[1])])
        min_p = MIN_PROB_BAN if kind == "BAN" else MIN_PROB_PICK

        if c1 == "EMPTY":
            print(f"  [{tag}] VACÍO (EMPTY {p1*100:.1f}%)")
        elif p1 >= min_p:
            print(f"  [{tag}] OK -> {c1} ({p1*100:.1f}%) | 2do: {c2} ({p2*100:.1f}%)")
        else:
            print(f"  [{tag}] DUDA -> {c1} ({p1*100:.1f}%) | 2do: {c2} ({p2*100:.1f}%)")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--test-screenshot", type=str, default="", help="Ruta a una captura de Wild Rift")
    parser.add_argument("--test-dir", type=str, default="", help="Carpeta con múltiples capturas (.png/.jpg)")
    parser.add_argument("--model", type=str, default=str(MODEL_PATH))
    parser.add_argument("--labels", type=str, default=str(LABELS_PATH))
    args = parser.parse_args()

    model_p = Path(args.model)
    labels_p = Path(args.labels)
    if not model_p.exists() or not labels_p.exists():
        raise FileNotFoundError(
            f"Faltan los archivos exportados de Colab:\n  - {model_p}\n  - {labels_p}\n"
            f"Entrena local_ai/train_wr_vision_colab.ipynb en Google Colab y colócalos ahí."
        )

    labels = json.loads(labels_p.read_text(encoding="utf-8"))
    sess = ort.InferenceSession(str(model_p), providers=["CPUExecutionProvider"])

    targets: list[Path] = []
    if args.test_screenshot:
        targets.append(Path(args.test_screenshot))
    if args.test_dir:
        d = Path(args.test_dir)
        targets.extend(sorted(p for p in d.iterdir() if p.suffix.lower() in {".png", ".jpg", ".jpeg"}))
    if not targets:
        raise ValueError("Indica --test-screenshot <archivo> o --test-dir <carpeta>")

    for t in targets:
        evaluate_screenshot(sess, labels, t)


if __name__ == "__main__":
    main()
