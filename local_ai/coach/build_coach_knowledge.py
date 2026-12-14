#!/usr/bin/env python3
"""
Compilador de Base de Conocimiento Offline para el Chat Coach de Wild Rift.

Fusiona:
  - local_ai/data/wr_vectors.json (143 campeones, 16 dims, hard_counters, duos, runas, items)
  - backend/json/wr_champions.json (reglas oficiales WR + campeones exclusivos como Norra)
  - backend/json/wr_items.json (reglas de tienda WR, botas nivel 3, objetos activos completos)
  - backend/json/wr_runes.json (runas clave, ramas y hechizos de Wild Rift)

Genera:
  - local_ai/coach/data/wr_coach_kb.json (~65-90 KB, listo para mini-RAG 100% offline en Android)
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any, Dict, List

ROOT = Path(__file__).resolve().parents[2]
VECTORS_PATH = ROOT / "local_ai" / "data" / "wr_vectors.json"
CHAMPIONS_PATH = ROOT / "backend" / "json" / "wr_champions.json"
ITEMS_PATH = ROOT / "backend" / "json" / "wr_items.json"
RUNES_PATH = ROOT / "backend" / "json" / "wr_runes.json"
OUT_PATH = ROOT / "local_ai" / "coach" / "data" / "wr_coach_kb.json"


def load_json(path: Path) -> Dict[str, Any]:
    with path.open("r", encoding="utf-8") as f:
        return json.load(f)


def compute_counter_score(
    dims: List[str],
    w_cnt: List[List[float]],
    cand_vec: List[float],
    target_vec: List[float],
) -> float:
    score = 0.0
    n = len(dims)
    for i in range(n):
        ci = cand_vec[i]
        if ci == 0:
            continue
        row = w_cnt[i]
        for j in range(n):
            w = row[j]
            if w != 0.0 and target_vec[j] != 0:
                score += ci * w * target_vec[j]
    return round(score, 3)


def describe_style(dims: List[str], vec: List[float], tags: List[str]) -> Dict[str, Any]:
    d = dict(zip(dims, vec))
    damage_type = "Híbrido"
    if d.get("ad", 0) >= 2 and d.get("ap", 0) == 0:
        damage_type = "AD (físico)"
    elif d.get("ap", 0) >= 2 and d.get("ad", 0) == 0:
        damage_type = "AP (mágico)"
    elif d.get("tank", 0) >= 3:
        damage_type = "Tanque / utilidad"

    if d.get("early_lane", 0) >= 3:
        spike = "Early game (niveles 2-5, busca presionar pronto)"
    elif d.get("late_scaling", 0) >= 3:
        spike = "Late game (escala fuerte con 2-3 objetos, prioriza farm seguro)"
    else:
        spike = "Mid game (muy fuerte en peleas de primer Dragón y Heraldo)"

    traits: List[str] = []
    if d.get("tank", 0) >= 2:
        traits.append("aguante/frontline")
    if d.get("cc", 0) >= 3:
        traits.append("alto CC")
    if d.get("engage", 0) >= 3:
        traits.append("iniciación fuerte")
    if d.get("peel", 0) >= 3:
        traits.append("protección/peel")
    if d.get("mobility", 0) >= 3:
        traits.append("alta movilidad")
    if d.get("burst", 0) >= 3:
        traits.append("daño explosivo")
    if d.get("poke_range", 0) >= 3:
        traits.append("desgaste a distancia")
    if "heavy_heal" in tags or d.get("sustain_heal", 0) >= 3:
        traits.append("curación fuerte (vulnerable a Heridas Graves)")
    if "heavy_shield" in tags or d.get("shield_heavy", 0) >= 3:
        traits.append("escudos altos (vulnerable a antiescudos)")
    if "anti_dash" in tags or d.get("anti_dash_zone", 0) >= 3:
        traits.append("castiga desplazamientos")
    if "anti_tank" in tags or d.get("anti_tank", 0) >= 3:
        traits.append("derrite tanques")

    return {
        "damage_type": damage_type,
        "damage_class": (
            "tank"
            if d.get("tank", 0) >= 3 and d.get("ad", 0) < 3 and d.get("ap", 0) < 3
            else "ap"
            if d.get("ap", 0) >= 2 and d.get("ad", 0) < 2
            else "ad_carry"
            if d.get("ad", 0) >= 2 and d.get("poke_range", 0) >= 2 and d.get("tank", 0) <= 1
            else "ad_bruiser"
            if d.get("ad", 0) >= 2
            else "support"
        ),
        "power_spike": spike,
        "traits": traits[:5],
    }


def parse_core_runes(raw_runes: str) -> Dict[str, Any]:
    """Descompone 'Keystone | Rama Primaria: a, b, c | Secundaria: d' en estructura limpia."""
    parts = [p.strip() for p in raw_runes.split("|") if p.strip()]
    keystone = parts[0] if len(parts) >= 1 else ""
    primary = parts[1] if len(parts) >= 2 else ""
    secondary = parts[2] if len(parts) >= 3 else ""
    return {
        "keystone": keystone,
        "primary": primary,
        "secondary": secondary,
        "full": raw_runes.strip(),
    }


def main() -> None:
    vectors = load_json(VECTORS_PATH)
    champs_meta = load_json(CHAMPIONS_PATH)
    items_meta = load_json(ITEMS_PATH)
    runes_meta = load_json(RUNES_PATH)

    dims: List[str] = vectors["dims"]
    w_cnt: List[List[float]] = vectors["w_cnt"]
    hard_counters: Dict[str, List[str]] = vectors.get("hard_counters", {})
    duos: Dict[str, List[str]] = vectors.get("duos", {})
    champions: Dict[str, Dict[str, Any]] = vectors["champions"]

    # Índice inverso de hard counters: target -> [counters]
    hard_countered_by: Dict[str, List[str]] = {c: [] for c in champions}
    for counter_champ, targets in hard_counters.items():
        for t in targets:
            if t in hard_countered_by and counter_champ in champions:
                hard_countered_by[t].append(counter_champ)

    kb_champions: Dict[str, Dict[str, Any]] = {}
    for name, cdata in champions.items():
        roles = cdata.get("roles", [])
        vec = cdata.get("vec", [0] * len(dims))
        tags = cdata.get("tags", [])

        # Counters ESTRICTAMENTE separados por línea (0% junglas recomendados en Top)
        hard_set = set(hard_countered_by.get(name, []))
        countered_by_by_lane: Dict[str, List[str]] = {}
        strong_against_by_lane: Dict[str, List[str]] = {}

        for lane in roles:
            lane_scored: List[tuple[float, str]] = []
            for cand_name, cand_data in champions.items():
                if cand_name == name:
                    continue
                if lane not in cand_data.get("roles", []):
                    continue
                sc = compute_counter_score(dims, w_cnt, cand_data["vec"], vec)
                if cand_name in hard_set:
                    sc += 6.0
                if sc > 1.2:
                    lane_scored.append((sc, cand_name))
            lane_scored.sort(key=lambda x: (-x[0], x[1]))
            countered_by_by_lane[lane] = [c for _, c in lane_scored[:5]]

            # Matchups favorables en esa misma línea
            lane_strong = [
                t for t in hard_counters.get(name, [])
                if t in champions and lane in champions[t].get("roles", [])
            ]
            strong_against_by_lane[lane] = lane_strong[:5]

        # Compatibilidad: lista principal usa la línea primaria del campeón
        primary_lane = roles[0] if roles else ""
        top_counters = countered_by_by_lane.get(primary_lane, [])
        strong_against = strong_against_by_lane.get(primary_lane, []) or list(hard_counters.get(name, []))[:5]

        style = describe_style(dims, vec, tags)
        raw_runes = cdata.get("runes", "")
        kb_champions[name] = {
            "roles": roles,
            "damage_type": style["damage_type"],
            "damage_class": style["damage_class"],
            "power_spike": style["power_spike"],
            "traits": style["traits"],
            "tags": tags,
            "countered_by": top_counters,
            "countered_by_by_lane": countered_by_by_lane,
            "strong_against": strong_against,
            "strong_against_by_lane": strong_against_by_lane,
            "best_duos": duos.get(name, [])[:4],
            "core_runes": raw_runes,
            "runes_parsed": parse_core_runes(raw_runes),
            "core_items": cdata.get("items", []),
        }

    # Catálogo compacto de objetos situacionales verificados de Wild Rift
    situational_guides = {
        "anti_heal": {
            "trigger": "Enemigos con alta curación (Warwick, Aatrox, Soraka, Dr. Mundo, Vladimir, Swain, Yuumi, Darius, Fiora, Volibear)",
            "ad_carry": "Recordatorio letal (o Llamada del verdugo temprano por 800g)",
            "ad_bruiser": "Mecanoespada punki (o Llamada del verdugo temprano por 800g)",
            "ap": "Morellonomicón (o Orbe del olvido temprano)",
            "tank": "Malla de espinas (o Chaleco de zarzas temprano)",
        },
        "anti_shield": {
            "trigger": "Enemigos con escudos grandes (Lulu, Seraphine, Sett, Karma, Janna, Braum, Riven, Mordekaiser, Ambessa)",
            "ad": "Colmillo de serpiente",
            "ap": "Tridente de oceánida",
        },
        "anti_tank": {
            "trigger": "2 o más tanques con mucha vida/armadura (Malphite, Ornn, Mundo, Sion, Cho'Gath, K'Sante, Nautilus)",
            "ad_bruiser": "Cuchilla negra / Desgarrador divino / Hoja del rey arruinado",
            "ad_carry": "Recordatorio letal / Hoja del rey arruinado / Verdugo de krakens",
            "ap": "Tormento de Liandry / Bastón del Vacío",
        },
        "anti_cc_and_burst": {
            "trigger": "Mucho CC o asesinos con burst",
            "ad": "Cimitarra mercurial (objeto completo activo) / Fajín de mercurio / Calibrador de Sterak / Ángel de la guarda",
            "ap": "Reloj de arena de Zhonya (objeto completo activo en Wild Rift actual) / Velo del hada de la muerte",
            "tank": "Botas inmortales / Coraza dual purpúrea / Protector pétreo de gárgola",
        },
    }

    # Índice compacto de runas clave de Wild Rift
    keystones = [
        {"name": k["name"], "category": k["category"], "effect": k["effect"]}
        for k in runes_meta.get("keystones", [])
    ]

    # Reglas y macro fundamentales de Wild Rift
    wr_macro_pillars = {
        "cerrar_ventaja": "Con +3k de oro arriba evita pelear sin objetivo. Empuja líneas laterales, limpia visión del Barón/Dragón Anciano y fuerza al rival a defender antes de iniciar.",
        "oleadas_wr": "En Wild Rift las oleadas llegan más rápido que en PC: crashea la oleada bajo torre enemiga antes de rotar o volver a base para no perder oro ni placas.",
        "objetivos": "El primer Heraldo de la Grieta abre el mapa y da mucho oro de placas; priorízalo si tu jungla/top tienen prioridad, o intercámbialo por el Dragón si estás lejos.",
        "muertes_y_oro": "Cada muerte en mid/late regala tiempo de farmeo y objetivos. A veces sobrevivir con 20% de vida y volver a base vale más que buscar una kill 1 por 1.",
        "champion_pool": "Para subir de rango constante, enfócate en 2 o 3 campeones con los que tengas +52% de winrate y guarda los campeones que estás practicando (<45% WR) para normales.",
    }

    kb = {
        "game": "League of Legends: Wild Rift",
        "version": champs_meta.get("version", "2027.1"),
        "total_champions": len(kb_champions),
        "wr_item_rules": items_meta.get("item_system_rules", ""),
        "wr_rune_rules": runes_meta.get("rune_system_rules", ""),
        "situational_guides": situational_guides,
        "keystones": keystones,
        "macro_pillars": wr_macro_pillars,
        "champions": kb_champions,
    }

    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    with OUT_PATH.open("w", encoding="utf-8") as f:
        json.dump(kb, f, ensure_ascii=False, separators=(",", ":"))

    # Copiar automáticamente a assets de Android para mantener 100% sincronía
    android_asset = ROOT / "drafting" / "android" / "app" / "src" / "main" / "assets" / "wr_coach_kb.json"
    if android_asset.parent.exists():
        with android_asset.open("w", encoding="utf-8") as f:
            json.dump(kb, f, ensure_ascii=False, separators=(",", ":"))
        print(f"OK: Sincronizado en Android assets -> {android_asset}")

    size_kb = OUT_PATH.stat().st_size / 1024.0
    print(f"OK: Base de conocimiento generada en {OUT_PATH} ({size_kb:.1f} KB, {len(kb_champions)} campeones)")


if __name__ == "__main__":
    main()
