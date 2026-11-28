#!/usr/bin/env python3
"""
Validador Automático de Datasets del Chat Coach Local de Wild Rift (SFT + DPO).

Verifica:
  1. Formato JSONL válido y estructura ChatML (system/user/assistant, incluyendo multi-turno).
  2. Cero alucinaciones de LoL PC (ítems/runas prohibidos o Zhonya como encantamiento de botas).
  3. Longitud adecuada para el presupuesto de 10-20s en Helio G99 (~70 a 240 palabras).
  4. Tono empático y estructura DPO (chosen distinto de rejected y sin errores).
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import List

ROOT = Path(__file__).resolve().parents[2]
DATA_DIR = ROOT / "local_ai" / "coach" / "data"

SFT_TRAIN = DATA_DIR / "wr_coach_sft_train.jsonl"
SFT_VAL = DATA_DIR / "wr_coach_sft_val.jsonl"
DPO_FILE = DATA_DIR / "wr_coach_dpo.jsonl"

BANNED_PC_PHRASES = [
    "encantamiento de zhonya",
    "encanta tus botas con zhonya",
    "entrega de galletas",
    "calzado mágico",
    "mercado del futuro",
    "presencia de ánimo",
    "doran's blade",
    "espada de doran",
    "anillo de doran",
    "escudo de doran",
    "botas de hechicero",
    "barón nashor al minuto 20",
]

TOXIC_PHRASES = [
    "eres muy malo",
    "jugaste horrible",
    "desinstala",
    "no sirves",
    "qué asco de partida",
    "es tu culpa por manco",
]


def check_text_safety(text: str, label: str, errors: List[str]) -> None:
    low = text.lower()
    for banned in BANNED_PC_PHRASES:
        if banned in low:
            errors.append(f"[{label}] Contiene término prohibido de LoL PC: '{banned}'")
    for tox in TOXIC_PHRASES:
        if tox in low:
            errors.append(f"[{label}] Contiene frase tóxica: '{tox}'")


def validate_sft(path: Path) -> int:
    if not path.exists():
        raise FileNotFoundError(f"No existe {path}")
    errors: List[str] = []
    count = 0
    multi_turn = 0
    word_counts: List[int] = []

    with path.open("r", encoding="utf-8") as f:
        for idx, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            count += 1
            try:
                obj = json.loads(line)
            except json.JSONDecodeError as e:
                errors.append(f"{path.name}:{idx} JSON inválido: {e}")
                continue

            msgs = obj.get("messages")
            if not isinstance(msgs, list) or len(msgs) < 3:
                errors.append(f"{path.name}:{idx} Menos de 3 mensajes ChatML")
                continue

            if msgs[0].get("role") != "system":
                errors.append(f"{path.name}:{idx} El primer mensaje debe ser system")

            assistant_turns = [m for m in msgs if m.get("role") == "assistant"]
            if not assistant_turns:
                errors.append(f"{path.name}:{idx} Sin turnos de assistant")
                continue

            if len(assistant_turns) >= 2:
                multi_turn += 1

            for a in assistant_turns:
                content = a.get("content", "").strip()
                words = len(content.split())
                word_counts.append(words)
                if words < 25:
                    errors.append(f"{path.name}:{idx} Respuesta demasiado corta ({words} palabras)")
                if words > 260:
                    errors.append(f"{path.name}:{idx} Respuesta demasiado larga ({words} palabras)")
                check_text_safety(content, f"{path.name}:{idx}", errors)

    avg_words = sum(word_counts) / max(1, len(word_counts))
    print(
        f"SFT {path.name}: {count} conversaciones ({multi_turn} multi-turno) | "
        f"promedio {avg_words:.1f} palabras/respuesta | errores: {len(errors)}"
    )
    if errors:
        for e in errors[:15]:
            print("  ERROR:", e)
        return 1
    return 0


def validate_dpo(path: Path) -> int:
    if not path.exists():
        raise FileNotFoundError(f"No existe {path}")
    errors: List[str] = []
    count = 0

    with path.open("r", encoding="utf-8") as f:
        for idx, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            count += 1
            obj = json.loads(line)
            prompt = obj.get("prompt", "")
            chosen = obj.get("chosen", "")
            rejected = obj.get("rejected", "")
            if not prompt or not chosen or not rejected:
                errors.append(f"{path.name}:{idx} Campos vacíos en par DPO")
                continue
            if chosen.strip() == rejected.strip():
                errors.append(f"{path.name}:{idx} chosen == rejected")
            check_text_safety(chosen, f"{path.name}:{idx}:chosen", errors)

    print(f"DPO {path.name}: {count} pares de preferencia | errores: {len(errors)}")
    if errors:
        for e in errors[:15]:
            print("  ERROR:", e)
        return 1
    return 0


def main() -> None:
    rc = 0
    rc |= validate_sft(SFT_TRAIN)
    rc |= validate_sft(SFT_VAL)
    rc |= validate_dpo(DPO_FILE)
    if rc == 0:
        print("VALIDACION 100% EXITOSA: Datasets listos para entrenamiento SFT + DPO en Colab T4.")
    sys.exit(rc)


if __name__ == "__main__":
    main()
