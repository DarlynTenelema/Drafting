#!/usr/bin/env python3
"""
Generador de Datasets V4.1 Multi-Modo y Agnósticos al Parche (IA Definitiva 1–2 s en móvil).

Mejoras V4.1 respecto a V4.0:
  1. Corrige el bug de `lane_rival`: el modelo siempre analiza al rival REAL de línea,
     no a `enemies[0]` (Baron).
  2. Lectura real de `key_adaptations` y `world_meta`: las respuestas citan el motivo real
     del JSON (heridas graves, anti-escudos, penetración, nuevo ítem) y los objetivos del parche
     (Heraldo/Dragón) en vez de texto genérico.
  3. Generalización agnóstica completa (~18% del dataset): inyecta no solo OBJETOS nuevos,
     sino también CAMPEONES nuevos y RUNAS CLAVE nuevas sintéticas para que V4 razone sobre
     cualquier parche futuro OTA sin reentrenar el GGUF.
  4. Multi-Modo en un solo modelo ligero (0.5B):
     - INDEX       (55%): 3 frases tácticas rápidas (1–2 s) 100% compatible con LocalLlmEngine.kt
     - LABORATORIO (25%): análisis de composición + build adaptativa + prioridad de objetivos
     - LIBRO       (20%): guía de campeón y pivote situacional ante una amenaza concreta

Produce (formato ChatML 100% compatible con `train_drafting_local_v4_qlora.ipynb` en Colab):
  - local_ai/data/wr_draft_v4_es_train.jsonl / wr_draft_v4_es_val.jsonl
  - local_ai/data/wr_draft_v4_en_train.jsonl / wr_draft_v4_en_val.jsonl

Uso:
    python local_ai/generate_dataset_v4.py --lang all --train 4200 --val 420
"""

from __future__ import annotations

import argparse
import copy
import json
import random
import re
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from draft_reasoning_engine_v4 import DraftReasoningEngineV4

ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT / "local_ai" / "data"

SYSTEM_PROMPTS = {
    "INDEX": {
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
    },
    "LABORATORIO": {
        "es": (
            "Eres el analista de Laboratorio de Draft V4 de Wild Rift en Drafting. Habla en español claro y directo, "
            "SIN asteriscos ni listas. Usa EXCLUSIVAMENTE los datos del JSON (incluyendo campeones, runas u objetos "
            "nuevos de parche). Explica en 3 a 4 frases: cómo encaja tu campeón frente a su rival de línea y amenazas, "
            "por qué se eligieron las runas y botas nivel 3, el motivo exacto de los objetos situacionales y la "
            "prioridad de objetivos del meta."
        ),
        "en": (
            "You are Drafting's V4 Wild Rift Draft Lab analyst. Speak directly in clear English, NO asterisks or "
            "lists. Use ONLY the provided JSON data (including newly added patch champions, runes, or items). "
            "Explain in 3 to 4 sentences: how your champion matches up against the lane rival and threats, why "
            "the runes and Tier 3 boots fit, the exact reason for situational items, and the patch objective priority."
        ),
    },
    "LIBRO": {
        "es": (
            "Eres la guía interactiva V4 del Libro de Wild Rift en Drafting. Habla en español claro en segunda persona, "
            "SIN asteriscos ni listas. Usa EXCLUSIVAMENTE los datos del JSON. Explica en 3 frases el núcleo del campeón, "
            "cómo adaptar runas y botas nivel 3 ante el escenario consultado, y qué objetos situacionales o nuevos del "
            "parche cambian la partida."
        ),
        "en": (
            "You are Drafting's V4 Wild Rift Champion Book guide. Speak directly in clear second-person English, "
            "NO asterisks or lists. Use ONLY the provided JSON data. Explain in 3 sentences the champion's core, "
            "how to adapt runes and Tier 3 boots for the queried scenario, and which situational or new patch items "
            "swing the matchup."
        ),
    },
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
        "heavy_stealth": "amenazas enemigas con sigilo",
        "heavy_splitpush": "presión dividida en carriles laterales",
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
        "heavy_stealth": "enemy stealth threats",
        "heavy_splitpush": "side-lane splitpush pressure",
    },
}

OBJECTIVE_LABELS = {
    "es": {
        "heraldo_de_la_grieta": "Heraldo de la Grieta",
        "dragon_infernal": "Dragón Infernal",
        "dragon_hielo": "Dragón de Hielo",
        "dragon_montana": "Dragón de Montaña",
        "dragon_oceano": "Dragón de Océano",
        "baron_nashor": "Barón Nashor",
        "dragon_anciano": "Dragón Anciano",
    },
    "en": {
        "heraldo_de_la_grieta": "Rift Herald",
        "dragon_infernal": "Infernal Dragon",
        "dragon_hielo": "Ice Dragon",
        "dragon_montana": "Mountain Dragon",
        "dragon_oceano": "Ocean Dragon",
        "baron_nashor": "Baron Nashor",
        "dragon_anciano": "Elder Dragon",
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

# Campeones futuros sintéticos para entrenar generalización OTA sobre campeones nuevos
SYNTHETIC_FUTURE_CHAMPIONS: List[Dict[str, Any]] = [
    {
        "id": "sejuani",
        "name": "Sejuani",
        "aliases": ["sejuani"],
        "roles": ["Jungle", "Baron"],
        "archetype": "vanguard",
        "damage_profile": "tank",
        "range_type": "melee",
        "resource": "mana",
        "scales_with": ["hp", "armor", "mr"],
        "branches": ["tank_resistances"],
        "vec": [0, 1, 3, 3, 3, 2, 2, 1, 1, 2, 0, 2, 2, 0, 0, 0],
        "tags": ["hard_cc", "engage"],
        "power_curve": [2, 3, 2],
    },
    {
        "id": "aphelios",
        "name": "Aphelios",
        "aliases": ["aphelios"],
        "roles": ["Dragon"],
        "archetype": "marksman",
        "damage_profile": "ad",
        "range_type": "ranged",
        "resource": "mana",
        "scales_with": ["ad", "crit", "as"],
        "branches": ["marksman"],
        "vec": [3, 0, 0, 1, 0, 0, 0, 2, 3, 1, 2, 1, 3, 1, 0, 0],
        "tags": ["hypercarry", "weapon_swap"],
        "power_curve": [1, 2, 3],
    },
    {
        "id": "naafiri",
        "name": "Naafiri",
        "aliases": ["naafiri"],
        "roles": ["Mid", "Jungle"],
        "archetype": "assassin",
        "damage_profile": "ad",
        "range_type": "melee",
        "resource": "mana",
        "scales_with": ["ad", "lethality", "haste"],
        "branches": ["assassin_ad", "fighter_bruiser"],
        "vec": [3, 0, 0, 0, 1, 0, 3, 3, 1, 2, 1, 2, 2, 1, 1, 0],
        "tags": ["dash_mobility", "summons_pets"],
        "power_curve": [2, 3, 2],
    },
    {
        "id": "tahm_kench",
        "name": "Tahm Kench",
        "aliases": ["tahm kench", "tahm"],
        "roles": ["Support", "Baron"],
        "archetype": "warden",
        "damage_profile": "tank",
        "range_type": "melee",
        "resource": "mana",
        "scales_with": ["hp", "armor", "mr"],
        "branches": ["tank_resistances", "support_utility"],
        "vec": [0, 1, 3, 2, 1, 3, 1, 1, 1, 3, 1, 2, 2, 2, 3, 0],
        "tags": ["heavy_shield", "hard_cc"],
        "power_curve": [2, 3, 2],
    },
]

SYNTHETIC_FUTURE_KEYSTONES: Dict[str, List[str]] = {
    "es": ["Pulso del Vacío", "Égida Rúnica", "Filo del Alba"],
    "en": ["Void Pulse", "Runic Aegis", "Dawnblade Surge"],
}

ALL_SYNTHETIC_MARKERS = (
    "Égida de Nazumah", "Bastión de Shurima", "Colmillo de Icathia",
    "Hacha de Freljord", "Orbe de Targon", "Ballesta de Piltover", "Linterna de Jonia",
    "Sejuani", "Aphelios", "Naafiri", "Tahm Kench",
    "Pulso del Vacío", "Égida Rúnica", "Filo del Alba",
    "Void Pulse", "Runic Aegis", "Dawnblade Surge",
)


def _clean_reason(raw: str, lang: str) -> str:
    """Extrae una cláusula limpia del motivo de key_adaptations en el idioma destino."""
    text = raw.split(":", 1)[-1].strip().rstrip(".")
    if not text:
        return "responde a las amenazas rivales" if lang == "es" else "answers the enemy threats"
    if lang == "es":
        cleaned = (text[0].lower() + text[1:] if len(text) > 1 else text.lower()).replace("; ", " y ")
        if cleaned.startswith("nuevo objeto del parche"):
            cleaned = "es un " + cleaned
        return cleaned
    # Mapeo natural de razones ES del motor a EN limpio para el dataset en inglés
    low = text.lower()
    parts: List[str] = []
    if "heridas graves" in low or "curación" in low:
        parts.append("applies Grievous Wounds to cut enemy healing")
    if "escudos" in low:
        parts.append("shreds enemy shields")
    if "armadura/vida" in low or "tanques" in low:
        parts.append("melts through tank armor and health")
    if "control de adversario" in low or "(cc)" in low:
        parts.append("protects against heavy enemy crowd control")
    if "daño mágico" in low:
        parts.append("mitigates heavy magic damage")
    if "daño físico" in low:
        parts.append("hardens your defense against physical damage")
    if "críticos" in low:
        parts.append("reduces enemy critical strike damage")
    if "daño explosivo" in low:
        parts.append("helps you survive burst combos")
    if "desgaste" in low:
        parts.append("keeps you healthy against poke")
    if "movilidad" in low or "saltos" in low:
        parts.append("helps you survive high-mobility dives")
    if "nuevo objeto" in low:
        parts.insert(0, "leverages new patch synergy with your scaling")
    if not parts:
        return "covers key enemy win conditions in teamfights"
    return " and ".join(parts[:2])


def _objective_name(obj_id: str, lang: str) -> str:
    return OBJECTIVE_LABELS[lang].get(obj_id, obj_id.replace("_", " ").title())


def render_v4_response(
    res: Dict[str, Any],
    lang: str,
    mode: str,
    rng: random.Random,
    focus_threat: Optional[str] = None,
) -> str:
    """Renderiza respuestas 100% ancladas al JSON real (lane_rival, key_adaptations, world_meta)."""
    champ = res["champion"]
    role = res["role"]
    role_lbl = ROLE_LABELS[lang][role]
    ctx = res["slm_v4_prompt_context"]
    threats = ctx["threats"]
    spells = res["spells"]["selected"]
    spell_pair = " y ".join(spells) if lang == "es" else " and ".join(spells)
    boot_name = res["boots"]["tier3_name"]
    boot_reason_es = res["boots"]["reason"].rstrip(".").lower()
    runes_page = ctx["runes"]
    keystone = runes_page.split("|")[0].strip()
    adaptations = res["runes"]["adaptations"]
    full_build = res["full_build"]
    situational = [it for it in full_build if it["role_in_build"] == "situational"]
    new_items = [it for it in full_build if it["is_new_discovery"]]
    lane_rival = ctx.get("lane_rival") or (ctx["enemies"][0] if ctx["enemies"] else ("tu rival" if lang == "es" else "your lane opponent"))
    key_adaptations = ctx.get("key_adaptations", [])
    world_meta = ctx.get("world_meta", {})
    top_obj_list = world_meta.get("objective_priority", [])
    top_obj = _objective_name(top_obj_list[0], lang) if top_obj_list else ("Heraldo de la Grieta" if lang == "es" else "Rift Herald")
    second_obj = _objective_name(top_obj_list[1], lang) if len(top_obj_list) > 1 else ("Dragón Infernal" if lang == "es" else "Infernal Dragon")

    if threats:
        t1 = THREAT_PHRASES[lang].get(threats[0], threats[0])
        t2 = THREAT_PHRASES[lang].get(threats[1], "") if len(threats) > 1 else ""
        threat_desc = f"{t1} y {t2}" if (t2 and lang == "es") else (f"{t1} and {t2}" if t2 else t1)
    else:
        threat_desc = "una composición equilibrada" if lang == "es" else "a balanced enemy lineup"

    # Extraer motivo concreto del primer ítem situacional/nuevo desde key_adaptations
    first_adapt_reason = _clean_reason(key_adaptations[0], lang) if key_adaptations else (
        "refuerza tu impacto en peleas de equipo" if lang == "es" else "strengthens your teamfight impact"
    )
    second_adapt_reason = _clean_reason(key_adaptations[1], lang) if len(key_adaptations) > 1 else ""

    core_first = full_build[0]["name"]
    core_second = full_build[1]["name"] if len(full_build) > 1 else core_first
    sit_names = [it["name"] for it in situational[:2]]

    # === MODO LIBRO (Guía de campeón + pivote ante amenaza concreta) ===
    if mode == "LIBRO":
        ft = focus_threat or (threats[0] if threats else "heavy_tank")
        ft_desc = THREAT_PHRASES[lang].get(ft, ft)
        if lang == "es":
            b1 = rng.choice([
                f"Con {champ} en {role_lbl} tu base natural gira alrededor de {core_first} y {core_second} junto a {spell_pair} para dominar tus picos de poder.",
                f"La identidad estándar de {champ} en {role_lbl} se apoya en {core_first} y {core_second}, usando {spell_pair} para dictar el ritmo de la línea.",
            ])
            if adaptations:
                sw = adaptations[0]
                b2 = (
                    f"Cuando enfrentes {ft_desc}, ajusta {sw['from']} por {sw['to']} junto a {keystone} "
                    f"y evoluciona a {boot_name} porque {boot_reason_es}."
                )
            else:
                b2 = (
                    f"Ante {ft_desc}, conserva {keystone} como runa clave y prioriza {boot_name} "
                    f"porque {boot_reason_es}."
                )
            if new_items:
                ni = new_items[0]
                b3 = f"En ese escenario incorpora el nuevo objeto {ni['name']} porque {first_adapt_reason}."
            elif len(sit_names) >= 2:
                extra_r = f" mientras {sit_names[1]} {second_adapt_reason}" if second_adapt_reason else f" junto a {sit_names[1]}"
                b3 = f"Para cerrar la build frente a {ft_desc}, prioriza {sit_names[0]} porque {first_adapt_reason}{extra_r}."
            else:
                s_item = sit_names[0] if sit_names else full_build[-1]["name"]
                b3 = f"Cierra tu build con {s_item} porque {first_adapt_reason}."
            return f"{b1} {b2} {b3}"
        else:
            b1 = rng.choice([
                f"With {champ} in {role_lbl}, your core revolves around {core_first} and {core_second} paired with {spell_pair} to hit your main power spikes.",
                f"Playing {champ} in {role_lbl} starts from {core_first} into {core_second}, leaning on {spell_pair} to control lane tempo.",
            ])
            if adaptations:
                sw = adaptations[0]
                b2 = f"Against {ft_desc}, swap {sw['from']} to {sw['to']} alongside {keystone} and upgrade into {boot_name} to cover the enemy damage profile."
            else:
                b2 = f"Into {ft_desc}, keep {keystone} as your keystone anchor and upgrade into {boot_name} for reliable mid-game value."
            if new_items:
                ni = new_items[0]
                b3 = f"In this scenario, slot in the new patch item {ni['name']} because it {first_adapt_reason}."
            elif len(sit_names) >= 2:
                extra_r = f" while {sit_names[1]} {second_adapt_reason}" if second_adapt_reason else f" alongside {sit_names[1]}"
                b3 = f"To adapt against {ft_desc}, prioritize {sit_names[0]} since it {first_adapt_reason}{extra_r}."
            else:
                s_item = sit_names[0] if sit_names else full_build[-1]["name"]
                b3 = f"Round out your build with {s_item} since it {first_adapt_reason}."
            return f"{b1} {b2} {b3}"

    # === MODO INDEX (3 frases rápidas) y LABORATORIO (3-4 frases con macro de parche) ===
    if lang == "es":
        s1 = rng.choice([
            f"Con {champ} en {role_lbl} enfrentas {threat_desc} frente a {lane_rival}, así que apóyate en {spell_pair} para controlar los intercambios clave.",
            f"En {role_lbl} con {champ} debes respetar {threat_desc} contra {lane_rival}, guardando {spell_pair} para castigar errores y asegurar las peleas de objetivo.",
            f"Tu duelo con {champ} en {role_lbl} ante {lane_rival} exige responder a {threat_desc}, haciendo que {spell_pair} sea decisivo en cada escaramuza.",
        ])
        if adaptations:
            sw = adaptations[0]
            s2 = rng.choice([
                f"En runas ajustamos {sw['from']} por {sw['to']} junto a {keystone}, acompañado de {boot_name} porque {boot_reason_es}.",
                f"Cambiar {sw['from']} a {sw['to']} con {keystone} optimiza tu supervivencia, y {boot_name} encaja porque {boot_reason_es}.",
            ])
        else:
            s2 = rng.choice([
                f"Mantén {keystone} como núcleo de tu página de runas para potenciar tu kit y evoluciona a {boot_name} porque {boot_reason_es}.",
                f"Tu página alrededor de {keystone} maximiza tu impacto natural, mientras {boot_name} cubre el draft porque {boot_reason_es}.",
            ])

        if new_items:
            ni = new_items[0]
            other_sit = [it["name"] for it in situational if it["name"] != ni["name"]]
            extra = f" junto a {other_sit[0]}" if other_sit else ""
            s3 = f"Tras abrir con {core_first}, incorpora el nuevo objeto {ni['name']}{extra} porque {first_adapt_reason}."
        elif len(sit_names) >= 2:
            extra_r = f" y {sit_names[1]} porque {second_adapt_reason}" if second_adapt_reason else f" junto a {sit_names[1]}"
            s3 = f"Después de {core_first}, prioriza {sit_names[0]} ya que {first_adapt_reason}{extra_r}."
        else:
            sit_one = sit_names[0] if sit_names else full_build[-1]["name"]
            s3 = f"Arranca con {core_first} y completa {sit_one} porque {first_adapt_reason}."

        if mode == "LABORATORIO":
            s4 = f"En el meta actual prioriza rotar por {top_obj} y {second_obj} en cuanto asegures presión de oleada."
            return f"{s1} {s2} {s3} {s4}"
        return f"{s1} {s2} {s3}"
    else:
        s1 = rng.choice([
            f"Playing {champ} in {role_lbl} against {lane_rival} means answering {threat_desc}, so rely on {spell_pair} to swing key trades.",
            f"In {role_lbl} on {champ}, respect {threat_desc} led by {lane_rival} and hold {spell_pair} to punish mistakes around objectives.",
            f"Your {champ} matchup in {role_lbl} versus {lane_rival} revolves around handling {threat_desc}, making {spell_pair} essential in skirmishes.",
        ])
        if adaptations:
            sw = adaptations[0]
            s2 = rng.choice([
                f"For runes, swapping {sw['from']} to {sw['to']} alongside {keystone} fits this draft, paired with {boot_name} to cover the enemy damage profile.",
                f"Adjusting {sw['from']} into {sw['to']} with {keystone} stabilizes your lane, while {boot_name} delivers high mid-game value.",
            ])
        else:
            s2 = rng.choice([
                f"Keep {keystone} as your rune anchor to maximize your natural kit and upgrade into {boot_name} for reliable mid-game value.",
                f"Running {keystone} amplifies your core identity, and {boot_name} matches the enemy damage threats cleanly.",
            ])

        if new_items:
            ni = new_items[0]
            other_sit = [it["name"] for it in situational if it["name"] != ni["name"]]
            extra = f" alongside {other_sit[0]}" if other_sit else ""
            s3 = f"After opening with {core_first}, build the newly introduced {ni['name']}{extra} because it {first_adapt_reason}."
        elif len(sit_names) >= 2:
            extra_r = f" and {sit_names[1]} since it {second_adapt_reason}" if second_adapt_reason else f" alongside {sit_names[1]}"
            s3 = f"After {core_first}, prioritize {sit_names[0]} because it {first_adapt_reason}{extra_r}."
        else:
            sit_one = sit_names[0] if sit_names else full_build[-1]["name"]
            s3 = f"Curve from {core_first} into {sit_one} because it {first_adapt_reason}."

        if mode == "LABORATORIO":
            s4 = f"In the current patch meta, prioritize rotating to {top_obj} and {second_obj} once you secure wave priority."
            return f"{s1} {s2} {s3} {s4}"
        return f"{s1} {s2} {s3}"


def sample_v4_record(
    engine: DraftReasoningEngineV4,
    rng: random.Random,
    role: str,
    lang: str,
    mode: str,
    inject_future_item: bool,
    inject_future_champ: bool,
    inject_future_keystone: bool,
) -> Dict[str, Any]:
    lanes = engine.synergies["lanes"]
    all_roles = ["Baron", "Jungle", "Mid", "Dragon", "Support"]

    temp_champ_name: Optional[str] = None
    if inject_future_champ:
        matching_future = [c for c in SYNTHETIC_FUTURE_CHAMPIONS if role in c["roles"]]
        if matching_future:
            chosen_future = copy.deepcopy(rng.choice(matching_future))
            temp_champ_name = engine.register_champion_dynamic(chosen_future)
            champ = temp_champ_name
        else:
            champ = rng.choice(lanes[role])
    else:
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

    try:
        res = engine.analyze_matchup(
            champion=champ,
            role=role,
            allies=allies,
            enemies=enemies,
            lane_rival=lane_rival,
            override_branch_items=override_items,
        )
    finally:
        # Limpiar campeón sintético del catálogo en memoria para no contaminar otros ejemplos
        if temp_champ_name and temp_champ_name in engine.champions:
            del engine.champions[temp_champ_name]
            engine._rebuild_champion_lookup()

    ctx = res["slm_v4_prompt_context"]
    if inject_future_keystone:
        new_ks = rng.choice(SYNTHETIC_FUTURE_KEYSTONES[lang])
        parts = ctx["runes"].split("|", 1)
        ctx["runes"] = f"{new_ks} | {parts[1].strip()}" if len(parts) > 1 else new_ks
        res["runes"]["page"] = ctx["runes"]

    focus_threat = None
    if mode != "INDEX":
        ctx["mode"] = mode
    if mode == "LIBRO":
        focus_threat = ctx["threats"][0] if ctx["threats"] else "heavy_tank"
        ctx["focus_threat"] = focus_threat

    user_prompt = json.dumps(ctx, ensure_ascii=False, separators=(",", ":"))
    assistant_text = render_v4_response(res, lang, mode, rng, focus_threat=focus_threat)

    return {
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPTS[mode][lang]},
            {"role": "user", "content": user_prompt},
            {"role": "assistant", "content": assistant_text},
        ]
    }


def validate_records(records: List[Dict[str, Any]]) -> Tuple[int, int, float, Dict[str, int]]:
    """Valida que cada ejemplo esté 100% libre de markdown, use el lane_rival real y ancle al JSON."""
    future_count = 0
    total_words = 0
    mode_counts = {"INDEX": 0, "LABORATORIO": 0, "LIBRO": 0}
    for idx, rec in enumerate(records):
        user_ctx = json.loads(rec["messages"][1]["content"])
        ans = rec["messages"][2]["content"]
        mode = user_ctx.get("mode", "INDEX")
        mode_counts[mode] = mode_counts.get(mode, 0) + 1
        assert "*" not in ans and "#" not in ans, f"Markdown detectado en registro {idx}: {ans}"
        assert user_ctx["champion"] in ans, f"Campeón faltante en respuesta {idx}"
        assert user_ctx["boots"] in ans, f"Bota Nivel 3 faltante en respuesta {idx}"
        assert user_ctx["items"][0] in ans, f"Objeto core faltante en respuesta {idx}"
        if mode in ("INDEX", "LABORATORIO") and user_ctx.get("lane_rival"):
            assert user_ctx["lane_rival"] in ans, f"Rival de línea real ({user_ctx['lane_rival']}) faltante en {idx}: {ans}"
        if any(x in ans for x in ALL_SYNTHETIC_MARKERS):
            future_count += 1
        total_words += len(ans.split())
    return len(records), future_count, total_words / max(1, len(records)), mode_counts


def main() -> None:
    parser = argparse.ArgumentParser(description="Generador de Datasets V4.1 Multi-Modo Agnósticos al Parche (es, en)")
    parser.add_argument("--lang", default="all", choices=["es", "en", "all"])
    parser.add_argument("--train", type=int, default=4200)
    parser.add_argument("--val", type=int, default=420)
    parser.add_argument("--future-item-ratio", type=float, default=0.14)
    parser.add_argument("--future-champ-ratio", type=float, default=0.05)
    parser.add_argument("--future-rune-ratio", type=float, default=0.05)
    args = parser.parse_args()

    engine = DraftReasoningEngineV4()
    langs = ["es", "en"] if args.lang == "all" else [args.lang]
    seeds = {"es": (4127, 8191), "en": (5127, 9191)}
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
                r_mode = rng.random()
                if r_mode < 0.55:
                    mode = "INDEX"
                elif r_mode < 0.80:
                    mode = "LABORATORIO"
                else:
                    mode = "LIBRO"
                records.append(
                    sample_v4_record(
                        engine=engine,
                        rng=rng,
                        role=role,
                        lang=lang,
                        mode=mode,
                        inject_future_item=rng.random() < args.future_item_ratio,
                        inject_future_champ=rng.random() < args.future_champ_ratio,
                        inject_future_keystone=rng.random() < args.future_rune_ratio,
                    )
                )

            n, fut, avg_w, modes = validate_records(records)
            out_path = DATA_DIR / f"wr_draft_v4_{lang}_{split_name}.jsonl"
            with out_path.open("w", encoding="utf-8") as f:
                for r in records:
                    f.write(json.dumps(r, ensure_ascii=False) + "\n")
            print(
                f"[OK] {out_path.name}: {n} ejemplos | modos={modes} | "
                f"agnósticos futuro (ítem/champ/runa): {fut} ({fut*100/n:.1f}%) | promedio: {avg_w:.1f} palabras"
            )


if __name__ == "__main__":
    main()
