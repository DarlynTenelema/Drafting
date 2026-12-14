#!/usr/bin/env python3
"""
Validador Automático de Datasets V3 Multi-Agente para Aureon Coach Local (SFT + DPO).

Verifica:
  1. Formato JSONL válido y estructura ChatML (system/user/assistant, incluyendo multi-turno).
  2. Cero alucinaciones de LoL PC (ítems/runas prohibidos o Zhonya como encantamiento de botas).
  3. Cero confusión Runas vs Objetos dentro de ejemplos del agente [AGENTE:RUNAS].
  4. Longitud enriquecida acorde a Aureon V3 (55 a 360 palabras por turno).
  5. Integridad de pares DPO (chosen != rejected, sin frases tóxicas ni términos prohibidos).
"""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path
from typing import List

ROOT = Path(__file__).resolve().parents[2]
DATA_DIR = ROOT / "local_ai" / "coach" / "data"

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

SHOP_ITEMS_FORBIDDEN_IN_RUNES = [
    "fuerza de trinidad",
    "calibrador de sterak",
    "llamada del verdugo",
    "orbe del olvido",
    "chaleco de zarzas",
    "morellonomicón",
    "cuchilla negra",
    "baile de la muerte",
    "trinity force",
    "sterak's gage",
    "oblivion orb",
]


def check_text_safety(text: str, label: str, errors: List[str], is_runes_agent: bool = False) -> None:
    low = text.lower()
    for banned in BANNED_PC_PHRASES:
        if banned in low:
            errors.append(f"[{label}] Contiene término prohibido de LoL PC: '{banned}'")
    for tox in TOXIC_PHRASES:
        if tox in low:
            errors.append(f"[{label}] Contiene frase tóxica: '{tox}'")
    if is_runes_agent:
        for item in SHOP_ITEMS_FORBIDDEN_IN_RUNES:
            if item in low:
                errors.append(f"[{label}] Confusión RUNAS/OBJETOS: aparece ítem '{item}' en [AGENTE:RUNAS]")


def validate_sft(path: Path) -> int:
    if not path.exists():
        raise FileNotFoundError(f"No existe {path}")
    errors: List[str] = []
    count = 0
    multi_turn = 0
    word_counts: List[int] = []
    agent_dist: Counter[str] = Counter()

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

            agent = obj.get("agent", "UNKNOWN")
            agent_dist[agent] += 1
            is_runes = agent == "RUNAS"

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
                if words < 55:
                    errors.append(f"{path.name}:{idx} Respuesta demasiado corta ({words} palabras)")
                if words > 360:
                    errors.append(f"{path.name}:{idx} Respuesta demasiado larga ({words} palabras)")
                check_text_safety(content, f"{path.name}:{idx}", errors, is_runes_agent=is_runes)

    avg_words = sum(word_counts) / max(1, len(word_counts))
    print(
        f"SFT {path.name}: {count} convs ({multi_turn} multi-turno) | "
        f"promedio {avg_words:.1f} palabras/resp | agentes={dict(agent_dist)} | errores={len(errors)}"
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
    kinds: Counter[str] = Counter()

    with path.open("r", encoding="utf-8") as f:
        for idx, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            count += 1
            obj = json.loads(line)
            kind = obj.get("kind", "unknown")
            kinds[kind] += 1
            prompt = obj.get("prompt", "")
            chosen = obj.get("chosen", "")
            rejected = obj.get("rejected", "")
            if not prompt or not chosen or not rejected:
                errors.append(f"{path.name}:{idx} Campos vacíos en par DPO")
                continue
            if chosen.strip() == rejected.strip():
                errors.append(f"{path.name}:{idx} chosen == rejected")
            check_text_safety(chosen, f"{path.name}:{idx}:chosen", errors, is_runes_agent=(kind == "rune_vs_item"))

    print(f"DPO {path.name}: {count} pares | tipos={dict(kinds)} | errores={len(errors)}")
    if errors:
        for e in errors[:15]:
            print("  ERROR:", e)
        return 1
    return 0


def main() -> None:
    parser = argparse.ArgumentParser(description="Validador V3 Multi-Agente para Aureon Coach")
    parser.add_argument("--langs", nargs="+", default=["es", "en"], help="Idiomas a validar")
    args = parser.parse_args()

    rc = 0
    for lang in args.langs:
        rc |= validate_sft(DATA_DIR / f"wr_coach_v3_{lang}_sft_train.jsonl")
        rc |= validate_sft(DATA_DIR / f"wr_coach_v3_{lang}_sft_val.jsonl")
        rc |= validate_dpo(DATA_DIR / f"wr_coach_v3_{lang}_dpo.jsonl")

    if rc == 0:
        print("VALIDACION V3 100% EXITOSA: Datasets monolingües multi-agente listos para Colab T4.")
    sys.exit(rc)


if __name__ == "__main__":
    main()
