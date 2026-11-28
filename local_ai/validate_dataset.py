"""
Capa C — Validador Automático QA para Datasets V3 por Idioma (es, en, pt, fr).
"""

from __future__ import annotations

import argparse
import json
from collections import Counter
from pathlib import Path

from generate_dataset import SYSTEM_PROMPTS, output_paths_for


def parse_pipe_fields(user_text: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for part in user_text.split("|"):
        if ":" in part:
            k, v = part.split(":", 1)
            out[k.strip()] = v.strip()
    return out


def validate_file(path: Path, lang: str) -> dict:
    errors: list[str] = []
    role_counts = Counter()
    phase_counts = Counter()
    out_words_list: list[int] = []
    total = 0
    expected_sys = SYSTEM_PROMPTS[lang]

    with path.open("r", encoding="utf-8") as f:
        for idx, line in enumerate(f, start=1):
            total += 1
            rec = json.loads(line)
            msgs = rec.get("messages", [])
            if len(msgs) != 3 or [m["role"] for m in msgs] != ["system", "user", "assistant"]:
                errors.append(f"L{idx}: estructura ChatML inválida")
                continue

            sys_txt, usr_txt, ans_txt = msgs[0]["content"], msgs[1]["content"], msgs[2]["content"]
            if sys_txt != expected_sys:
                errors.append(f"L{idx}: system prompt no coincide con {lang}")

            fields = parse_pipe_fields(usr_txt)
            required_keys = {"Rol", "Fase", "Pick", "Rival", "Aliados", "Enemigos", "WinCon", "Amenaza", "Claves"}
            missing = required_keys - set(fields.keys())
            if missing:
                errors.append(f"L{idx}: faltan campos: {missing}")
                continue

            role_counts[fields["Rol"]] += 1
            phase_counts[fields["Fase"]] += 1

            for bad in ("**", "###", "[", "]", "•", "\n", "PLAN A:"):
                if bad in ans_txt:
                    errors.append(f"L{idx}: token prohibido '{bad}'")
                    break

            pick = fields["Pick"]
            if pick not in ans_txt:
                errors.append(f"L{idx}: no menciona Pick '{pick}'")

            out_w = len(ans_txt.split())
            out_words_list.append(out_w)
            if out_w < 18 or out_w > 64:
                errors.append(f"L{idx}: salida fuera de rango ({out_w} palabras)")

    avg_out = sum(out_words_list) / max(len(out_words_list), 1)
    max_out = max(out_words_list) if out_words_list else 0
    return {
        "file": path.name,
        "total": total,
        "errors": errors,
        "roles": dict(role_counts),
        "avg_out_words": round(avg_out, 1),
        "max_out_words": max_out,
        "est_avg_out_tokens": round(avg_out * 1.32, 1),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--lang", type=str, default="all", choices=["es", "en", "pt", "fr", "all"])
    args = parser.parse_args()

    langs = ["es", "en", "pt", "fr"] if args.lang == "all" else [args.lang]
    all_ok = True
    for lang in langs:
        tr, va = output_paths_for(lang)
        for p in (tr, va):
            if not p.exists():
                print(f"[FAIL] No existe {p}")
                all_ok = False
                continue
            rep = validate_file(p, lang)
            err_count = len(rep["errors"])
            status = "PASS" if err_count == 0 else "FAIL"
            print(
                f"[{status}] [{lang}] {rep['file']} | total={rep['total']} | errores={err_count} | "
                f"salida={rep['avg_out_words']} pal. (~{rep['est_avg_out_tokens']} tok, máx {rep['max_out_words']} pal.)"
            )
            if err_count > 0:
                all_ok = False
                for e in rep["errors"][:5]:
                    print("   -", e)

    if not all_ok:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
