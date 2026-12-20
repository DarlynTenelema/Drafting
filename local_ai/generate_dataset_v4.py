#!/usr/bin/env python3
"""
Generador de Datasets V4 Agnósticos al Parche (IA Definitiva 1–2 s en móvil).

Evolución clave respecto a V3:
  1. Alimentado 100% por `DraftReasoningEngineV4` (`website/data/v4/`):
     144 campeones oficiales (incluye Rek'Sai), 5 ítems completos, Botas Nivel 3,
     Hechizos de Invocador dinámicos y swaps reales de runas.
  2. Entrenamiento Agnóstico al Parche (~12% de ejemplos con objetos/runas nuevos sintéticos):
     enseña al modelo V4 a RAZONAR estrictamente sobre el contexto JSON inyectado por las
     ramas de la nube, garantizando que cuando salgan futuros campeones u objetos por OTA,
     V4 los explique con precisión SIN tener que reentrenar ni volver a descargar el GGUF.
  3. Ventana de calidad 1–2 segundos (~70–115 palabras, 3 frases tácticas densas):
     - Frase 1: Plan de línea/equipo frente a las amenazas detectadas + uso de hechizos.
     - Frase 2: Por qué encajan las runas (o el swap aplicado) y la Bota Nivel 3.
     - Frase 3: Impacto de los objetos situacionales (o nuevo descubrimiento del parche).

Produce (formato ChatML 100% compatible con `train_drafting_local_qlora.ipynb` en Colab):
  - local_ai/data/wr_draft_v4_es_train.jsonl / wr_draft_v4_es_val.jsonl
  - local_ai/data/wr_draft_v4_en_train.jsonl / wr_draft_v4_en_val.jsonl

Uso:
    python local_ai/generate_dataset_v4.py --lang es --train 3500 --val 350
    python local_ai/generate_dataset_v4.py --lang all --train 3500 --val 350
"""

from __future__ import annotations

import argparse
import copy
import json
import random
from pathlib import Path
from typing import Any, Dict, List, Tuple

from draft_reasoning_engine_v4 import DraftReasoningEngineV4

ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT / "local_ai" / "data"

SYSTEM_PROMPTS = {
    "es": (
        "Eres el motor táctico V4 de Wild Rift en Drafting. Habla en español directo en segunda persona, "
        "SIN asteriscos, SIN listas ni encabezados. Usa EXCLUSIVAMENTE los campeones, hechizos, botas, "
        "runas y objetos presentes en el contexto JSON (incluso si son nuevos de un parche futuro). "
        "Escribe exactamente 3 frases concretas: plan ante amenazas y hechizos, justificación de runas y "
        "bota nivel 3, e impacto de tus objetos situacionales."
    ),
    "en": (
        "You are Drafting's V4 Wild Rift tactical engine. Speak directly to the player in second person, "
        "NO asterisks, NO lists, NO headers. Use ONLY the champions, spells, boots, runes, and items "
        "provided in the JSON context (including newly introduced patch items). Write exactly 3 concrete "
        "sentences: matchup plan and summoner spells, why your runes and Tier 3 boots fit, and how your "
        "situational items win the game."
    ),
}

ROLE_LABELS = {
    "es": {"Baron": "línea de Barón", "Jungle": "la jungla", "Mid": "carril central", "Dragon": "línea de Dragón", "Support": "soporte"},
    "en": {"Baron": "Baron lane", "Jungle": "the jungle", "Mid": "Mid lane", "Dragon": "Dragon lane", "Support": "Support"},
}

THREAT_PHRASES = {
    "es": {
        "heavy_tank": "una primera línea muy resistente",
        "heavy_heal": "curaciones enemigas muy altas",
        "heavy_shield": "muchos escudos en el equipo rival",
        "heavy_cc": "demasiado control de adversario enemigo",
        "heavy_ap": "fuerte presión de daño mágico",
        "heavy_ad": "alto daño físico constante",
        "heavy_crit": "daño crítico elevado en pelea",
        "heavy_burst": "ráfagas explosivas capaces de borrarte",
        "heavy_poke": "desgaste constante a distancia en línea",
        "heavy_mobility": "rivales con mucha movilidad y saltos",
    },
    "en": {
        "heavy_tank": "a very tanky enemy frontline",
        "heavy_heal": "heavy enemy healing",
        "heavy_shield": "stacked enemy shields",
        "heavy_cc": "heavy enemy crowd control",
        "heavy_ap": "high magic damage pressure",
        "heavy_ad": "sustained physical damage",
        "heavy_crit": "high enemy critical strike damage",
        "heavy_burst": "explosive burst combos",
        "heavy_poke": "constant long-range lane poke",
        "heavy_mobility": "high-mobility dash champions",
    },
}

# Ítems sintéticos de "parche futuro" para entrenar generalización agnóstica 100% fiel al JSON
SYNTHETIC_FUTURE_ITEMS: Dict[str, List[Dict[str, Any]]] = {
    "tank_resistances": [
        {
            "id": "egida_de_nazumah",
            "name": "Égida de Nazumah",
            "cost": 3000,
            "active": False,
            "damage_type": "tank",
            "scales_with": ["armor", "mr", "hp"],
            "tags": ["anti_burst", "resistances_scaling", "anti_ap"],
            "counters": ["heavy_burst", "heavy_ap"],
            "forbidden_if": [],
            "is_new": True,
            "effect": "Convierte armadura y resistencia mágica en aguante anti-ráfaga.",
        },
        {
            "id": "bastion_de_shurima",
            "name": "Bastión de Shurima",
            "cost": 2950,
            "active": False,
            "damage_type": "tank",
            "scales_with": ["armor", "hp"],
            "tags": ["anti_ad", "anti_crit", "resistances_scaling"],
            "counters": ["heavy_ad", "heavy_crit"],
            "forbidden_if": [],
            "is_new": True,
            "effect": "Refuerza tu armadura en combates prolongados contra daño físico.",
        },
    ],
    "assassin_ad": [
        {
            "id": "colmillo_de_icathia",
            "name": "Colmillo de Icathia",
            "cost": 3050,
            "active": False,
            "damage_type": "ad",
            "scales_with": ["ad", "lethality", "haste"],
            "tags": ["anti_tank", "armor_pen_pct", "anti_shield"],
            "counters": ["heavy_tank", "heavy_shield"],
            "forbidden_if": [],
            "is_new": True,
            "effect": "Rompe armadura porcentual y escudos tras encadenar habilidades.",
        }
    ],
    "fighter_bruiser": [
        {
            "id": "hacha_de_freljord",
            "name": "Hacha de Freljord",
            "cost": 3100,
            "active": False,
            "damage_type": "ad",
            "scales_with": ["ad", "hp", "haste"],
            "tags": ["anti_tank", "sustain", "anti_heal"],
            "counters": ["heavy_tank", "heavy_heal"],
            "forbidden_if": [],
            "is_new": True,
            "effect": "Aplica heridas graves y daño adicional por vida máxima en duelos largos.",
        }
    ],
    "mage_ap": [
        {
            "id": "orbe_de_targon",
            "name": "Orbe de Targon",
            "cost": 2950,
            "active": False,
            "damage_type": "ap",
            "scales_with": ["ap", "haste"],
            "tags": ["anti_tank", "magic_pen_pct", "anti_shield"],
            "counters": ["heavy_tank", "heavy_shield"],
            "forbidden_if": [],
            "is_new": True,
            "effect": "Atraviesa resistencia mágica y debilita escudos enemigos con habilidades.",
        }
    ],
    "marksman": [
        {
            "id": "ballesta_de_piltover",
            "name": "Ballesta de Piltover",
            "cost": 3100,
            "active": False,
            "damage_type": "ad",
            "scales_with": ["ad", "crit", "as"],
            "tags": ["anti_tank", "anti_burst", "armor_pen_pct"],
            "counters": ["heavy_tank", "heavy_burst"],
            "forbidden_if": [],
            "is_new": True,
            "effect": "Escala críticos con penetración porcentual y escudo reactivo.",
        }
    ],
    "support_utility": [
        {
            "id": "linterna_de_ionia",
            "name": "Linterna de Jonia",
            "cost": 2500,
            "active": True,
            "damage_type": "utility",
            "scales_with": ["ap", "haste", "heal_shield_power"],
            "tags": ["anti_cc", "enchanter_utility", "anti_burst"],
            "counters": ["heavy_cc", "heavy_burst"],
            "forbidden_if": [],
            "is_new": True,
            "effect": "Limpia inmovilizaciones y otorga escudo de equipo en peleas.",
        }
    ],
}


def build_v4_user_prompt(res: Dict[str, Any]) -> str:
    """Serializa el contexto compacto del Motor V4 para el prompt del usuario."""
    ctx = res["slm_v4_prompt_context"]
    return json.dumps(ctx, ensure_ascii=False, separators=(",", ":"))


def render_v4_response(res: Dict[str, Any], lang: str, rng: random.Random) -> str:
    """Renderiza una respuesta táctica rica de 3 frases (1–2 s) 100% anclada al JSON."""
    champ = res["champion"]
    role = res["role"]
    role_lbl = ROLE_LABELS[lang][role]
    ctx = res["slm_v4_prompt_context"]
    threats = ctx["threats"]
    spells = res["spells"]["selected"]
    spell_pair = " y ".join(spells) if lang == "es" else " and ".join(spells)
    boot_name = res["boots"]["tier3_name"]
    boot_reason = res["boots"]["reason"].rstrip(".").lower()
    runes_page = res["runes"]["page"]
    keystone = runes_page.split("|")[0].strip()
    adaptations = res["runes"]["adaptations"]
    full_build = res["full_build"]
    situational = [it for it in full_build if it["role_in_build"] == "situational"]
    new_items = [it for it in full_build if it["is_new_discovery"]]
    enemies = ctx["enemies"]
    key_enemy = enemies[0] if enemies else ("tu rival" if lang == "es" else "your lane opponent")

    # --- Frase 1: Plan de línea/amenazas + Hechizos ---
    if threats:
        t1 = THREAT_PHRASES[lang].get(threats[0], threats[0])
        t2 = THREAT_PHRASES[lang].get(threats[1], "") if len(threats) > 1 else ""
        threat_desc = f"{t1} y {t2}" if (t2 and lang == "es") else (f"{t1} and {t2}" if t2 else t1)
    else:
        threat_desc = "una composición equilibrada" if lang == "es" else "a balanced enemy lineup"

    if lang == "es":
        s1_opts = [
            f"Con {champ} en {role_lbl} enfrentas {threat_desc}, así que juega disciplinado ante {key_enemy} y apóyate en {spell_pair} para controlar los intercambios decisivos.",
            f"En {role_lbl} con {champ} debes respetar {threat_desc} frente a {key_enemy}, guardando {spell_pair} para castigar errores o asegurar las peleas de objetivo.",
            f"Tu partida con {champ} en {role_lbl} exige responder a {threat_desc}, por lo que llevar {spell_pair} te da margen real para imponerte contra {key_enemy}.",
        ]
    else:
        s1_opts = [
            f"Playing {champ} in {role_lbl} means answering {threat_desc}, so play disciplined around {key_enemy} and lean on {spell_pair} for decisive fights.",
            f"In {role_lbl} on {champ}, respect {threat_desc} led by {key_enemy} and hold {spell_pair} to swing key skirmishes and objective contests.",
            f"Your {champ} gameplan in {role_lbl} revolves around handling {threat_desc}, making {spell_pair} essential to outplay {key_enemy}.",
        ]
    s1 = rng.choice(s1_opts)

    # --- Frase 2: Runas (con swaps si hubo) + Bota Nivel 3 ---
    if adaptations:
        sw = adaptations[0]
        if lang == "es":
            s2 = (
                f"En runas destacamos el ajuste de {sw['from']} a {sw['to']} junto a {keystone}, "
                f"combinado con {boot_name} porque {boot_reason}."
            )
        else:
            s2 = (
                f"For runes, swapping {sw['from']} to {sw['to']} alongside {keystone} fits this draft, "
                f"paired with {boot_name} to cover the enemy damage profile."
            )
    else:
        if lang == "es":
            s2 = (
                f"Mantén {keystone} como núcleo de tu página de runas para potenciar tu estilo natural, "
                f"y evoluciona a {boot_name} porque {boot_reason}."
            )
        else:
            s2 = (
                f"Keep {keystone} as your rune anchor to maximize your natural kit, "
                f"and upgrade into {boot_name} for optimal mid-game value."
            )

    # --- Frase 3: Objetos situacionales (y descubrimiento de nuevo ítem de parche si aplica) ---
    core_first = full_build[0]["name"]
    sit_names = [it["name"] for it in situational[:2]]
    if new_items:
        ni = new_items[0]
        other_sit = [it["name"] for it in situational if it["name"] != ni["name"]]
        extra = f" junto a {other_sit[0]}" if (other_sit and lang == "es") else (f" alongside {other_sit[0]}" if other_sit else "")
        if lang == "es":
            s3 = (
                f"Tras abrir con {core_first}, incorpora el nuevo objeto {ni['name']}{extra}, "
                f"ya que aprovecha directamente tus escalados y resuelve las amenazas de esta partida."
            )
        else:
            s3 = (
                f"After opening with {core_first}, build the newly introduced {ni['name']}{extra}, "
                f"as it directly amplifies your scaling while countering the enemy threats."
            )
    elif len(sit_names) >= 2:
        if lang == "es":
            s3 = (
                f"Después de tu núcleo con {core_first}, cierra tu build con {sit_names[0]} y {sit_names[1]} "
                f"para neutralizar las fortalezas enemigas en las peleas de equipo."
            )
        else:
            s3 = (
                f"After your core around {core_first}, finish your build with {sit_names[0]} and {sit_names[1]} "
                f"to shut down the enemy win conditions in teamfights."
            )
    else:
        sit_one = sit_names[0] if sit_names else full_build[-1]["name"]
        if lang == "es":
            s3 = f"Arranca firme con {core_first} y completa {sit_one} para llegar con máxima ventaja a las peleas por Barón y Dragón."
        else:
            s3 = f"Curve smoothly from {core_first} into {sit_one} to control mid-to-late Baron and Dragon fights."

    return f"{s1} {s2} {s3}"


def sample_v4_record(
    engine: DraftReasoningEngineV4,
    rng: random.Random,
    role: str,
    lang: str,
    inject_future_item: bool,
) -> Dict[str, Any]:
    lanes = engine.synergies["lanes"]
    all_roles = ["Baron", "Jungle", "Mid", "Dragon", "Support"]
    champ = rng.choice(lanes[role])
    used = {champ}

    other_roles = [r for r in all_roles if r != role]
    allies: List[str] = []
    for r in other_roles:
        pool = [c for c in lanes[r] if c not in used]
        if pool:
            pick = rng.choice(pool)
            allies.append(pick)
            used.add(pick)

    enemies: List[str] = []
    lane_rival = None
    for r in all_roles:
        pool = [c for c in lanes[r] if c not in used]
        if pool:
            pick = rng.choice(pool)
            enemies.append(pick)
            used.add(pick)
            if r == role:
                lane_rival = pick

    override_items = None
    if inject_future_item:
        c_branches = engine.champions[champ]["branches"]
        for b in c_branches:
            if b in SYNTHETIC_FUTURE_ITEMS:
                b_copy = copy.deepcopy(engine.get_item_branch(b))
                b_copy.extend(SYNTHETIC_FUTURE_ITEMS[b])
                override_items = {b: b_copy}
                break

    res = engine.analyze_matchup(
        champion=champ,
        role=role,
        allies=allies,
        enemies=enemies,
        lane_rival=lane_rival,
        override_branch_items=override_items,
    )

    user_prompt = build_v4_user_prompt(res)
    assistant_text = render_v4_response(res, lang, rng)

    return {
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPTS[lang]},
            {"role": "user", "content": user_prompt},
            {"role": "assistant", "content": assistant_text},
        ]
    }


def validate_records(records: List[Dict[str, Any]]) -> Tuple[int, int, float]:
    """Valida que cada ejemplo esté 100% libre de markdown y anclado al JSON."""
    future_count = 0
    total_words = 0
    for idx, rec in enumerate(records):
        user_ctx = json.loads(rec["messages"][1]["content"])
        ans = rec["messages"][2]["content"]
        assert "*" not in ans and "#" not in ans, f"Markdown detectado en registro {idx}: {ans}"
        assert user_ctx["champion"] in ans, f"Campeón faltante en respuesta {idx}"
        assert user_ctx["boots"] in ans, f"Bota Nivel 3 faltante en respuesta {idx}"
        assert user_ctx["items"][0] in ans, f"Objeto core faltante en respuesta {idx}"
        if any(x in ans for x in ("Égida de Nazumah", "Bastión de Shurima", "Colmillo de Icathia", "Hacha de Freljord", "Orbe de Targon", "Ballesta de Piltover", "Linterna de Jonia")):
            future_count += 1
        total_words += len(ans.split())
    return len(records), future_count, total_words / max(1, len(records))


def main() -> None:
    parser = argparse.ArgumentParser(description="Generador de Datasets V4 Agnósticos al Parche (es, en)")
    parser.add_argument("--lang", default="all", choices=["es", "en", "all"])
    parser.add_argument("--train", type=int, default=3500)
    parser.add_argument("--val", type=int, default=350)
    parser.add_argument("--future-ratio", type=float, default=0.14, help="Proporción de ejemplos con ítems de parche futuro")
    args = parser.parse_args()

    engine = DraftReasoningEngineV4()
    langs = ["es", "en"] if args.lang == "all" else [args.lang]
    seeds = {"es": (4027, 8091), "en": (5027, 9091)}
    roles = ["Baron", "Jungle", "Mid", "Dragon", "Support"]

    DATA_DIR.mkdir(parents=True, exist_ok=True)
    for lang in langs:
        for split_name, count, seed in [
            ("train", args.train, seeds[lang][0]),
            ("val", args.val, seeds[lang][1]),
        ]:
            rng = random.Random(seed)
            records = []
            for i in range(count):
                role = roles[i % len(roles)]
                inject_future = rng.random() < args.future_ratio
                records.append(sample_v4_record(engine, rng, role, lang, inject_future))

            n, fut, avg_w = validate_records(records)
            out_path = DATA_DIR / f"wr_draft_v4_{lang}_{split_name}.jsonl"
            with out_path.open("w", encoding="utf-8") as f:
                for r in records:
                    f.write(json.dumps(r, ensure_ascii=False) + "\n")
            print(
                f"[OK] {out_path.name}: {n} ejemplos | ítems futuros agnósticos: {fut} ({fut*100/n:.1f}%) | "
                f"promedio: {avg_w:.1f} palabras"
            )


if __name__ == "__main__":
    main()
