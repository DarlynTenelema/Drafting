#!/usr/bin/env python3
"""
Enriquece `website/data/v4/champions/index.json` y `website/data/v4/core/synergies_counters.json`
con:
  1. Corrección de arquetipos (`juggernaut`, `skirmisher`, `assassin`, `warden`, `vanguard`, etc.)
     y `range_type` (`melee` vs `ranged`) mal etiquetados.
  2. Corrección de valores inflados de `ANTI_DASH_ZONE` / `CC` en campeones sin zona anti-dash real.
  3. Etiquetas mecánicas ricas (`tags` + `abilities.key_mechanics`) basadas en las habilidades
     reales de los 144 campeones de Wild Rift (0 campeones vacíos).
  4. Matrices bilineales `w_cnt` y `w_syn` equilibradas para que todas las identidades tácticas
     (asesinos, poke, split-push, hypercarries, enchanters, wombo-combo, bruisers, tanques)
     compitan de forma justa según las necesidades reales del draft.
"""

from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
V4_DIR = ROOT / "website" / "data" / "v4"
INDEX_PATH = V4_DIR / "champions" / "index.json"
SYN_PATH = V4_DIR / "core" / "synergies_counters.json"

# Correcciones exactas de archetype y range_type
ARCHETYPE_FIXES: dict[str, str] = {
    # Assassins
    "Akali": "assassin",
    "Diana": "assassin",
    "Ekko": "assassin",
    "Evelynn": "assassin",
    "Fizz": "assassin",
    "Kassadin": "assassin",
    "Katarina": "assassin",
    "Kha'Zix": "assassin",
    "Kayn": "assassin",
    "Nocturne": "assassin",
    "Pyke": "assassin",
    "Rengar": "assassin",
    "Talon": "assassin",
    "Yone": "assassin",
    "Zed": "assassin",
    # Skirmishers / Duelists
    "Ambessa": "skirmisher",
    "Camille": "skirmisher",
    "Fiora": "skirmisher",
    "Gwen": "skirmisher",
    "Irelia": "skirmisher",
    "Jax": "skirmisher",
    "Kayle": "skirmisher",
    "Lillia": "skirmisher",
    "Maestro Yi": "skirmisher",
    "Nilah": "skirmisher",
    "Riven": "skirmisher",
    "Sylas": "skirmisher",
    "Tryndamere": "skirmisher",
    "Viego": "skirmisher",
    "Yasuo": "skirmisher",
    # Juggernauts
    "Aatrox": "juggernaut",
    "Darius": "juggernaut",
    "Dr. Mundo": "juggernaut",
    "Garen": "juggernaut",
    "Mordekaiser": "juggernaut",
    "Nasus": "juggernaut",
    "Olaf": "juggernaut",
    "Sett": "juggernaut",
    "Shyvana": "juggernaut",
    "Urgot": "juggernaut",
    "Volibear": "juggernaut",
    # Marksmen
    "Akshan": "marksman",
    "Kindred": "marksman",
    # Mages / Catchers / Vanguards
    "Lux": "artillery_mage",
    "Morgana": "catcher",
    "Swain": "battle_mage",
    "Rakan": "vanguard",
    "Blitzcrank": "catcher",
    "Thresh": "catcher",
    "Nautilus": "vanguard",
    "Maokai": "vanguard",
    "Cho'Gath": "tank",
    "Skarner": "vanguard",
    "Singed": "tank",
    "Gragas": "vanguard",
    "Gnar": "fighter",
    "Rumble": "battle_mage",
    "Kennen": "battle_mage",
}

RANGE_FIXES: dict[str, str] = {
    # True melee champs previously tagged ranged
    "Akali": "melee",
    "Diana": "melee",
    "Ekko": "melee",
    "Evelynn": "melee",
    "Fizz": "melee",
    "Gragas": "melee",
    "Gwen": "melee",
    "Jax": "melee",
    "Kassadin": "melee",
    "Katarina": "melee",
    "Lillia": "melee",
    "Mordekaiser": "melee",
    "Ornn": "melee",
    "Rumble": "melee",
    "Shyvana": "melee",
    "Singed": "melee",
    "Sion": "melee",
    "Sylas": "melee",
    "Yone": "melee",
    # True ranged champs previously tagged melee
    "Akshan": "ranged",
    "Bardo": "ranged",
    "Janna": "ranged",
    "Kindred": "ranged",
    "Lulu": "ranged",
    "Nami": "ranged",
    "Sona": "ranged",
    "Soraka": "ranged",
    "Swain": "ranged",
    "Yuumi": "ranged",
    "Zilean": "ranged",
}

# Solo campeones con anti-dash real de zona o castigo explícito a dashes conservan ADASH >= 2
TRUE_ANTIDASH_CHAMPS = {
    "Poppy": 3,
    "Vex": 3,
    "Singed": 2,
    "Taliyah": 3,
    "Galio": 2,
    "Lissandra": 2,
    "Veigar": 2,
    "Maokai": 2,
    "Soraka": 2,  # E silencio en área que cancela canales/combos
}

# Etiquetas tácticas basadas en habilidades reales de cada campeón en Wild Rift
TACTICAL_TAGS: dict[str, list[str]] = {
    "Aatrox": ["lane_bully", "aoe_teamfight", "heavy_heal", "frontline_disruptor", "duelist_1v1"],
    "Ahri": ["pick_catch", "roam_skirmisher", "dash_mobility", "true_damage_shred"],
    "Akali": ["stealth_invis", "anti_carry_dive", "duelist_1v1", "roam_skirmisher", "dash_mobility"],
    "Akshan": ["stealth_invis", "roam_skirmisher", "reset_teamfight", "lane_bully"],
    "Alistar": ["wombo_combo", "frontline_disruptor", "knockup", "protect_enchanter"],
    "Ambessa": ["anti_carry_dive", "duelist_1v1", "dash_mobility", "split_push_threat"],
    "Amumu": ["aoe_teamfight", "wombo_combo", "frontline_disruptor", "objective_control"],
    "Annie": ["aoe_teamfight", "wombo_combo", "pick_catch", "anti_carry_dive"],
    "Ashe": ["global_presence", "pick_catch", "artillery_poke", "zone_control"],
    "Aurelion Sol": ["aoe_teamfight", "zone_control", "global_presence", "hypercarry"],
    "Aurora": ["aoe_teamfight", "stealth_invis", "roam_skirmisher", "zone_control"],
    "Bardo": ["roam_skirmisher", "pick_catch", "zone_control", "protect_enchanter"],
    "Blitzcrank": ["pick_catch", "shield_breaker", "roam_skirmisher"],
    "Brand": ["aoe_teamfight", "anti_tank", "zone_control", "lane_bully"],
    "Braum": ["protect_enchanter", "frontline_disruptor", "wombo_combo"],
    "Caitlyn": ["artillery_poke", "turret_siege", "zone_control", "lane_bully"],
    "Camille": ["split_push_threat", "duelist_1v1", "pick_catch", "anti_carry_dive", "true_damage_shred"],
    "Cho'Gath": ["objective_control", "frontline_disruptor", "true_damage_shred", "zone_control"],
    "Corki": ["artillery_poke", "turret_siege", "aoe_teamfight", "true_damage_shred"],
    "Darius": ["lane_bully", "duelist_1v1", "true_damage_shred", "reset_teamfight", "anti_tank"],
    "Diana": ["wombo_combo", "aoe_teamfight", "anti_carry_dive", "turret_siege"],
    "Dr. Mundo": ["frontline_disruptor", "split_push_threat", "heavy_heal", "turret_siege"],
    "Draven": ["lane_bully", "duelist_1v1", "global_presence"],
    "Ekko": ["anti_carry_dive", "split_push_threat", "roam_skirmisher", "turret_siege"],
    "Evelynn": ["stealth_invis", "anti_carry_dive", "objective_control", "pick_catch"],
    "Ezreal": ["artillery_poke", "global_presence", "dash_mobility"],
    "Fiddlesticks": ["aoe_teamfight", "wombo_combo", "zone_control", "objective_control"],
    "Fiora": ["split_push_threat", "duelist_1v1", "true_damage_shred", "anti_tank", "turret_siege"],
    "Fizz": ["anti_carry_dive", "roam_skirmisher", "pick_catch", "dash_mobility"],
    "Galio": ["global_presence", "wombo_combo", "frontline_disruptor", "anti_ap", "roam_skirmisher"],
    "Garen": ["lane_bully", "split_push_threat", "true_damage_shred", "frontline_disruptor"],
    "Gnar": ["wombo_combo", "split_push_threat", "lane_bully", "frontline_disruptor"],
    "Gragas": ["aoe_teamfight", "zone_control", "frontline_disruptor", "pick_catch"],
    "Graves": ["duelist_1v1", "roam_skirmisher", "objective_control", "lane_bully"],
    "Gwen": ["anti_tank", "true_damage_shred", "split_push_threat", "duelist_1v1", "turret_siege"],
    "Hecarim": ["aoe_teamfight", "roam_skirmisher", "anti_carry_dive", "frontline_disruptor"],
    "Heimerdinger": ["zone_control", "turret_siege", "objective_control", "lane_bully"],
    "Hwei": ["artillery_poke", "zone_control", "aoe_teamfight"],
    "Irelia": ["anti_carry_dive", "duelist_1v1", "split_push_threat", "reset_teamfight"],
    "Janna": ["protect_enchanter", "zone_control", "roam_skirmisher"],
    "Jarvan IV": ["wombo_combo", "frontline_disruptor", "anti_carry_dive", "roam_skirmisher"],
    "Jax": ["split_push_threat", "duelist_1v1", "turret_siege", "anti_carry_dive"],
    "Jayce": ["artillery_poke", "lane_bully", "turret_siege", "split_push_threat"],
    "Jhin": ["pick_catch", "artillery_poke", "zone_control", "objective_control"],
    "Jinx": ["hypercarry", "reset_teamfight", "turret_siege", "aoe_teamfight", "global_presence"],
    "K'Sante": ["frontline_disruptor", "duelist_1v1", "protect_enchanter", "anti_tank"],
    "Kai'Sa": ["anti_carry_dive", "stealth_invis", "hypercarry", "duelist_1v1", "anti_tank"],
    "Kalista": ["lane_bully", "objective_control", "wombo_combo", "duelist_1v1"],
    "Karma": ["artillery_poke", "protect_enchanter", "lane_bully", "roam_skirmisher"],
    "Kassadin": ["hypercarry", "anti_carry_dive", "anti_ap", "roam_skirmisher"],
    "Katarina": ["reset_teamfight", "aoe_teamfight", "anti_carry_dive", "roam_skirmisher", "anti_heal_built_in"],
    "Kayle": ["hypercarry", "protect_enchanter", "split_push_threat", "aoe_teamfight"],
    "Kayn": ["anti_carry_dive", "roam_skirmisher", "anti_tank", "frontline_disruptor"],
    "Kennen": ["aoe_teamfight", "wombo_combo", "lane_bully", "zone_control"],
    "Kha'Zix": ["stealth_invis", "anti_carry_dive", "duelist_1v1", "reset_teamfight", "objective_control"],
    "Kindred": ["objective_control", "duelist_1v1", "protect_enchanter", "anti_tank", "hypercarry"],
    "Kog'Maw": ["hypercarry", "anti_tank", "artillery_poke", "aoe_teamfight"],
    "Lee Sin": ["roam_skirmisher", "pick_catch", "lane_bully", "duelist_1v1", "objective_control"],
    "Leona": ["wombo_combo", "frontline_disruptor", "pick_catch", "roam_skirmisher"],
    "Lillia": ["aoe_teamfight", "anti_tank", "true_damage_shred", "roam_skirmisher"],
    "Lissandra": ["aoe_teamfight", "pick_catch", "anti_dash_zone", "zone_control"],
    "Lucian": ["lane_bully", "duelist_1v1", "dash_mobility", "anti_carry_dive"],
    "Lulu": ["protect_enchanter", "heavy_shield", "anti_carry_dive"],
    "Lux": ["artillery_poke", "pick_catch", "global_presence", "zone_control"],
    "Maestro Yi": ["hypercarry", "true_damage_shred", "reset_teamfight", "objective_control", "duelist_1v1"],
    "Malphite": ["wombo_combo", "frontline_disruptor", "anti_ad", "aoe_teamfight"],
    "Maokai": ["frontline_disruptor", "zone_control", "pick_catch", "aoe_teamfight"],
    "Mel": ["artillery_poke", "zone_control", "pick_catch", "protect_enchanter"],
    "Milio": ["protect_enchanter", "heavy_heal", "heavy_shield", "anti_cc"],
    "Miss Fortune": ["aoe_teamfight", "wombo_combo", "lane_bully"],
    "Mordekaiser": ["duelist_1v1", "anti_tank", "frontline_disruptor", "lane_bully"],
    "Morgana": ["pick_catch", "protect_enchanter", "zone_control", "anti_cc", "objective_control"],
    "Nami": ["protect_enchanter", "wombo_combo", "lane_bully", "heavy_heal"],
    "Nasus": ["split_push_threat", "turret_siege", "duelist_1v1", "hypercarry"],
    "Nautilus": ["pick_catch", "frontline_disruptor", "wombo_combo", "roam_skirmisher"],
    "Nidalee": ["artillery_poke", "roam_skirmisher", "objective_control", "lane_bully"],
    "Nilah": ["aoe_teamfight", "wombo_combo", "hypercarry", "duelist_1v1"],
    "Nocturne": ["global_presence", "anti_carry_dive", "pick_catch", "duelist_1v1"],
    "Norra": ["artillery_poke", "zone_control", "aoe_teamfight"],
    "Nunu y Willump": ["objective_control", "roam_skirmisher", "frontline_disruptor", "aoe_teamfight"],
    "Olaf": ["lane_bully", "duelist_1v1", "true_damage_shred", "anti_cc", "frontline_disruptor"],
    "Orianna": ["wombo_combo", "aoe_teamfight", "zone_control", "protect_enchanter"],
    "Ornn": ["wombo_combo", "frontline_disruptor", "aoe_teamfight", "anti_tank"],
    "Pantheon": ["global_presence", "lane_bully", "roam_skirmisher", "pick_catch"],
    "Poppy": ["anti_dash_zone", "frontline_disruptor", "protect_enchanter", "anti_ad"],
    "Pyke": ["stealth_invis", "pick_catch", "roam_skirmisher", "reset_teamfight"],
    "Rakan": ["wombo_combo", "roam_skirmisher", "aoe_teamfight", "protect_enchanter"],
    "Rammus": ["frontline_disruptor", "anti_ad", "roam_skirmisher", "pick_catch"],
    "Rek'Sai": ["roam_skirmisher", "pick_catch", "anti_carry_dive", "lane_bully"],
    "Rell": ["wombo_combo", "aoe_teamfight", "shield_breaker", "frontline_disruptor"],
    "Renekton": ["lane_bully", "shield_breaker", "duelist_1v1", "frontline_disruptor"],
    "Rengar": ["stealth_invis", "anti_carry_dive", "duelist_1v1", "roam_skirmisher"],
    "Riven": ["duelist_1v1", "split_push_threat", "aoe_teamfight", "roam_skirmisher"],
    "Rumble": ["aoe_teamfight", "wombo_combo", "lane_bully", "zone_control", "anti_tank"],
    "Ryze": ["global_presence", "split_push_threat", "hypercarry", "aoe_teamfight"],
    "Samira": ["aoe_teamfight", "wombo_combo", "reset_teamfight"],
    "Senna": ["global_presence", "artillery_poke", "protect_enchanter", "hypercarry"],
    "Seraphine": ["aoe_teamfight", "wombo_combo", "protect_enchanter", "artillery_poke"],
    "Sett": ["frontline_disruptor", "wombo_combo", "lane_bully", "true_damage_shred", "anti_tank"],
    "Shen": ["global_presence", "protect_enchanter", "split_push_threat", "frontline_disruptor"],
    "Shyvana": ["objective_control", "aoe_teamfight", "frontline_disruptor", "anti_tank"],
    "Singed": ["zone_control", "aoe_teamfight", "anti_dash_zone", "anti_heal_built_in", "frontline_disruptor"],
    "Sion": ["frontline_disruptor", "split_push_threat", "turret_siege", "global_presence"],
    "Sivir": ["aoe_teamfight", "turret_siege", "hypercarry", "wombo_combo"],
    "Skarner": ["pick_catch", "frontline_disruptor", "objective_control", "aoe_teamfight"],
    "Smolder": ["hypercarry", "artillery_poke", "true_damage_shred", "aoe_teamfight"],
    "Sona": ["aoe_teamfight", "wombo_combo", "protect_enchanter", "heavy_heal"],
    "Soraka": ["global_presence", "protect_enchanter", "heavy_heal", "zone_control"],
    "Swain": ["aoe_teamfight", "frontline_disruptor", "zone_control", "heavy_heal", "pick_catch"],
    "Sylas": ["roam_skirmisher", "anti_carry_dive", "duelist_1v1", "heavy_heal"],
    "Syndra": ["pick_catch", "lane_bully", "zone_control", "artillery_poke"],
    "Taliyah": ["global_presence", "anti_dash_zone", "zone_control", "roam_skirmisher"],
    "Talon": ["stealth_invis", "roam_skirmisher", "anti_carry_dive"],
    "Teemo": ["stealth_invis", "zone_control", "lane_bully", "artillery_poke"],
    "Thresh": ["pick_catch", "protect_enchanter", "roam_skirmisher", "zone_control"],
    "Tristana": ["turret_siege", "reset_teamfight", "hypercarry", "anti_carry_dive"],
    "Tryndamere": ["split_push_threat", "duelist_1v1", "turret_siege", "anti_carry_dive"],
    "Twisted Fate": ["global_presence", "pick_catch", "split_push_threat", "turret_siege", "roam_skirmisher"],
    "Twitch": ["stealth_invis", "hypercarry", "aoe_teamfight", "true_damage_shred"],
    "Urgot": ["lane_bully", "frontline_disruptor", "anti_tank", "duelist_1v1"],
    "Varus": ["artillery_poke", "pick_catch", "anti_tank", "anti_heal_built_in", "objective_control"],
    "Vayne": ["anti_tank", "true_damage_shred", "hypercarry", "duelist_1v1", "stealth_invis"],
    "Veigar": ["zone_control", "hypercarry", "pick_catch", "aoe_teamfight"],
    "Vel'Koz": ["artillery_poke", "true_damage_shred", "anti_tank", "aoe_teamfight"],
    "Vex": ["anti_dash_zone", "aoe_teamfight", "roam_skirmisher", "reset_teamfight"],
    "Vi": ["pick_catch", "anti_carry_dive", "objective_control", "frontline_disruptor"],
    "Viego": ["reset_teamfight", "duelist_1v1", "objective_control", "stealth_invis"],
    "Viktor": ["zone_control", "aoe_teamfight", "hypercarry", "artillery_poke"],
    "Vladimir": ["aoe_teamfight", "hypercarry", "heavy_heal", "anti_carry_dive"],
    "Volibear": ["lane_bully", "frontline_disruptor", "turret_siege", "duelist_1v1"],
    "Warwick": ["duelist_1v1", "heavy_heal", "pick_catch", "roam_skirmisher", "objective_control"],
    "Wukong": ["wombo_combo", "aoe_teamfight", "stealth_invis", "frontline_disruptor"],
    "Xayah": ["hypercarry", "zone_control", "objective_control", "aoe_teamfight"],
    "Xin Zhao": ["roam_skirmisher", "lane_bully", "frontline_disruptor", "duelist_1v1"],
    "Yasuo": ["wombo_combo", "duelist_1v1", "hypercarry", "split_push_threat"],
    "Yone": ["wombo_combo", "aoe_teamfight", "anti_carry_dive", "duelist_1v1", "hypercarry"],
    "Yunara": ["hypercarry", "aoe_teamfight", "anti_carry_dive"],
    "Yuumi": ["protect_enchanter", "heavy_heal", "heavy_shield", "hypercarry"],
    "Zed": ["anti_carry_dive", "duelist_1v1", "split_push_threat", "roam_skirmisher"],
    "Zeri": ["hypercarry", "aoe_teamfight", "dash_mobility"],
    "Ziggs": ["artillery_poke", "turret_siege", "zone_control", "global_presence", "aoe_teamfight"],
    "Zilean": ["protect_enchanter", "zone_control", "aoe_teamfight"],
    "Zoe": ["artillery_poke", "pick_catch", "roam_skirmisher"],
    "Zyra": ["zone_control", "aoe_teamfight", "lane_bully", "pick_catch"],
}


def build_balanced_w_cnt() -> list[list[float]]:
    """
    Matriz 16x16 de counter táctico equilibrada:
    [0:AD, 1:AP, 2:TANK, 3:CC, 4:ENGAGE, 5:PEEL, 6:MOB, 7:BURST,
     8:ANTITANK, 9:BLIND, 10:POKE, 11:EARLY, 12:LATE, 13:HEAL, 14:SHIELD, 15:ANTIDASH]
    """
    m = [[0.0] * 16 for _ in range(16)]
    # Tank / Frontline resiste Burst y Poke ligero
    m[2][7] = 0.22
    # CC frena Movilidad y Curación sostenida (pesos moderados para no monopolizar)
    m[3][6] = 0.14
    m[3][13] = 0.14
    # Engage rompe Poke y Hypercarries inmóviles
    m[4][10] = 0.26
    m[4][12] = 0.16
    # Peel frena Engage y Burst (moderado)
    m[5][4] = 0.16
    m[5][7] = 0.18
    # Movilidad esquiva Poke y salta sobre composiciones sin CC
    m[6][10] = 0.24
    m[6][12] = 0.14
    # Burst castiga Poke, Hypercarries (Late) y Healers
    m[7][10] = 0.24
    m[7][12] = 0.22
    m[7][13] = 0.16
    # Anti-Tank derrite Tanques y Healers
    m[8][2] = 0.34
    m[8][13] = 0.14
    # Poke/Rango desgasta Peel/Disengage, Tanques lentos y bullies cuerpo a cuerpo
    m[10][5] = 0.22
    m[10][2] = 0.16
    m[10][11] = 0.12
    # Early castiga composiciones de Late Scaling
    m[11][12] = 0.26
    # Late Scaling castiga composiciones lentas (Tank / Peel) que no cierran rápido
    m[12][2] = 0.22
    m[12][5] = 0.18
    # Heal/Sustain anula Poke de desgaste
    m[13][10] = 0.26
    # Shield anula Burst de asesinos/magos
    m[14][7] = 0.26
    # Anti-Dash frena Movilidad (reducido de 0.50 a 0.24 para que solo brille vs alto mobility)
    m[15][6] = 0.24
    return m


def build_balanced_w_syn() -> list[list[float]]:
    """
    Matriz 16x16 de sinergia táctica equilibrada entre aliados.
    """
    m = [[0.0] * 16 for _ in range(16)]
    # Tank protege Late y Poke
    m[2][12] = 0.20
    m[2][10] = 0.16
    # CC combina con Burst y Engage
    m[3][4] = 0.16
    m[3][7] = 0.18
    # Engage combina con Burst, CC y Movilidad (follow-up)
    m[4][3] = 0.16
    m[4][7] = 0.22
    m[4][6] = 0.18
    # Peel protege Late y Poke
    m[5][10] = 0.16
    m[5][12] = 0.24
    # Movilidad sigue a Engage y combina con Early/Skirmish
    m[6][4] = 0.18
    m[6][11] = 0.18
    # Burst aprovecha CC y Engage
    m[7][3] = 0.18
    m[7][4] = 0.22
    # Poke combina con Poke (asedio) y Peel
    m[10][10] = 0.18
    m[10][5] = 0.16
    # Early combina con Early (snowball 2v2) y Movilidad
    m[11][11] = 0.20
    m[11][6] = 0.16
    # Late aprovecha Tank, Peel, Heal y Shield
    m[12][2] = 0.20
    m[12][5] = 0.22
    m[12][13] = 0.20
    m[12][14] = 0.20
    # Heal combina con Tank/Bruisers y Late
    m[13][2] = 0.20
    m[13][12] = 0.20
    # Shield combina con Late y Movilidad (proteger divers)
    m[14][12] = 0.20
    m[14][6] = 0.18
    return m


def main() -> None:
    champs_doc = json.loads(INDEX_PATH.read_text(encoding="utf-8"))
    champs = champs_doc["champions"]

    updated_arch = 0
    updated_range = 0
    updated_adash = 0
    updated_tags = 0

    for name, c in champs.items():
        if name in ARCHETYPE_FIXES and c.get("archetype") != ARCHETYPE_FIXES[name]:
            c["archetype"] = ARCHETYPE_FIXES[name]
            updated_arch += 1
        if name in RANGE_FIXES and c.get("range_type") != RANGE_FIXES[name]:
            c["range_type"] = RANGE_FIXES[name]
            updated_range += 1

        vec = c.get("vec", [0] * 16)
        if len(vec) == 16:
            # Corregir falsos ANTI_DASH_ZONE
            expected_adash = TRUE_ANTIDASH_CHAMPS.get(name, 0)
            if vec[15] != expected_adash:
                vec[15] = expected_adash
                updated_adash += 1
            # Corrección puntual: Garen solo tiene silencio, no hard CC=3
            if name == "Garen" and vec[3] >= 3:
                vec[3] = 1
            c["vec"] = vec

        # Fusionar etiquetas tácticas existentes (sin perder las válidas) con las nuevas
        existing_tags = set(c.get("tags", []))
        if name not in TRUE_ANTIDASH_CHAMPS:
            existing_tags.discard("anti_dash_zone")
            existing_tags.discard("anti_dash")
        new_tags = set(TACTICAL_TAGS.get(name, []))
        merged_tags = sorted(existing_tags | new_tags)
        if merged_tags != c.get("tags", []):
            c["tags"] = merged_tags
            updated_tags += 1

        abilities = c.setdefault("abilities", {})
        abilities["key_mechanics"] = merged_tags

    INDEX_PATH.write_text(json.dumps(champs_doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    syn_doc = json.loads(SYN_PATH.read_text(encoding="utf-8"))
    syn_doc["w_cnt"] = build_balanced_w_cnt()
    syn_doc["w_syn"] = build_balanced_w_syn()
    SYN_PATH.write_text(json.dumps(syn_doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    empty_tags = [k for k, v in champs.items() if not v.get("tags")]
    print(f"[OK] Enriquecidos {len(champs)} campeones:")
    print(f"     - Arquetipos corregidos: {updated_arch}")
    print(f"     - Range types corregidos: {updated_range}")
    print(f"     - ANTI_DASH_ZONE normalizados: {updated_adash}")
    print(f"     - Tags actualizados: {updated_tags} | Sin tags: {len(empty_tags)}")
    print(f"[OK] Matrices w_cnt y w_syn equilibradas en {SYN_PATH}")


if __name__ == "__main__":
    main()
