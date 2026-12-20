#!/usr/bin/env python3
"""
Compilador y Validador del Árbol de Conocimiento V4 en la Nube (`website/data/v4/`).

Arquitectura orientada a IA Local V4 + OTA por ramas:
- Fuente de verdad única para las 4 pantallas (Libro, Laboratorio, Index, Chatbot/Aureon).
- Organiza ítems, runas, hechizos y campeones por RAMAS (arquetipos + etiquetas de mecánica)
  para que el motor simbólico y la IA V4 solo lean la rama relevante y descubran
  automáticamente nuevos objetos/runas de futuros parches sin reentrenar.
- Valida 100% contra los catálogos oficiales de Wild Rift Patch 7.3h:
    * backend/json/wr_champions.json (144 campeones, incluye Rek'Sai)
    * backend/json/wr_items.json (ítems activos completos + Botas Nivel 3)
    * backend/json/wr_runes.json (13 Runas Clave, 4 Ramas Menores, 9 Hechizos)
    * drafting/android/app/src/main/assets/wr_draft_rules.json (reglas anti-error)

Uso:
    python local_ai/build_wr_knowledge_v4.py
"""

from __future__ import annotations

import hashlib
import json
import re
import unicodedata
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Set, Tuple

ROOT = Path(__file__).resolve().parent.parent
CHAMPS_PATH = ROOT / "backend" / "json" / "wr_champions.json"
ITEMS_PATH = ROOT / "backend" / "json" / "wr_items.json"
RUNES_PATH = ROOT / "backend" / "json" / "wr_runes.json"
VECTORS_PATH = ROOT / "drafting" / "assets" / "data" / "wr_vectors.json"
RULES_PATH = ROOT / "drafting" / "android" / "app" / "src" / "main" / "assets" / "wr_draft_rules.json"
VISION_EMBEDDINGS_SRC = ROOT / "local_ai" / "data" / "wr_champ_embeddings.bin"
VISION_ENCODER_SRC = ROOT / "local_ai" / "models" / "mnv3s_feat_fp16.onnx"
ANDROID_ASSETS_DIR = ROOT / "drafting" / "android" / "app" / "src" / "main" / "assets"

OUT_DIR = ROOT / "website" / "data" / "v4"
PATCH_VERSION = "7.3h"
SCHEMA_VERSION = "4.1"

# Mapeo de categorías oficiales de wr_items.json a ramas limpias para la IA
ITEM_BRANCH_MAP = {
    "Asesino": "assassin_ad",
    "Luchador": "fighter_bruiser",
    "Tirador": "marksman",
    "Mágico": "mage_ap",
    "Defensa": "tank_resistances",
    "Apoyo": "support_utility",
}

# Campeones con escalados especiales para descubrimiento automático de ítems/runas nuevas
SPECIAL_CHAMPION_SCALING: Dict[str, Dict[str, Any]] = {
    "K'Sante": {
        "scales_with": ["armor", "mr", "hp"],
        "branches": ["tank_resistances", "fighter_bruiser"],
        "resource": "mana",
    },
    "Malphite": {
        "scales_with": ["armor", "ap", "hp"],
        "branches": ["tank_resistances", "mage_ap"],
        "resource": "mana",
    },
    "Rammus": {
        "scales_with": ["armor", "hp"],
        "branches": ["tank_resistances"],
        "resource": "mana",
    },
    "Ornn": {
        "scales_with": ["armor", "mr", "hp"],
        "branches": ["tank_resistances"],
        "resource": "mana",
    },
    "Zed": {
        "scales_with": ["ad", "lethality", "haste"],
        "branches": ["assassin_ad", "fighter_bruiser"],
        "resource": "manaless",
    },
    "Rek'Sai": {
        "scales_with": ["ad", "hp", "haste"],
        "branches": ["fighter_bruiser", "assassin_ad"],
        "resource": "manaless",
        "roles": ["Jungle", "Baron"],
        "vec": [3, 0, 1, 2, 3, 1, 3, 2, 1, 1, 0, 3, 1, 2, 0, 0],
        "tags": ["knockup", "early_gank"],
        "power_curve": [3, 3, 1],
        "runes": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos",
        "items": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
        "role_builds": {
            "Jungle": [
                {
                    "label": "Jungla Bruiser (OTP Estándar)",
                    "runes": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos",
                    "items": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
                },
                {
                    "label": "Jungla Letalidad / Snowball",
                    "runes": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Precisión: Triunfo",
                    "items": ["Filo fantasmal de Youmuu", "Eclipse", "Filo de la noche"],
                },
            ],
            "Baron": [
                {
                    "label": "Barón Duelo y Sustain",
                    "runes": "Conquistador | Valor: Fuerzas renovadas, Revestimiento de huesos, Sobrecrecimiento | Precisión: Triunfo",
                    "items": ["Eclipse", "Firmamento desgarrado", "Baile de la muerte"],
                }
            ],
        },
    },
}

# Correcciones limpias para campeones que tenían runas/ítems obsoletos en wr_vectors.json
CLEAN_ROLE_BUILD_OVERRIDES: Dict[str, Dict[str, List[Dict[str, Any]]]] = {
    "Fizz": {
        "Jungle": [
            {
                "label": "Jungla Asesino AP (Estándar)",
                "runes": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Inspiración: Trascendencia",
                "items": ["Perdición del liche", "Orbe infinito", "Sombrero mortal de Rabadon"],
            }
        ],
        "Mid": [
            {
                "label": "Mid Asesino Burst",
                "runes": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Inspiración: Trascendencia",
                "items": ["Perdición del liche", "Orbe infinito", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "Mid Seguro vs Poke (Zhonya temprano)",
                "runes": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Valor: Fuerzas renovadas",
                "items": ["Perdición del liche", "Reloj de arena de Zhonya", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Hwei": {
        "Mid": [
            {
                "label": "Mid Control / Quemadura (Estándar)",
                "runes": "Cometa arcano | Inspiración: Banda de maná, Trascendencia, Piroláser | Dominación: Golpe bajo",
                "items": ["Antorcha de fuego negro", "Tormento de Liandry", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "Mid Burst / Poke",
                "runes": "Primer golpe | Inspiración: Banda de maná, Trascendencia, Se avecina tormenta | Dominación: Golpe bajo",
                "items": ["Eco de Luden", "Precisión infalible", "Sombrero mortal de Rabadon"],
            },
        ],
        "Support": [
            {
                "label": "Soporte Poke / Control",
                "runes": "Cometa arcano | Inspiración: Banda de maná, Trascendencia, Piroláser | Dominación: Golpe bajo",
                "items": ["Antorcha de fuego negro", "Mandato imperial", "Morellonomicón"],
            }
        ],
    },
    "Lulu": {
        "Support": [
            {
                "label": "Soporte Encantadora (Estándar)",
                "runes": "Aery | Inspiración: Banda de maná, Trascendencia, Piroláser | Valor: Revitalizar",
                "items": ["Incensario ardiente", "Eco armónico", "Redención"],
            },
            {
                "label": "Soporte Anti-Burst (Guardián)",
                "runes": "Guardián | Valor: Fuente de vida, Revestimiento de huesos, Revitalizar | Inspiración: Trascendencia",
                "items": ["Medallón de los Solari de Hierro", "Eco armónico", "Bendición de Mikael"],
            },
        ],
    },
    "Nasus": {
        "Baron": [
            {
                "label": "Barón Escalado / Duelo (Estándar)",
                "runes": "Garras del inmortal | Valor: Demoler, Fuerzas renovadas, Sobrecrecimiento | Precisión: Triunfo",
                "items": ["Desgarrador divino", "Corazón de hielo", "Coraza dual purpúrea"],
            },
            {
                "label": "Barón Split-Push (Trinidad)",
                "runes": "Pies veloces | Valor: Demoler, Fuerzas renovadas, Sobrecrecimiento | Precisión: Triunfo",
                "items": ["Fuerza de trinidad", "Guantelete de hielo", "Calibrador de Sterak"],
            },
        ],
    },
    "Nocturne": {
        "Jungle": [
            {
                "label": "Jungla Letalidad / Bruiser (Estándar)",
                "runes": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos",
                "items": ["Filo fantasmal de Youmuu", "Eclipse", "Baile de la muerte"],
            },
            {
                "label": "Jungla Asesino Anti-Squishy",
                "runes": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Precisión: Triunfo",
                "items": ["Filo fantasmal de Youmuu", "Filoscuro de Draktharr", "Filo de la noche"],
            },
        ],
    },
    "Tristana": {
        "Dragon": [
            {
                "label": "Dragón Crítico Burst (Estándar)",
                "runes": "Fortalecimiento | Precisión: Brutal, Golpe de gracia, Leyenda: Presteza | Valor: Orbe anulador",
                "items": ["Sanguinaria", "Filo infinito", "Cañón de fuego rápido"],
            },
            {
                "label": "Dragón DPS Anti-Tanques",
                "runes": "Compás letal | Precisión: Brutal, Derribado, Leyenda: Presteza | Valor: Orbe anulador",
                "items": ["Flechas de los Yun Tal", "Filo infinito", "Recuerdos de lord Dominik"],
            },
        ],
    },
    "Tryndamere": {
        "Baron": [
            {
                "label": "Barón Crítico Split-Push (Estándar)",
                "runes": "Compás letal | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Demoler",
                "items": ["Hoja del rey arruinado", "Filoveloz de Navori", "Filo infinito"],
            }
        ],
        "Jungle": [
            {
                "label": "Jungla DPS / Duelo",
                "runes": "Compás letal | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos",
                "items": ["Hoja del rey arruinado", "Filoveloz de Navori", "Filo infinito"],
            }
        ],
    },
    "Viego": {
        "Jungle": [
            {
                "label": "Jungla Bruiser Reset (Estándar)",
                "runes": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos",
                "items": ["Hoja del rey arruinado", "Fuerza de trinidad", "Calibrador de Sterak"],
            },
            {
                "label": "Jungla Crítico / Burst",
                "runes": "Conquistador | Precisión: Brutal, Golpe de gracia, Leyenda: Presteza | Valor: Revestimiento de huesos",
                "items": ["Hoja del rey arruinado", "Recaudadora", "Arcoescudo inmortal"],
            },
        ],
        "Baron": [
            {
                "label": "Barón Duelo Sostenido",
                "runes": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Fuerzas renovadas",
                "items": ["Hoja del rey arruinado", "Fuerza de trinidad", "Baile de la muerte"],
            }
        ],
    },
    "Vladimir": {
        "Mid": [
            {
                "label": "Mid Escalado / Fase (Estándar)",
                "runes": "Irrupción de fase | Inspiración: Trascendencia, Celeridad, Se avecina tormenta | Valor: Revestimiento de huesos",
                "items": ["Creagrietas", "Impulso cósmico", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "Mid Burst / Zhonya",
                "runes": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Valor: Revestimiento de huesos",
                "items": ["Orbe infinito", "Reloj de arena de Zhonya", "Sombrero mortal de Rabadon"],
            },
        ],
        "Baron": [
            {
                "label": "Barón Sustento / Fase",
                "runes": "Irrupción de fase | Inspiración: Trascendencia, Celeridad, Se avecina tormenta | Valor: Fuerzas renovadas",
                "items": ["Creagrietas", "Impulso cósmico", "Sombrero mortal de Rabadon"],
            }
        ],
    },
    "Yunara": {
        "Dragon": [
            {
                "label": "Dragón Crítico / Velocidad (Estándar)",
                "runes": "Compás letal | Precisión: Brutal, Derribado, Leyenda: Presteza | Valor: Orbe anulador",
                "items": ["Flechas de los Yun Tal", "Huracán de Runaan", "Filo infinito"],
            },
            {
                "label": "Dragón Sostenimiento (Pies veloces)",
                "runes": "Pies veloces | Precisión: Brutal, Golpe de gracia, Leyenda: Linaje | Valor: Orbe anulador",
                "items": ["Flechas de los Yun Tal", "Sanguinaria", "Filo infinito"],
            },
        ],
    },
}


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    s = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return re.sub(r"[^a-z0-9]+", "", s)


def slugify(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    s = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return re.sub(r"[^a-z0-9]+", "_", s).strip("_")


def load_json(path: Path) -> Dict[str, Any]:
    with path.open("r", encoding="utf-8") as f:
        return json.load(f)


def write_json(path: Path, data: Any) -> Tuple[str, int]:
    path.parent.mkdir(parents=True, exist_ok=True)
    raw = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
    encoded = raw.encode("utf-8")
    path.write_bytes(encoded)
    return hashlib.sha256(encoded).hexdigest(), len(encoded)


def infer_item_metadata(item: Dict[str, Any], branch: str, mana_items_norm: Set[str]) -> Dict[str, Any]:
    """Enriquece cada objeto oficial con etiquetas de mecánica, escalados y counters situacionales."""
    name = item["name"]
    n = norm(name)
    eff = (item.get("effect") or "").lower()
    eff_norm = norm(eff)

    tags: Set[str] = set()
    scales_with: Set[str] = set()
    counters: Set[str] = set()
    forbidden_if: List[str] = []

    # Tipo de daño base según rama
    damage_type = {
        "assassin_ad": "ad",
        "fighter_bruiser": "ad",
        "marksman": "ad",
        "mage_ap": "ap",
        "tank_resistances": "tank",
        "support_utility": "utility",
    }.get(branch, "utility")

    # Detección de maná
    if n in mana_items_norm or "maná" in eff or "mana" in eff or "lágrima" in eff:
        tags.add("mana")
        scales_with.add("mana")
        forbidden_if.append("manaless")

    # Anti-curación / Anti-escudos / Anti-CC
    if "heridas graves" in eff or "curación enemiga" in eff or "corta-curas" in eff:
        tags.add("anti_heal")
        counters.add("heavy_heal")
    if "antiescudos" in eff or "escudos enemigos" in eff or "escudos actuales" in eff:
        tags.add("anti_shield")
        counters.add("heavy_shield")
    if "disipa" in eff or "control de adversario" in eff or "tenacidad" in eff or "bloquea la primera habilidad" in eff or "bloquea una habilidad" in eff:
        tags.add("anti_cc")
        counters.add("heavy_cc")

    # Anti-tanque / penetración porcentual / % vida
    if "vida máxima" in eff or "vida actual" in eff or "reduce la armadura" in eff or "penetración de armadura (%)" in eff or "penetración de armadura porcentual" in eff or "más vida máxima que tú" in eff:
        tags.add("anti_tank")
        counters.add("heavy_tank")
    if "penetración de armadura (%)" in eff or "penetración de armadura porcentual" in eff:
        tags.add("armor_pen_pct")
    if "penetración mágica (%)" in eff or "penetración mágica porcentual" in eff or "resistencia mágica del enemigo" in eff:
        tags.add("magic_pen_pct")
        tags.add("anti_tank")
        counters.add("heavy_mr")

    # Resistencias defensivas y anti-burst
    if "daño mágico" in eff and ("escudo" in eff or "resistencia mágica" in eff or "reduce un gran porcentaje de todo el daño mágico" in eff):
        tags.add("anti_ap")
        counters.add("heavy_ap")
        scales_with.add("mr")
    if "crítico" in eff and ("reduce el daño" in eff or "contrarresta" in eff):
        tags.add("anti_crit")
        tags.add("anti_ad")
        counters.add("heavy_crit")
        scales_with.add("armor")
    if "velocidad de ataque de los enemigos" in eff or "refleja daño" in eff or "alta armadura" in eff or "escala con tu armadura" in eff:
        tags.add("anti_ad")
        counters.add("heavy_ad")
        scales_with.add("armor")
    if "invulnerable" in eff or "revive" in eff or "retrasa" in eff or "salvavidas" in eff or "al recibir daño fuerte" in eff or "escudo personal" in eff:
        tags.add("anti_burst")
        counters.add("heavy_burst")

    # Ofensivos y arquetipos
    if "letalidad" in eff or "penetración de armadura plana" in eff:
        tags.add("lethality")
        scales_with.add("ad")
    if "crítico" in eff and "reduce el daño" not in eff:
        tags.add("crit")
        scales_with.add("crit")
    if "efectos de impacto" in eff or "velocidad de ataque" in eff:
        tags.add("on_hit_or_as")
        scales_with.add("as")
    if "robo de vida" in eff or "omnisucción" in eff or "restaura vida" in eff or "drena vida" in eff:
        tags.add("sustain")
    if "torretas" in eff or "split-push" in eff or "estructuras" in eff:
        tags.add("split_push")
    if "curaciones y escudos" in eff or "curar o escudar" in eff or "escudo absorbente en área" in eff or "cura a los aliados" in eff:
        tags.add("enchanter_utility")
        scales_with.add("heal_shield_power")
    if "velocidad de habilidad" in eff or "enfriamiento" in eff:
        tags.add("ability_haste")
        scales_with.add("haste")
    if "vida máxima" in eff or "vida adicional" in eff or "vida permanente" in eff:
        scales_with.add("hp")
    if "armadura y rm" in eff or "armadura/rm" in eff:
        scales_with.update(["armor", "mr"])
        tags.add("resistances_scaling")
    if item.get("active"):
        tags.add("active_item")

    # Defaults de escalado si quedó vacío
    if not scales_with:
        if damage_type == "ad":
            scales_with.add("ad")
        elif damage_type == "ap":
            scales_with.add("ap")
        elif damage_type == "tank":
            scales_with.update(["hp", "armor"])
        else:
            scales_with.add("haste")

    item_slug = slugify(name)
    synergies_with: List[str] = []
    if "anti_tank" in tags or "armor_pen_pct" in tags:
        synergies_with.append("extended_fights")
    if "on_hit_or_as" in tags:
        synergies_with.append("auto_attacker")
    if "enchanter_utility" in tags:
        synergies_with.append("ally_heal_or_shield")
    if "split_push" in tags:
        synergies_with.append("turret_shred")

    return {
        "id": item_slug,
        "name": name,
        "media": {
            "asset_slug": item_slug,
            "icon_url": "",
        },
        "cost": item.get("cost", 0),
        "active": bool(item.get("active", False)),
        "damage_type": damage_type,
        "stats": {},
        "scales_with": sorted(scales_with),
        "tags": sorted(tags),
        "counters": sorted(counters),
        "synergies_with": sorted(set(synergies_with)),
        "forbidden_if": sorted(set(forbidden_if)),
        "unique_passive_group": "",
        "patch_status": {
            "is_new": False,
            "reworked": False,
            "buffed": False,
            "nerfed": False,
            "last_changed_patch": PATCH_VERSION,
            "patch_note": "",
        },
        "effect": item.get("effect", ""),
        "ext": {},
    }


def build_boots_branch(items_raw: Dict[str, Any]) -> Dict[str, Any]:
    """Construye la rama oficial de Botas Nivel 2 y Nivel 3 (Wild Rift 7.3+)."""
    boots_cat = items_raw["categories"]["Botas"]
    boot_triggers = {
        "botasdemercurio": {"tags": ["anti_ap", "mr_boots"], "counters": ["heavy_ap", "heavy_magic_burst"], "branches": ["fighter_bruiser", "tank_resistances", "assassin_ad", "mage_ap", "marksman", "support_utility"]},
        "trituradorasencadenadas": {"tags": ["anti_ap", "magic_shield", "tier3_boot"], "counters": ["heavy_ap", "heavy_magic_burst"], "branches": ["fighter_bruiser", "tank_resistances", "assassin_ad", "mage_ap", "marksman", "support_utility"]},
        "botasblindadas": {"tags": ["anti_ad", "armor_boots"], "counters": ["heavy_ad", "heavy_crit"], "branches": ["fighter_bruiser", "tank_resistances", "assassin_ad", "mage_ap", "marksman", "support_utility"]},
        "avanceblindado": {"tags": ["anti_ad", "physical_shield", "tier3_boot"], "counters": ["heavy_ad", "heavy_crit"], "branches": ["fighter_bruiser", "tank_resistances", "assassin_ad", "mage_ap", "marksman", "support_utility"]},
        "grebasdeberserker": {"tags": ["as_boots", "dps"], "counters": ["snowball"], "branches": ["marksman", "fighter_bruiser"]},
        "grebasdemetal": {"tags": ["as_boots", "dps", "tier3_boot"], "counters": ["snowball"], "branches": ["marksman", "fighter_bruiser"]},
        "botasdemana": {"tags": ["ap_boots", "magic_pen_flat", "mana"], "counters": ["snowball", "squishy_enemies"], "branches": ["mage_ap"]},
        "botasdellanzahechizos": {"tags": ["ap_boots", "magic_pen_flat", "tier3_boot"], "counters": ["snowball", "squishy_enemies"], "branches": ["mage_ap"]},
        "botasdinamicas": {"tags": ["ad_boots", "lethality"], "counters": ["snowball", "squishy_enemies"], "branches": ["assassin_ad", "fighter_bruiser"]},
        "botasquebrantarmaduras": {"tags": ["ad_boots", "lethality", "tier3_boot"], "counters": ["snowball", "squishy_enemies"], "branches": ["assassin_ad", "fighter_bruiser"]},
        "botasjoniasdelalucidez": {"tags": ["haste_boots", "utility"], "counters": ["extended_fights"], "branches": ["support_utility", "mage_ap", "fighter_bruiser", "assassin_ad"]},
        "lucidezcarmesi": {"tags": ["haste_boots", "utility", "tier3_boot"], "counters": ["extended_fights"], "branches": ["support_utility", "mage_ap", "fighter_bruiser", "assassin_ad"]},
        "grebascodiciosas": {"tags": ["sustain_boots", "omnivamp"], "counters": ["extended_fights"], "branches": ["fighter_bruiser", "marksman", "assassin_ad"]},
        "botasinmortales": {"tags": ["sustain_boots", "heal_shield_or_damage", "tier3_boot"], "counters": ["extended_fights"], "branches": ["fighter_bruiser", "support_utility", "marksman"]},
    }

    def enrich_boot(b: Dict[str, Any], tier: int) -> Dict[str, Any]:
        meta = boot_triggers.get(norm(b["name"]), {"tags": [f"tier{tier}_boot"], "counters": [], "branches": []})
        bslug = slugify(b["name"])
        out = {
            "id": bslug,
            "name": b["name"],
            "media": {
                "asset_slug": bslug,
                "icon_url": "",
            },
            "tier": tier,
            "cost": b.get("cost", 0),
            "effect": b.get("effect", ""),
            "tags": sorted(set(meta.get("tags", []))),
            "counters": sorted(set(meta.get("counters", []))),
            "good_for_branches": meta.get("branches", []),
            "patch_status": {
                "is_new": False,
                "reworked": False,
                "last_changed_patch": PATCH_VERSION,
                "patch_note": "",
            },
            "ext": {},
        }
        if "base" in b:
            out["evolves_from"] = b["base"]
        return out

    return {
        "schema_version": SCHEMA_VERSION,
        "patch": PATCH_VERSION,
        "branch": "boots_tier3",
        "system_note": "En Wild Rift 7.3+ las botas evolucionan a Nivel 3 (2000-2200g). Los activos como Zhonya, Cimitarra, Gárgola, Solari o Redención son objetos completos en sus ramas de ítems.",
        "tier2_boots": [enrich_boot(b, 2) for b in boots_cat.get("nivel_medio", [])],
        "tier3_boots": [enrich_boot(b, 3) for b in boots_cat.get("mejorado", [])],
    }


def build_runes_and_spells(runes_raw: Dict[str, Any]) -> Tuple[Dict[str, Any], Dict[str, Any], Dict[str, Any]]:
    """Construye keystones.json, minor_trees.json y spells.json con triggers situacionales."""
    keystone_meta = {
        "electrocutar": (["burst", "short_trade"], ["assassin_ad", "mage_ap"], ["vs_squishy"]),
        "cosechaoscura": (["burst", "execute", "snowball"], ["assassin_ad", "mage_ap"], ["vs_squishy", "snowball"]),
        "fortalecimiento": (["burst", "3_hit_amp"], ["marksman", "fighter_bruiser"], ["vs_squishy", "early_lane"]),
        "compasletal": (["attack_speed", "dps", "late_scale"], ["marksman", "fighter_bruiser"], ["vs_tank", "extended_fights"]),
        "piesveloces": (["sustain", "mobility", "safe_lane"], ["marksman", "fighter_bruiser", "assassin_ad"], ["vs_poke", "hard_lane"]),
        "conquistador": (["extended_fights", "sustain", "adaptable"], ["fighter_bruiser", "mage_ap", "marksman"], ["vs_tank", "extended_fights"]),
        "garrasdelinmortal": (["tank_scaling", "hp_stack", "melee_trade"], ["tank_resistances", "fighter_bruiser"], ["melee_lane", "extended_fights"]),
        "guardian": (["peel", "ally_shield", "anti_burst"], ["support_utility", "tank_resistances"], ["vs_burst", "protect_carry"]),
        "aery": (["poke", "shield_heal_amp"], ["support_utility", "mage_ap"], ["enchanter", "lane_poke"]),
        "cometaarcano": (["poke", "scaling_poke"], ["mage_ap", "support_utility"], ["vs_immobile", "long_range"]),
        "irrupciondefase": (["mobility", "kite", "slow_resist"], ["mage_ap", "fighter_bruiser"], ["vs_slows", "vs_dive"]),
        "primergolpe": (["gold_accel", "burst", "poke"], ["assassin_ad", "mage_ap", "marksman"], ["vs_melee", "snowball"]),
        "soberanogelido": (["cc_zone", "engage", "resistances_scaling"], ["tank_resistances", "support_utility"], ["teamfight_engage"]),
    }

    keystones_out = []
    for ks in runes_raw["keystones"]:
        tags, branches, triggers = keystone_meta.get(norm(ks["name"]), ([], [], []))
        kslug = slugify(ks["name"])
        keystones_out.append({
            "id": kslug,
            "name": ks["name"],
            "en": ks.get("en", ""),
            "media": {
                "asset_slug": kslug,
                "icon_url": "",
            },
            "category": ks.get("category", ""),
            "tags": tags,
            "good_for_branches": branches,
            "triggers": triggers,
            "forbidden_if": [],
            "patch_status": {
                "is_new": False,
                "reworked": False,
                "last_changed_patch": PATCH_VERSION,
                "patch_note": "",
            },
            "effect": ks.get("effect", ""),
            "ext": {},
        })

    minor_triggers = {
        "golpebajo": (["true_damage", "cc_synergy"], ["has_cc"], []),
        "impactorepentino": (["true_damage", "dash_synergy"], ["has_dash"], []),
        "ataquepotenciado": (["short_trade", "auto_attack"], ["early_poke"], []),
        "asaltoencadenado": (["combo_burst"], ["spell_combo"], []),
        "tirano": (["execute", "burst"], ["vs_squishy"], []),
        "soberbia": (["snowball", "teamfight_reset"], ["snowball"], []),
        "colecciondeglobosoculares": (["scaling_damage"], ["snowball"], []),
        "cazadorincesante": (["roaming", "mobility"], ["roam_jungle"], []),
        "guardianzombi": (["vision", "scaling_damage"], ["support_or_jungle"], []),
        "brutal": (["on_hit", "early_aa"], ["auto_attacker"], []),
        "triunfo": (["sustain", "teamfight_reset"], ["extended_fights"], []),
        "fervordebatalla": (["ability_dps"], ["extended_fights"], []),
        "ultimoesfuerzo": (["low_hp_duel", "bruiser"], ["melee_duel"], []),
        "derribado": (["anti_tank", "high_hp_target"], ["vs_tank"], []),
        "golpedegracia": (["execute", "burst"], ["vs_squishy"], []),
        "leyendapresteza": (["attack_speed"], ["auto_attacker"], []),
        "leyendavelocidad": (["ability_haste"], ["spell_caster"], []),
        "leyendalinaje": (["sustain", "omnivamp"], ["needs_sustain"], []),
        "demoler": (["split_push", "turret_damage"], ["split_push"], []),
        "fuentedevida": (["ally_heal", "teamfight"], ["support_or_tank"], []),
        "corajedelcoloso": (["cc_shield", "engage"], ["has_hard_cc"], []),
        "inquebrantable": (["resistances_scaling", "slow_resist"], ["frontline_tank", "vs_slows"], []),
        "fuerzasrenovadas": (["anti_poke", "lane_sustain"], ["vs_poke"], []),
        "orbeanulador": (["anti_burst", "lifeline_shield"], ["vs_burst"], []),
        "revestimientodehuesos": (["anti_burst", "short_trade_def"], ["vs_burst", "vs_all_in"], []),
        "sobrecrecimiento": (["hp_scaling", "late_tank"], ["tank_scaling"], []),
        "revitalizar": (["heal_shield_amp"], ["heavy_heal_or_shield"], []),
        "perseverancia": (["tenacity", "anti_cc", "resistances_on_cc"], ["vs_cc"], []),
        "arcanologoaxiomatico": (["ultimate_amp", "ultimate_haste"], ["ult_reliant"], []),
        "bandademana": (["mana_scaling"], ["mana_hungry"], ["manaless"]),
        "botanista": (["lane_sustain", "gold_plants"], ["safe_lane"], []),
        "hextello": (["engage_surprise"], ["engage_support_or_jg"], []),
        "trascendencia": (["ability_haste", "scaling"], ["spell_caster"], []),
        "celeridad": (["mobility", "roaming"], ["ms_reliant"], []),
        "concentracionabsoluta": (["poke_damage", "high_hp_amp"], ["long_range"], []),
        "pirolaser": (["early_poke", "lane_pressure"], ["early_lane"], []),
        "capadelnimbo": (["spell_mobility", "kite"], ["immobile_carry_or_jg"], []),
        "seavecinatormenta": (["late_scaling"], ["late_game"], []),
        "semilleroixtali": (["utility_plants"], ["support_utility"], []),
    }

    trees_out: Dict[str, Any] = {}
    for tree_name, slots in runes_raw["trees"].items():
        trees_out[tree_name] = {}
        for slot_name, runes_list in slots.items():
            enriched = []
            for r in runes_list:
                tags, triggers, forb = minor_triggers.get(norm(r["name"]), ([], [], []))
                rslug = slugify(r["name"])
                enriched.append({
                    "id": rslug,
                    "name": r["name"],
                    "en": r.get("en", ""),
                    "media": {
                        "asset_slug": rslug,
                        "icon_url": "",
                    },
                    "tags": tags,
                    "triggers": triggers,
                    "forbidden_if": forb,
                    "patch_status": {
                        "is_new": False,
                        "reworked": False,
                        "last_changed_patch": PATCH_VERSION,
                        "patch_note": "",
                    },
                    "effect": r.get("effect", ""),
                    "ext": {},
                })
            trees_out[tree_name][slot_name] = enriched

    spell_meta = {
        "destello": (["Baron", "Jungle", "Mid", "Dragon", "Support"], ["core_universal"]),
        "prender": (["Baron", "Mid", "Support"], ["kill_pressure", "vs_heal"]),
        "barrera": (["Mid", "Dragon"], ["vs_burst", "safe_lane"]),
        "extenuacion": (["Support", "Dragon", "Mid"], ["vs_assassin", "vs_burst", "vs_dive"]),
        "curar": (["Dragon", "Support"], ["duo_sustain", "kite"]),
        "fantasmal": (["Baron", "Mid", "Jungle"], ["extended_fights", "immobile_bruiser"]),
        "purificar": (["Dragon", "Mid"], ["vs_cc"]),
        "castigo": (["Jungle"], ["mandatory_jungle"]),
        "teleportar": (["Baron", "Mid"], ["split_push", "macro_map"]),
    }

    spells_out = []
    for sp in runes_raw["summoner_spells"]:
        roles, triggers = spell_meta.get(norm(sp["name"]), ([], []))
        sslug = slugify(sp["name"])
        spells_out.append({
            "id": sslug,
            "name": sp["name"],
            "en": sp.get("en", ""),
            "pt": sp.get("pt", ""),
            "fr": sp.get("fr", ""),
            "media": {
                "asset_slug": sslug,
                "icon_url": "",
            },
            "cooldown": sp.get("cooldown", ""),
            "roles": roles,
            "triggers": triggers,
            "patch_status": {
                "is_new": False,
                "reworked": False,
                "last_changed_patch": PATCH_VERSION,
            },
            "effect": sp.get("effect", ""),
            "ext": {},
        })

    return (
        {
            "schema_version": SCHEMA_VERSION,
            "patch": PATCH_VERSION,
            "rune_system_rules": runes_raw.get("rune_system_rules", ""),
            "keystones": keystones_out,
        },
        {
            "schema_version": SCHEMA_VERSION,
            "patch": PATCH_VERSION,
            "trees": trees_out,
        },
        {
            "schema_version": SCHEMA_VERSION,
            "patch": PATCH_VERSION,
            "summoner_spells": spells_out,
        },
    )


def infer_champion_branches(name: str, vec: List[int], roles: List[str], is_manaless: bool) -> Tuple[List[str], List[str], str]:
    """Determina qué ramas de ítems debe consultar la IA para un campeón y cómo escala."""
    if name in SPECIAL_CHAMPION_SCALING:
        sp = SPECIAL_CHAMPION_SCALING[name]
        return sp["branches"], sp["scales_with"], sp["resource"]

    ad, ap, tank, cc, engage, peel, mob, burst = vec[0], vec[1], vec[2], vec[3], vec[4], vec[5], vec[6], vec[7]
    poke = vec[10]

    branches: List[str] = []
    scales: Set[str] = set()

    if "Dragon" in roles and ad >= 2:
        branches.append("marksman")
        scales.update(["ad", "crit", "as"])
    if tank >= 3:
        branches.append("tank_resistances")
        scales.update(["hp", "armor", "mr"])
    if ap >= 2:
        if "Support" in roles and (peel >= 3 or vec[14] >= 3 or vec[13] >= 3):
            branches.append("support_utility")
            scales.update(["ap", "heal_shield_power", "haste"])
        branches.append("mage_ap")
        scales.update(["ap", "haste"])
    if ad >= 2:
        if burst >= 3 and mob >= 2 and tank == 0 and "Dragon" not in roles:
            branches.append("assassin_ad")
            scales.update(["ad", "lethality", "haste"])
            branches.append("fighter_bruiser")
        elif "Dragon" not in roles:
            branches.append("fighter_bruiser")
            scales.update(["ad", "hp", "haste"])
            if burst >= 2:
                branches.append("assassin_ad")
    if "Support" in roles and "support_utility" not in branches:
        branches.append("support_utility")
        scales.add("haste")
    if not branches:
        branches.append("fighter_bruiser" if ad >= ap else "mage_ap")
        scales.add("ad" if ad >= ap else "ap")

    if not is_manaless and ("mage_ap" in branches or "support_utility" in branches):
        scales.add("mana")

    # Quitar duplicados preservando orden
    seen: Set[str] = set()
    ordered_branches = [b for b in branches if not (b in seen or seen.add(b))]
    return ordered_branches, sorted(scales), ("manaless" if is_manaless else "mana")


def default_spells_for_role(role: str, vec: List[int]) -> Dict[str, Any]:
    if role == "Jungle":
        return {"primary": ["Destello", "Castigo"], "situational": {"extended_fights": ["Fantasmal", "Castigo"]}}
    if role == "Baron":
        if vec[2] >= 2:
            return {"primary": ["Destello", "Teleportar"], "situational": {"kill_pressure": ["Destello", "Prender"], "extended_fights": ["Destello", "Fantasmal"]}}
        return {"primary": ["Destello", "Prender"], "situational": {"split_push": ["Destello", "Teleportar"], "extended_fights": ["Destello", "Fantasmal"]}}
    if role == "Mid":
        if vec[7] >= 3 and vec[6] >= 2:
            return {"primary": ["Destello", "Prender"], "situational": {"vs_cc": ["Destello", "Purificar"], "vs_burst": ["Destello", "Barrera"]}}
        return {"primary": ["Destello", "Barrera"], "situational": {"kill_pressure": ["Destello", "Prender"], "vs_cc": ["Destello", "Purificar"], "vs_assassin": ["Destello", "Extenuación"]}}
    if role == "Dragon":
        return {"primary": ["Destello", "Barrera"], "situational": {"vs_cc": ["Destello", "Purificar"], "vs_assassin": ["Destello", "Extenuación"], "duo_sustain": ["Destello", "Curar"]}}
    # Support
    if vec[4] >= 3 or vec[2] >= 2:
        return {"primary": ["Destello", "Prender"], "situational": {"vs_assassin": ["Destello", "Extenuación"]}}
    return {"primary": ["Destello", "Extenuación"], "situational": {"duo_sustain": ["Destello", "Curar"], "kill_pressure": ["Destello", "Prender"]}}


def build_taxonomy() -> Dict[str, Any]:
    return {
        "schema_version": SCHEMA_VERSION,
        "patch": PATCH_VERSION,
        "description": "Mapa de enrutamiento jerárquico y vocabulario controlado V4.1 para el Motor Simbólico y la IA Local. Diseñado para absorber nuevos campeones, objetos, runas, monstruos y cambios de meta sin reentrenar ni modificar código.",
        "item_branches": {
            "assassin_ad": "catalog/items/assassin_ad.json",
            "fighter_bruiser": "catalog/items/fighter_bruiser.json",
            "marksman": "catalog/items/marksman.json",
            "mage_ap": "catalog/items/mage_ap.json",
            "tank_resistances": "catalog/items/tank_resistances.json",
            "support_utility": "catalog/items/support_utility.json",
            "boots_tier3": "catalog/items/boots_tier3.json",
        },
        "world_branches": {
            "objectives_monsters": "world/objectives_monsters.json",
            "structures_map": "world/structures_map.json",
            "patch_meta": "world/patch_meta.json",
        },
        "controlled_vocabulary": {
            "scaling_stats": [
                "ad", "ap", "hp", "armor", "mr", "haste", "as", "crit",
                "lethality", "magic_pen", "armor_pen", "mana", "energy",
                "true_damage", "on_hit", "heal_shield_power", "omnivamp",
                "lifesteal", "ms", "resistances",
            ],
            "resource_types": ["mana", "manaless", "energy", "fury", "hp", "flow", "ferocity"],
            "archetypes": [
                "assassin", "fighter", "juggernaut", "skirmisher", "marksman",
                "burst_mage", "battle_mage", "artillery_mage", "tank",
                "vanguard", "warden", "enchanter", "catcher", "specialist",
            ],
            "combat_and_counter_tags": [
                "anti_tank", "armor_pen_pct", "magic_pen_pct", "anti_heal",
                "anti_shield", "anti_cc", "anti_ap", "anti_ad", "anti_crit",
                "anti_burst", "anti_poke", "anti_dash", "anti_stealth",
                "anti_splitpush", "anti_execute", "anti_true_damage",
                "sustain", "mobility", "engage", "peel", "split_push",
                "objective_burn", "turret_shred", "vision_control",
                "waveclear", "reset_teamfight", "global_pressure",
                "resistances_scaling", "lethality", "crit", "on_hit_or_as",
                "enchanter_utility", "ability_haste", "active_item", "mana",
            ],
            "champion_mechanics": [
                "heavy_heal", "heavy_shield", "hard_cc", "knockup", "suppress",
                "dash_mobility", "stealth_invis", "execute", "true_damage",
                "reset_on_kill", "global_ult", "zone_control", "anti_dash_zone",
                "revive_or_untarg", "summons_pets", "weapon_swap", "stance_swap",
                "early_gank", "hypercarry", "split_push_threat", "objective_secure",
            ],
            "objective_and_macro_tags": [
                "dragon_elemental", "dragon_elder", "baron_nashor", "rift_herald",
                "jungle_buff", "turret_plates", "inhibitor", "map_portal",
                "seasonal_mechanic", "early_snowball", "late_scaling", "objective_race",
            ],
        },
        "situational_triggers": {
            "heavy_tank": {
                "condition": "2+ enemigos con tank >= 2",
                "weight": 5.5,
                "reason_es": "rompe la armadura/vida de los tanques enemigos",
                "item_tags": ["anti_tank", "armor_pen_pct", "magic_pen_pct"],
                "rune_triggers": ["vs_tank", "extended_fights"],
            },
            "heavy_heal": {
                "condition": "1+ enemigo con sustain_heal >= 3 o tag heavy_heal",
                "weight": 5.8,
                "reason_es": "aplica Heridas Graves para frenar la curación enemiga",
                "item_tags": ["anti_heal"],
                "spell_triggers": ["vs_heal"],
            },
            "heavy_shield": {
                "condition": "2+ enemigos con shield_heavy >= 3 o tag heavy_shield",
                "weight": 5.4,
                "reason_es": "reduce drásticamente los escudos enemigos",
                "item_tags": ["anti_shield"],
            },
            "heavy_cc": {
                "condition": "2+ enemigos con cc >= 3 o 3+ enemigos con cc >= 2",
                "weight": 4.8,
                "reason_es": "protege o limpia el alto control de adversario (CC) rival",
                "item_tags": ["anti_cc"],
                "rune_triggers": ["vs_cc"],
                "spell_triggers": ["vs_cc"],
            },
            "heavy_ap": {
                "condition": "3+ enemigos con ap >= 2 o mayoría mágica clara",
                "weight": 4.6,
                "reason_es": "mitiga el fuerte daño mágico del equipo enemigo",
                "item_tags": ["anti_ap"],
                "boot_tags": ["anti_ap"],
            },
            "heavy_ad": {
                "condition": "3+ enemigos con ad >= 2 o mayoría física clara",
                "weight": 4.4,
                "reason_es": "refuerza tu defensa frente al alto daño físico enemigo",
                "item_tags": ["anti_ad", "anti_crit"],
                "boot_tags": ["anti_ad"],
            },
            "heavy_crit": {
                "condition": "2+ enemigos usuarios de crítico",
                "weight": 5.0,
                "reason_es": "reduce el daño de los impactos críticos enemigos",
                "item_tags": ["anti_crit"],
                "boot_tags": ["anti_ad"],
            },
            "heavy_burst": {
                "condition": "2+ enemigos con burst >= 3",
                "weight": 4.5,
                "reason_es": "te permite sobrevivir al daño explosivo enemigo",
                "item_tags": ["anti_burst"],
                "rune_triggers": ["vs_burst"],
                "spell_triggers": ["vs_assassin", "vs_burst"],
            },
            "heavy_poke": {
                "condition": "rival directo con poke_range >= 3 o 2+ pokers enemigos",
                "weight": 3.4,
                "reason_es": "te da aguante frente al desgaste constante a distancia",
                "item_tags": ["anti_poke", "sustain"],
                "rune_triggers": ["vs_poke"],
            },
            "heavy_mobility": {
                "condition": "2+ enemigos con mobility >= 3",
                "weight": 3.6,
                "reason_es": "frena la alta movilidad y saltos del equipo rival",
                "item_tags": ["anti_dash", "anti_burst"],
                "rune_triggers": ["vs_dive"],
            },
            "heavy_stealth": {
                "condition": "1+ enemigo con tag stealth_invis",
                "weight": 3.8,
                "reason_es": "ayuda a sobrevivir y controlar amenazas con sigilo",
                "item_tags": ["anti_stealth", "vision_control", "anti_burst"],
            },
            "heavy_splitpush": {
                "condition": "1+ enemigo con tag split_push_threat",
                "weight": 3.5,
                "reason_es": "permite responder a la presión dividida en carriles laterales",
                "item_tags": ["anti_splitpush", "waveclear", "mobility"],
                "spell_triggers": ["split_push"],
            },
        },
    }


def build_world_objectives() -> Dict[str, Any]:
    """Catálogo extensible de Dragones, Barón Nashor, Heraldo/Ensamble y monstruos de jungla."""
    return {
        "schema_version": SCHEMA_VERSION,
        "patch": PATCH_VERSION,
        "description": "Objetivos épicos y monstruos de Wild Rift. Si Riot agrega nuevos dragones, cambios al Heraldo o variantes del Barón Nashor, basta actualizar o añadir una entrada aquí.",
        "epic_monsters": [
            {
                "id": "dragon_infernal",
                "name": "Dragón Infernal",
                "category": "dragon_elemental",
                "media": {"asset_slug": "dragon_infernal", "icon_url": ""},
                "spawn_time_sec": 300,
                "respawn_sec": 300,
                "priority_tier": "S",
                "tags": ["dragon_elemental", "damage_amp", "snowball"],
                "buff_effect": "Otorga daño de ataque y poder de habilidad porcentual permanente al equipo.",
                "map_change": "Grieta Infernal: destruye muros clave y abre rutas de flanqueo.",
                "macro_advice": "Alta prioridad para composiciones de ráfaga, asesinos y peleas rápidas.",
                "patch_status": {"is_new": False, "reworked": False, "last_changed_patch": PATCH_VERSION, "patch_note": ""},
                "ext": {},
            },
            {
                "id": "dragon_montana",
                "name": "Dragón de la Montaña",
                "category": "dragon_elemental",
                "media": {"asset_slug": "dragon_montana", "icon_url": ""},
                "spawn_time_sec": 300,
                "respawn_sec": 300,
                "priority_tier": "A",
                "tags": ["dragon_elemental", "resistances", "frontline"],
                "buff_effect": "Otorga armadura y resistencia mágica adicional al equipo.",
                "map_change": "Grieta de la Montaña: añade terreno extra en la jungla que favorece emboscadas y control de zona.",
                "macro_advice": "Excelente valor para composiciones con tanques, peleadores y escalado.",
                "patch_status": {"is_new": False, "reworked": False, "last_changed_patch": PATCH_VERSION, "patch_note": ""},
                "ext": {},
            },
            {
                "id": "dragon_oceano",
                "name": "Dragón del Océano",
                "category": "dragon_elemental",
                "media": {"asset_slug": "dragon_oceano", "icon_url": ""},
                "spawn_time_sec": 300,
                "respawn_sec": 300,
                "priority_tier": "A",
                "tags": ["dragon_elemental", "sustain", "poke_counter"],
                "buff_effect": "Otorga regeneración de vida constante para aguantar asedios y desgaste.",
                "map_change": "Grieta del Océano: expande arbustos y genera más frutos de miel en el mapa.",
                "macro_advice": "Clave contra composiciones de poke o para alargar peleas de equipo.",
                "patch_status": {"is_new": False, "reworked": False, "last_changed_patch": PATCH_VERSION, "patch_note": ""},
                "ext": {},
            },
            {
                "id": "dragon_hielo",
                "name": "Dragón de Hielo",
                "category": "dragon_elemental",
                "media": {"asset_slug": "dragon_hielo", "icon_url": ""},
                "spawn_time_sec": 300,
                "respawn_sec": 300,
                "priority_tier": "S",
                "tags": ["dragon_elemental", "ability_haste", "pick_potential"],
                "buff_effect": "Otorga aceleración de habilidad permanente para todo el equipo.",
                "map_change": "Grieta de Hielo: crea caminos congelados que aumentan la velocidad de movimiento y flores criogénicas.",
                "macro_advice": "Muy fuerte para magos, soportes de utilidad y campeones dependientes de definitivas.",
                "patch_status": {"is_new": False, "reworked": False, "last_changed_patch": PATCH_VERSION, "patch_note": ""},
                "ext": {},
            },
            {
                "id": "dragon_anciano",
                "name": "Dragón Anciano",
                "category": "dragon_elder",
                "media": {"asset_slug": "dragon_anciano", "icon_url": ""},
                "spawn_time_sec": 1080,
                "respawn_sec": 240,
                "priority_tier": "S+",
                "tags": ["dragon_elder", "true_damage", "execute", "game_ender"],
                "buff_effect": "Aplica quemadura de daño verdadero y ejecuta enemigos por debajo de un umbral de vida.",
                "map_change": "Objetivo decisivo de juego tardío.",
                "macro_advice": "Prioridad máxima en late game: prepara visión 45 s antes y empuja oleadas centrales.",
                "patch_status": {"is_new": False, "reworked": False, "last_changed_patch": PATCH_VERSION, "patch_note": ""},
                "ext": {},
            },
            {
                "id": "heraldo_de_la_grieta",
                "name": "Heraldo de la Grieta / Ensamble",
                "category": "rift_herald",
                "media": {"asset_slug": "heraldo_de_la_grieta", "icon_url": ""},
                "spawn_time_sec": 300,
                "respawn_sec": 0,
                "priority_tier": "S",
                "tags": ["rift_herald", "turret_plates", "early_snowball", "turret_shred"],
                "buff_effect": "Permite invocar presión directa contra torretas para reclamar placas y primera torre.",
                "map_change": "Abre el mapa temprano rompiendo la torre de Mid o Barón.",
                "macro_advice": "Usar antes de que caigan las placas de torreta para maximizar la ventaja de oro en equipo.",
                "patch_status": {"is_new": False, "reworked": False, "last_changed_patch": PATCH_VERSION, "patch_note": ""},
                "ext": {},
            },
            {
                "id": "baron_nashor",
                "name": "Barón Nashor",
                "category": "baron_nashor",
                "media": {"asset_slug": "baron_nashor", "icon_url": ""},
                "spawn_time_sec": 720,
                "respawn_sec": 210,
                "priority_tier": "S+",
                "tags": ["baron_nashor", "siege", "waveclear", "game_ender"],
                "buff_effect": "Potencia súbditos cercanos, otorga retirada rápida y estadísticas ofensivas masivas para asediar.",
                "map_change": "Permite cerrar partidas forzando asedio simultáneo en 2 líneas.",
                "macro_advice": "No regales peleas sin visión; si el rival cede el foso, asegúralo con DPS constante y Castigo.",
                "patch_status": {"is_new": False, "reworked": False, "last_changed_patch": PATCH_VERSION, "patch_note": ""},
                "ext": {},
            },
        ],
        "jungle_camps": [
            {
                "id": "mejora_roja",
                "name": "Espino Rojo (Buff Rojo)",
                "media": {"asset_slug": "mejora_roja", "icon_url": ""},
                "tags": ["jungle_buff", "slow", "true_damage", "early_gank"],
                "buff_effect": "Los ataques aplican quemadura de daño verdadero y ralentización; evoluciona en mid/late para compartirse.",
                "ext": {},
            },
            {
                "id": "mejora_azul",
                "name": "Guardián Azul (Buff Azul)",
                "media": {"asset_slug": "mejora_azul", "icon_url": ""},
                "tags": ["jungle_buff", "mana_regen", "ability_haste"],
                "buff_effect": "Aceleración de habilidad y regeneración de maná/energía; evoluciona en mid/late para compartirse.",
                "ext": {},
            },
            {
                "id": "escurridizo",
                "name": "Escurridizo del Río",
                "media": {"asset_slug": "escurridizo", "icon_url": ""},
                "tags": ["vision_control", "river_speed"],
                "buff_effect": "Otorga santuario de visión y velocidad de movimiento en el río frente a Dragón o Barón.",
                "ext": {},
            },
        ],
    }


def build_world_structures() -> Dict[str, Any]:
    """Reglas de torretas, placas, inhibidores y mecánicas de mapa de Wild Rift."""
    return {
        "schema_version": SCHEMA_VERSION,
        "patch": PATCH_VERSION,
        "description": "Estructura del mapa y torretas de Wild Rift. Permite adaptar consejos macro si Riot cambia tiempos de placas, daño de torretas o mecánicas de temporada.",
        "turrets": {
            "outer_turret": {
                "plating_fall_sec": 450,
                "first_turret_bonus": True,
                "tags": ["turret_plates", "early_snowball"],
                "macro_rule": "Prioriza placas antes del minuto 7:30 y evita perder oleadas bajo torre al rotar.",
            },
            "inner_turret": {
                "tags": ["map_control", "gold_swing"],
                "macro_rule": "Derribar torres interiores abre la jungla enemiga para invadir y controlar visión de Nashor.",
            },
            "inhibitor_turret": {
                "tags": ["inhibitor", "super_minions"],
                "macro_rule": "Al caer una torre de inhibidor salen supersúbditos que fuerzan a un rival a defender, regalando ventaja numérica en objetivos.",
            },
            "nexus": {
                "tags": ["game_ender"],
                "macro_rule": "El Nexo en Wild Rift se defiende atacando automáticamente; asegúrate de entrar con oleada o tanque al frente.",
            },
        },
        "map_mechanics": [
            {
                "id": "fruto_de_miel",
                "name": "Fruto de miel",
                "tags": ["lane_sustain", "river_control"],
                "effect": "Restaura vida y maná; se potencia con la runa Botanista.",
                "ext": {},
            },
            {
                "id": "flor_del_adivino",
                "name": "Flor del adivino",
                "tags": ["vision_control"],
                "effect": "Revela enemigos y centinelas en un cono antes de acercarte a objetivos o arbustos.",
                "ext": {},
            },
            {
                "id": "cono_explosivo",
                "name": "Cono explosivo",
                "tags": ["mobility", "escape"],
                "effect": "Permite saltar muros para robar objetivos o escapar sin gastar Destello.",
                "ext": {},
            },
        ],
        "ext": {},
    }


def build_world_patch_meta() -> Dict[str, Any]:
    """Resumen vivo del meta del parche actual (actualizable por OTA sin tocar el código ni reentrenar)."""
    return {
        "schema_version": SCHEMA_VERSION,
        "patch": PATCH_VERSION,
        "game_pace": "mid_snowball",
        "season_theme": "Wild Rift 7.3+ (Botas Nivel 3 + Objetos Activos Completos)",
        "objective_priority_order": [
            "heraldo_de_la_grieta",
            "dragon_infernal",
            "dragon_hielo",
            "baron_nashor",
            "dragon_anciano",
        ],
        "macro_rules": [
            "En minuto 5:00 evalúa prioridad de línea: si tu equipo tiene mejor pelea temprana o presión en Top/Mid, prioriza Heraldo para cobrar placas antes de las 7:30.",
            "Con Botas Nivel 3 (2000-2200g), completar la evolución defensiva (Avance blindado / Trituradoras encadenadas) cambia drásticamente los duelos contra composiciones full AD o full AP.",
            "Objetos activos clave como Reloj de arena de Zhonya, Cimitarra mercurial, Redención y Solari ocupan slot completo de objeto y no encantamiento de bota.",
            "A partir del minuto 12:00, el control de visión alrededor del Barón Nashor define la partida; evita mostrar al jungla en el lado opuesto del mapa.",
        ],
        "active_meta_shifts": [
            "Rek'Sai activa en el catálogo oficial (144 campeones).",
            "Botas Nivel 3 y objetos activos completos vigentes en todas las líneas.",
        ],
        "ext": {},
    }


def infer_champion_profile_meta(cname: str, vec: List[int], roles: List[str], branches: List[str]) -> Dict[str, Any]:
    """Infiere arquetipo, perfil de daño, rango, alias y perfil de objetivos para cada campeón."""
    ad, ap, tank, cc, engage, peel, mob, burst = vec[0], vec[1], vec[2], vec[3], vec[4], vec[5], vec[6], vec[7]
    anti_tank, poke, early, late, heal, shield = vec[8], vec[10], vec[11], vec[12], vec[13], vec[14]

    if ad >= 2 and ap >= 2:
        damage_profile = "hybrid"
    elif ap > ad:
        damage_profile = "ap"
    elif ad > ap:
        damage_profile = "ad"
    else:
        damage_profile = "utility"

    primary_branch = branches[0] if branches else "fighter_bruiser"
    archetype = {
        "assassin_ad": "assassin",
        "fighter_bruiser": "fighter",
        "marksman": "marksman",
        "mage_ap": "burst_mage" if burst >= 3 else ("artillery_mage" if poke >= 3 else "battle_mage"),
        "tank_resistances": "vanguard" if engage >= 3 else ("warden" if peel >= 3 else "tank"),
        "support_utility": "enchanter" if (heal >= 2 or shield >= 2) else "catcher",
    }.get(primary_branch, "specialist")

    range_type = "ranged" if ("Dragon" in roles or poke >= 2 or primary_branch in ("marksman", "mage_ap")) else "melee"

    key_mechanics: List[str] = []
    if heal >= 3:
        key_mechanics.append("heavy_heal")
    if shield >= 3:
        key_mechanics.append("heavy_shield")
    if cc >= 3:
        key_mechanics.append("hard_cc")
    if mob >= 3:
        key_mechanics.append("dash_mobility")
    if vec[15] >= 3:
        key_mechanics.append("anti_dash_zone")
    if late >= 3 and "Dragon" in roles:
        key_mechanics.append("hypercarry")

    # Perfil de objetivos (1-3)
    obj_dps = 3 if (anti_tank >= 3 or primary_branch == "marksman") else (2 if (ad >= 2 or ap >= 2) else 1)
    turret_shred = 3 if (primary_branch == "marksman" or (ad >= 3 and early >= 2)) else (2 if ad >= 2 else 1)
    steal_threat = 3 if ("Jungle" in roles and (mob >= 2 or burst >= 2)) else (2 if poke >= 3 else 1)

    base_alias = norm(cname)
    aliases = sorted({cname.lower(), base_alias})

    return {
        "aliases": aliases,
        "archetype": archetype,
        "damage_profile": damage_profile,
        "range_type": range_type,
        "key_mechanics": key_mechanics,
        "objective_profile": {
            "dragon_baron_dps": obj_dps,
            "turret_shred": turret_shred,
            "smite_or_steal_threat": steal_threat,
        },
    }


def validate_rune_string(rune_str: str, valid_keystones: Set[str], valid_minors: Set[str], is_manaless: bool) -> List[str]:
    errors: List[str] = []
    parts = [p.strip() for p in rune_str.split("|") if p.strip()]
    if len(parts) < 3:
        return [f"Formato incompleto de runas: '{rune_str}'"]
    ks = parts[0]
    if norm(ks) not in valid_keystones:
        errors.append(f"Runa clave no oficial: '{ks}'")
    for block in parts[1:]:
        if ":" in block:
            _, rhs = block.split(":", 1)
        else:
            rhs = block
        for r in [x.strip() for x in rhs.split(",") if x.strip()]:
            rn = norm(r)
            if rn not in valid_minors:
                errors.append(f"Runa menor no oficial/obsoleta: '{r}'")
            if is_manaless and rn == "bandademana":
                errors.append("Banda de maná asignada a campeón sin maná")
    return errors


def main() -> None:
    champs_raw = load_json(CHAMPS_PATH)
    items_raw = load_json(ITEMS_PATH)
    runes_raw = load_json(RUNES_PATH)
    vectors_raw = load_json(VECTORS_PATH)
    rules_raw = load_json(RULES_PATH)

    manaless_norm = {norm(c) for c in rules_raw.get("manaless_champions", [])}
    manaless_norm.add("reksai")
    mana_items_norm = {norm(i) for i in rules_raw.get("mana_items", [])}

    # Conjuntos oficiales para validación estricta
    valid_items_norm: Set[str] = set()
    for cat_name, cat_data in items_raw["categories"].items():
        for group_list in cat_data.values():
            if isinstance(group_list, list):
                for it in group_list:
                    valid_items_norm.add(norm(it["name"]))

    valid_keystones_norm = {norm(k["name"]) for k in runes_raw["keystones"]}
    valid_minors_norm: Set[str] = set()
    for slots in runes_raw["trees"].values():
        for rlist in slots.values():
            for r in rlist:
                valid_minors_norm.add(norm(r["name"]))

    manifest_files: Dict[str, Dict[str, Any]] = {}

    def emit(rel_path: str, data: Any, description: str) -> None:
        sha, size = write_json(OUT_DIR / rel_path, data)
        manifest_files[rel_path] = {
            "sha256": sha,
            "bytes": size,
            "description": description,
        }

    # 1. core/rules.json
    rules_out = dict(rules_raw)
    if "Rek'Sai" not in rules_out["manaless_champions"]:
        rules_out["manaless_champions"] = sorted(set(rules_out["manaless_champions"] + ["Rek'Sai"]))
    rules_out["schema_version"] = SCHEMA_VERSION
    rules_out["patch"] = PATCH_VERSION
    rules_out["item_system_rules"] = items_raw.get("item_system_rules", "")
    rules_out["unique_passive_groups"]["magic_pen_pct"] = ["Bastón del Vacío", "Florescencia sepulcral", "Maldición sanguinolenta"]
    emit("core/rules.json", rules_out, "Reglas deterministas anti-error (maná, pasivas únicas, resistencias, sistema 7.3+)")

    # 2. core/taxonomy.json + world/*.json (Dragones, Nashor, Heraldo, Torres y Meta del Parche)
    emit("core/taxonomy.json", build_taxonomy(), "Mapa de ramas, vocabulario controlado y triggers data-driven V4.1")
    emit("world/objectives_monsters.json", build_world_objectives(), "Catálogo extensible de Dragones, Barón Nashor, Heraldo y monstruos de jungla")
    emit("world/structures_map.json", build_world_structures(), "Reglas de torretas, placas, inhibidores y mecánicas del mapa")
    emit("world/patch_meta.json", build_world_patch_meta(), "Meta activo del parche, ritmo de partida y prioridad de objetivos")

    # Mapa inverso de pasivas únicas para etiquetar ítems automáticamente
    item_to_passive_group: Dict[str, str] = {}
    for gname, gitems in rules_out.get("unique_passive_groups", {}).items():
        for gi in gitems:
            item_to_passive_group[norm(gi)] = gname

    # 3. catalog/items/*.json (por ramas)
    for cat_es, branch_id in ITEM_BRANCH_MAP.items():
        cat_data = items_raw["categories"][cat_es]
        upgraded = [infer_item_metadata(it, branch_id, mana_items_norm) for it in cat_data.get("mejoradas", [])]
        mid_tier = [infer_item_metadata(it, branch_id, mana_items_norm) for it in cat_data.get("nivel_medio", [])]
        starters = [infer_item_metadata(it, branch_id, mana_items_norm) for it in cat_data.get("iniciales", [])]
        for group_list in (upgraded, mid_tier, starters):
            for entry in group_list:
                entry["unique_passive_group"] = item_to_passive_group.get(norm(entry["name"]), "")
        branch_doc: Dict[str, Any] = {
            "schema_version": SCHEMA_VERSION,
            "patch": PATCH_VERSION,
            "branch": branch_id,
            "category_es": cat_es,
            "total_upgraded": len(upgraded),
            "upgraded_items": upgraded,
            "mid_tier_items": mid_tier,
        }
        if starters:
            branch_doc["starter_items"] = starters
        emit(f"catalog/items/{branch_id}.json", branch_doc, f"Rama de objetos oficiales Wild Rift: {cat_es}")

    # 4. catalog/items/boots_tier3.json
    emit("catalog/items/boots_tier3.json", build_boots_branch(items_raw), "Botas Nivel 2 y Nivel 3 oficiales de Wild Rift 7.3+")

    # 5. catalog/runes/keystones.json, minor_trees.json, catalog/spells.json
    ks_doc, minors_doc, spells_doc = build_runes_and_spells(runes_raw)
    emit("catalog/runes/keystones.json", ks_doc, "13 Runas Clave oficiales de Wild Rift con triggers situacionales")
    emit("catalog/runes/minor_trees.json", minors_doc, "4 Ramas de Runas Menores oficiales de Wild Rift con swaps situacionales")
    emit("catalog/spells.json", spells_doc, "9 Hechizos de Invocador oficiales de Wild Rift con condiciones de uso")

    # 6. champions/index.json + champions/otp_builds/*.json + core/synergies_counters.json
    official_lanes: Dict[str, List[str]] = champs_raw["lanes"]
    official_champ_set: Set[str] = set()
    champ_roles_from_official: Dict[str, List[str]] = {}
    for lane, clist in official_lanes.items():
        for cname in clist:
            official_champ_set.add(cname)
            champ_roles_from_official.setdefault(cname, []).append(lane)

    vec_champs: Dict[str, Any] = vectors_raw["champions"]
    champions_index: Dict[str, Any] = {}
    otp_by_lane: Dict[str, Dict[str, Any]] = {lane: {} for lane in ["Baron", "Jungle", "Mid", "Dragon", "Support"]}
    validation_errors: List[str] = []

    for cname in sorted(official_champ_set):
        is_manaless = norm(cname) in manaless_norm
        if cname in vec_champs:
            src = vec_champs[cname]
            vec = src["vec"]
            roles = champ_roles_from_official.get(cname, src["roles"])
            tags = src.get("tags", [])
            power_curve = src.get("power_curve", [2, 2, 2])
            core_runes = src["runes"]
            core_items = src["items"]
            role_builds = CLEAN_ROLE_BUILD_OVERRIDES.get(cname, src.get("role_builds", {}))
        elif cname in SPECIAL_CHAMPION_SCALING:
            sp = SPECIAL_CHAMPION_SCALING[cname]
            vec = sp["vec"]
            roles = sp["roles"]
            tags = sp["tags"]
            power_curve = sp["power_curve"]
            core_runes = sp["runes"]
            core_items = sp["items"]
            role_builds = sp["role_builds"]
        else:
            validation_errors.append(f"Campeón oficial sin vector definido: {cname}")
            continue

        branches, scales_with, resource = infer_champion_branches(cname, vec, roles, is_manaless)

        # Validación estricta de runas y objetos núcleo
        for err in validate_rune_string(core_runes, valid_keystones_norm, valid_minors_norm, is_manaless):
            validation_errors.append(f"[{cname} core] {err}")
        for it in core_items:
            if norm(it) not in valid_items_norm:
                validation_errors.append(f"[{cname} core] Objeto no oficial: '{it}'")
            if is_manaless and norm(it) in mana_items_norm:
                validation_errors.append(f"[{cname} core] Objeto de maná en campeón sin maná: '{it}'")

        spells_by_role = {r: default_spells_for_role(r, vec) for r in roles}
        cslug = slugify(cname)
        prof = infer_champion_profile_meta(cname, vec, roles, branches)

        champions_index[cname] = {
            "id": cslug,
            "name": cname,
            "aliases": prof["aliases"],
            "media": {
                "asset_slug": cslug,
                "icon_url": "",
                "splash_url": "",
            },
            "roles": roles,
            "archetype": prof["archetype"],
            "damage_profile": prof["damage_profile"],
            "range_type": prof["range_type"],
            "resource": resource,
            "scales_with": scales_with,
            "branches": branches,
            "vec": vec,
            "tags": sorted(set(tags) | set(prof["key_mechanics"])),
            "power_curve": power_curve,
            "abilities": {
                "passive": "",
                "q": "",
                "w": "",
                "e": "",
                "r": "",
                "key_mechanics": prof["key_mechanics"],
                "combo_summary": "",
            },
            "objective_profile": prof["objective_profile"],
            "default_runes": core_runes,
            "default_items": core_items,
            "spells_by_role": spells_by_role,
            "patch_status": {
                "is_new": cname == "Rek'Sai",
                "released_patch": PATCH_VERSION if cname == "Rek'Sai" else "",
                "meta_tier": "A",
                "last_changed_patch": PATCH_VERSION,
                "change_type": "new_champion" if cname == "Rek'Sai" else "unchanged",
            },
            "ext": {},
        }

        # Poblar champions/otp_builds/{lane}.json validando cada build
        for lane in roles:
            lane_opts = role_builds.get(lane) or [
                {"label": "Estándar", "runes": core_runes, "items": core_items}
            ]
            clean_opts = []
            for opt in lane_opts:
                for err in validate_rune_string(opt["runes"], valid_keystones_norm, valid_minors_norm, is_manaless):
                    validation_errors.append(f"[{cname} {lane} '{opt['label']}'] {err}")
                for it in opt["items"]:
                    if norm(it) not in valid_items_norm:
                        validation_errors.append(f"[{cname} {lane} '{opt['label']}'] Objeto no oficial: '{it}'")
                    if is_manaless and norm(it) in mana_items_norm:
                        validation_errors.append(f"[{cname} {lane} '{opt['label']}'] Objeto de maná en campeón sin maná: '{it}'")
                clean_opts.append({
                    "label": opt["label"],
                    "spells": spells_by_role[lane]["primary"],
                    "runes": opt["runes"],
                    "core_items": opt["items"],
                })
            otp_by_lane[lane][cname] = {
                "branches": branches,
                "scales_with": scales_with,
                "spells": spells_by_role[lane],
                "builds": clean_opts,
            }

    if validation_errors:
        print(f"ERROR: Se detectaron {len(validation_errors)} inconsistencias contra catálogos oficiales:")
        for e in validation_errors[:40]:
            print("  -", e)
        raise SystemExit(1)

    emit(
        "core/synergies_counters.json",
        {
            "schema_version": SCHEMA_VERSION,
            "patch": PATCH_VERSION,
            "dims": vectors_raw["dims"],
            "w_cnt": vectors_raw["w_cnt"],
            "w_syn": vectors_raw["w_syn"],
            "hard_counters": vectors_raw["hard_counters"],
            "duos": vectors_raw["duos"],
            "lanes": official_lanes,
        },
        "Matrices bilineales, hard counters, duos y asignación oficial de líneas (144 campeones)",
    )

    emit(
        "champions/index.json",
        {
            "schema_version": SCHEMA_VERSION,
            "patch": PATCH_VERSION,
            "total_champions": len(champions_index),
            "champions": champions_index,
        },
        f"Índice maestro de {len(champions_index)} campeones oficiales de Wild Rift (incluye Rek'Sai)",
    )

    for lane, lane_map in otp_by_lane.items():
        lane_slug = lane.lower()
        emit(
            f"champions/otp_builds/{lane_slug}.json",
            {
                "schema_version": SCHEMA_VERSION,
                "patch": PATCH_VERSION,
                "lane": lane,
                "total_champions": len(lane_map),
                "champions": lane_map,
            },
            f"Builds curadas y hechizos por campeón para la línea de {lane}",
        )

    # 7. vision/wr_champ_embeddings.bin (OTA de retratos neuronales para bans y hovers de nuevos campeones)
    if VISION_EMBEDDINGS_SRC.exists():
        emb_bytes = VISION_EMBEDDINGS_SRC.read_bytes()
        emb_dst = OUT_DIR / "vision" / "wr_champ_embeddings.bin"
        emb_dst.parent.mkdir(parents=True, exist_ok=True)
        emb_dst.write_bytes(emb_bytes)
        manifest_files["vision/wr_champ_embeddings.bin"] = {
            "sha256": hashlib.sha256(emb_bytes).hexdigest(),
            "bytes": len(emb_bytes),
            "description": "Embeddings Int8 MobileNetV3-Small para reconocer bans/hovers de campeones nuevos vía OTA",
        }
        if ANDROID_ASSETS_DIR.exists():
            (ANDROID_ASSETS_DIR / "wr_champ_embeddings.bin").write_bytes(emb_bytes)
            if VISION_ENCODER_SRC.exists() and not (ANDROID_ASSETS_DIR / "mnv3s_feat_fp16.onnx").exists():
                (ANDROID_ASSETS_DIR / "mnv3s_feat_fp16.onnx").write_bytes(VISION_ENCODER_SRC.read_bytes())

    # 8. manifest.json (1 KB para chequeo OTA rápido)
    total_bytes = sum(v["bytes"] for v in manifest_files.values())
    manifest = {
        "schema_version": SCHEMA_VERSION,
        "patch": PATCH_VERSION,
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "total_champions": len(champions_index),
        "total_files": len(manifest_files),
        "total_bytes": total_bytes,
        "files": manifest_files,
    }
    write_json(OUT_DIR / "manifest.json", manifest)

    print(f"OK: Árbol V4 generado en {OUT_DIR}")
    print(f"   - Campeones oficiales validados: {len(champions_index)} (incluye Rek'Sai: {'Rek\'Sai' in champions_index})")
    print(f"   - Archivos de ramas generados:   {len(manifest_files)} + manifest.json")
    print(f"   - Peso total sin comprimir:      {total_bytes / 1024:.1f} KB")


if __name__ == "__main__":
    main()
