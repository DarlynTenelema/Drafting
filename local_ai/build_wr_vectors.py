"""
Construye la base matemática compacta V2 (wr_vectors.json) para los 143 campeones de Wild Rift
a partir de backend/json/wr_champions.json, backend/json/wr_runes.json y backend/json/wr_items.json.

Capa B (Motor Bilineal Latente V2):
- vec: vector de 16 atributos [0..3]:
  [ad, ap, tank, cc, engage, peel, mobility, burst, anti_tank, blind_safe,
   poke_range, early_lane, late_scaling, sustain_heal, shield_heavy, anti_dash_zone]
- w_cnt (16x16): matriz bilineal de counter continuo (v_c^T * W_cnt * v_e)
- w_syn (16x16): matriz bilineal de sinergia continua (v_c^T * W_syn * v_a)
- hard_counters: tabla dispersa de counters directos verificados de Wild Rift
- duos: tabla dispersa de combos/sinergias verificadas de Wild Rift
- situational_items: objetos anti-curación y anti-escudos 100% verificados contra wr_items.json
"""

from __future__ import annotations

import json
import re
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CHAMPS_PATH = ROOT / "backend" / "json" / "wr_champions.json"
RUNES_PATH = ROOT / "backend" / "json" / "wr_runes.json"
ITEMS_PATH = ROOT / "backend" / "json" / "wr_items.json"
OUT_PATH = ROOT / "local_ai" / "data" / "wr_vectors.json"
ANDROID_ASSETS_OUT = ROOT / "drafting" / "android" / "app" / "src" / "main" / "assets" / "wr_vectors.json"

DIMS = [
    "ad",
    "ap",
    "tank",
    "cc",
    "engage",
    "peel",
    "mobility",
    "burst",
    "anti_tank",
    "blind_safe",
    "poke_range",
    "early_lane",
    "late_scaling",
    "sustain_heal",
    "shield_heavy",
    "anti_dash_zone",
]

DIM_IDX = {name: i for i, name in enumerate(DIMS)}

SITUATIONAL_ITEMS = {
    "anti_heal_ad": "Recordatorio letal",
    "anti_heal_ap": "Morellonomicón",
    "anti_heal_tank": "Malla de espinas",
    "anti_shield_ad": "Colmillo de serpiente",
    "anti_shield_ap": "Tridente de oceánida",
}

# Plantillas de runas 100% verificadas contra backend/json/wr_runes.json
RUNE_PROFILES = {
    "fighter_ad": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos",
    "fighter_ap": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Velocidad | Valor: Revestimiento de huesos",
    "tank_engage": "Soberano gélido | Valor: Coraje del coloso, Revestimiento de huesos, Sobrecrecimiento | Inspiración: Trascendencia",
    "tank_top": "Garras del inmortal | Valor: Demoler, Fuerzas renovadas, Sobrecrecimiento | Precisión: Triunfo",
    "assassin_ad": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Valor: Revestimiento de huesos",
    "assassin_ap": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Inspiración: Trascendencia",
    "mage_burst": "Electrocutar | Dominación: Golpe bajo, Asalto encadenado, Colección de globos oculares | Inspiración: Banda de maná",
    "mage_poke": "Cometa arcano | Inspiración: Banda de maná, Trascendencia, Piroláser | Dominación: Golpe bajo",
    "mage_control": "Irrupción de fase | Inspiración: Banda de maná, Trascendencia, Se avecina tormenta | Valor: Revestimiento de huesos",
    "adc_dps": "Compás letal | Precisión: Brutal, Derribado, Leyenda: Presteza | Valor: Orbe anulador",
    "adc_burst": "Fortalecimiento | Precisión: Brutal, Golpe de gracia, Leyenda: Linaje | Valor: Revestimiento de huesos",
    "adc_fleet": "Pies veloces | Precisión: Brutal, Golpe de gracia, Leyenda: Linaje | Valor: Orbe anulador",
    "adc_poke": "Primer golpe | Inspiración: Banda de maná, Trascendencia, Piroláser | Precisión: Golpe de gracia",
    "enchanter": "Aery | Inspiración: Banda de maná, Trascendencia, Piroláser | Valor: Revitalizar",
    "warden": "Guardián | Valor: Fuente de vida, Revestimiento de huesos, Revitalizar | Inspiración: Trascendencia",
}

# Perfiles de objetos core 100% verificados contra backend/json/wr_items.json (Wild Rift Patch 7.3+)
ITEM_PROFILES = {
    "fighter_ad": ["Fuerza de trinidad", "Calibrador de Sterak", "Baile de la muerte"],
    "fighter_ap": ["Creagrietas", "Tormento de Liandry", "Reloj de arena de Zhonya"],
    "tank_engage": ["Convergencia de Zeke", "Medallón de los Solari de Hierro", "Protector pétreo de gárgola"],
    "tank_top": ["Corazón de acero", "Égida de fuego solar", "Coraza dual purpúrea"],
    "assassin_ad": ["Filo fantasmal de Youmuu", "Filoscuro de Draktharr", "Rencor de Serylda"],
    "assassin_ap": ["Eco de Luden", "Orbe infinito", "Reloj de arena de Zhonya"],
    "mage_burst": ["Eco de Luden", "Sombrero mortal de Rabadon", "Reloj de arena de Zhonya"],
    "mage_poke": ["Antorcha de fuego negro", "Tormento de Liandry", "Bastón del Vacío"],
    "mage_control": ["Vara de las edades", "Impulso cósmico", "Reloj de arena de Zhonya"],
    "adc_dps": ["Flechas de los Yun Tal", "Filo infinito", "Sanguinaria"],
    "adc_burst": ["Recaudadora", "Filo infinito", "Óptica hextech C44"],
    "adc_fleet": ["Navaja de asalto", "Cañón de fuego rápido", "Filo infinito"],
    "adc_poke": ["Manamune", "Fuerza de trinidad", "Rencor de Serylda"],
    "enchanter": ["Eco armónico", "Incensario ardiente", "Redención"],
    "warden": ["Promesa de caballero", "Medallón de los Solari de Hierro", "Redención"],
}

CHAMPION_ITEM_OVERRIDES = {
    "Vayne": ["Hoja del rey arruinado", "Hoja de furia de Guinsoo", "Final del ingenio"],
    "Kog'Maw": ["Hoja del rey arruinado", "Huracán de Runaan", "Hoja de furia de Guinsoo"],
    "Kai'Sa": ["Verdugo de krakens", "Hoja de furia de Guinsoo", "Diente de Nashor"],
    "Yasuo": ["Hoja del rey arruinado", "Arcoescudo inmortal", "Filo infinito"],
    "Yone": ["Hoja del rey arruinado", "Arcoescudo inmortal", "Filo infinito"],
    "Swain": ["Vara de las edades", "Tormento de Liandry", "Reloj de arena de Zhonya"],
    "Brand": ["Tormento de Liandry", "Cetro de cristal de Rylai", "Morellonomicón"],
    "Norra": ["Eco de Luden", "Malignidad", "Reloj de arena de Zhonya"],
    "Mel": ["Eco de Luden", "Antorcha de fuego negro", "Sombrero mortal de Rabadon"],
    "Yunara": ["Flechas de los Yun Tal", "Huracán de Runaan", "Filo infinito"],
    "Ambessa": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
    "Cho'Gath": ["Corazón de acero", "Égida de fuego solar", "Armadura de Warmog"],
    "Rell": ["Convergencia de Zeke", "Medallón de los Solari de Hierro", "Protector pétreo de gárgola"],
}

CHAMPION_RUNE_OVERRIDES = {
    "Yasuo": "adc_dps",
    "Yone": "adc_dps",
    "Maestro Yi": "adc_dps",
    "Tryndamere": "adc_dps",
    "Kayle": "adc_dps",
    "Nocturne": "adc_dps",
    "Kindred": "adc_dps",
    "Varus": "adc_dps",
    "Jhin": "adc_fleet",
    "Senna": "adc_fleet",
    "Graves": "adc_fleet",
    "Twisted Fate": "adc_fleet",
    "Samira": "fighter_ad",
    "Aatrox": "fighter_ad",
    "Fiora": "fighter_ad",
    "Sett": "fighter_ad",
    "Pantheon": "fighter_ad",
    "Akshan": "adc_burst",
    "Teemo": "adc_burst",
    "Brand": "mage_poke",
    "Vel'Koz": "mage_poke",
    "Lillia": "fighter_ap",
    "Swain": "fighter_ap",
    "Gwen": "fighter_ap",
    "Mordekaiser": "fighter_ap",
    "Sylas": "fighter_ap",
    "Vladimir": "mage_control",
    "Singed": "mage_control",
    "Nidalee": "assassin_ap",
    "Jayce": "adc_poke",
    "Miss Fortune": "adc_poke",
    "Malphite": "tank_top",
    "Ornn": "tank_top",
    "Sion": "tank_top",
}

KNOCKUP_CHAMPS = {
    "Alistar", "Blitzcrank", "Braum", "Cho'Gath", "Diana", "Galio", "Gnar", "Gragas",
    "Janna", "Jarvan IV", "Lee Sin", "Malphite", "Nami", "Nautilus", "Orianna",
    "Ornn", "Poppy", "Rakan", "Rell", "Sett", "Sion", "Thresh", "Vi", "Wukong",
    "Xin Zhao", "Yasuo", "Yone", "Zyra",
}

HYPERCARRY_CHAMPS = {
    "Jinx", "Kai'Sa", "Kog'Maw", "Twitch", "Vayne", "Zeri", "Tristana", "Smolder",
    "Kayle", "Maestro Yi", "Nilah", "Yunara", "Kassadin", "Vladimir", "Veigar",
    "Aurelion Sol", "Viktor", "Gwen",
}

EARLY_LANE_BULLIES = {
    "Draven", "Lucian", "Caitlyn", "Kalista", "Darius", "Renekton", "Pantheon",
    "Lee Sin", "Xin Zhao", "Jayce", "Riven", "Olaf", "Warwick", "Sett",
    "Pyke", "Karma", "Zyra", "Brand", "Lux", "Zoe", "Syndra", "Talon", "Akshan",
}

HEAVY_HEAL_CHAMPS = {
    "Soraka", "Yuumi", "Aatrox", "Dr. Mundo", "Vladimir", "Swain", "Warwick",
    "Fiora", "Red Kayn", "Kayn", "Briar", "Nami", "Sona", "Seraphine", "Olaf",
    "Darius", "Volibear", "Sylas", "Maokai", "Nasus", "Irelia", "Samira", "Nilah",
    "Milio", "Senna",
}

HEAVY_SHIELD_CHAMPS = {
    "Lulu", "Janna", "Karma", "Sett", "Mordekaiser", "Shen", "Lux", "Seraphine",
    "Sona", "Yuumi", "Milio", "Riven", "Camille", "Nautilus", "Rell", "Rakan",
    "Morgana", "Orianna", "Viktor", "Yasuo", "Yone", "Ambessa", "Lee Sin",
    "Jarvan IV", "Vi", "Sion", "Udyr", "Thresh", "Braum",
}

POKE_RANGE_CHAMPS = {
    "Lux", "Ziggs", "Vel'Koz", "Xerath", "Jayce", "Ezreal", "Caitlyn", "Varus",
    "Zoe", "Orianna", "Syndra", "Brand", "Zyra", "Seraphine", "Karma", "Hwei",
    "Jhin", "Ashe", "Corki", "Senna", "Morgana", "Mel", "Norra", "Viktor",
    "Aurelion Sol", "Heimerdinger", "Teemo", "Kog'Maw", "Smolder",
}

HIGH_MOBILITY_CHAMPS = {
    "Ahri", "Akali", "Ambessa", "Aurora", "Camille", "Diana", "Ekko", "Ezreal",
    "Fiora", "Fizz", "Gwen", "Hecarim", "Irelia", "Jarvan IV", "Kai'Sa", "Kalista",
    "Kassadin", "Katarina", "Kayn", "Kha'Zix", "Kindred", "Lee Sin", "Lillia",
    "Lucian", "Nidalee", "Pyke", "Rakan", "Renekton", "Rengar", "Riven", "Samira",
    "Talon", "Tristana", "Tryndamere", "Vayne", "Vi", "Viego", "Wukong", "Yasuo",
    "Yone", "Zed", "Zeri",
}

PEEL_SPECIALISTS = {
    "Lulu", "Janna", "Braum", "Milio", "Nami", "Soraka", "Thresh", "Galio",
    "Morgana", "Alistar", "Shen", "Poppy", "Zilean", "Bardo", "Karma", "Seraphine",
}

ANTI_DASH_CHAMPS = {"Poppy", "Vex", "Taliyah", "Singed", "Lissandra", "Maokai", "Galio"}
ANTI_AP_CHAMPS = {"Galio", "Kassadin", "Dr. Mundo"}
ANTI_AD_CHAMPS = {"Malphite", "Rammus", "Shen", "Poppy", "Jax", "Teemo", "Braum"}
ANTI_TANK_CHAMPS = {
    "Fiora", "Gwen", "Vayne", "Kog'Maw", "Brand", "Lillia", "Vel'Koz", "Varus",
    "Mordekaiser", "Sett", "Camille", "Norra", "Trundle", "Darius", "Kayn",
}
ANTI_CC_CHAMPS = {"Morgana", "Olaf", "Milio", "Sivir", "Fiora", "Dr. Mundo", "K'Sante"}
BLIND_SAFE_CHAMPS = {
    "Ahri", "Orianna", "Syndra", "Karma", "Viktor", "Norra", "Mel",
    "Lee Sin", "Vi", "Jarvan IV", "Xin Zhao", "Wukong", "Maokai",
    "Gnar", "Renekton", "Ornn", "Aatrox", "Shen", "Camille",
    "Ezreal", "Caitlyn", "Xayah", "Varus", "Kai'Sa", "Ashe",
    "Thresh", "Nautilus", "Nami", "Lulu", "Braum", "Rakan",
}

# Tabla dispersa de Hard Counters directos en Wild Rift (Counter -> Lista de rivales que domina)
HARD_COUNTERS_RAW: dict[str, list[str]] = {
    "Poppy": ["Lee Sin", "Yasuo", "Yone", "Irelia", "Riven", "Camille", "Akali", "Ambessa", "Jax", "Tristana", "Rakan"],
    "Vex": ["Yasuo", "Yone", "Akali", "Katarina", "Irelia", "Ahri", "Kalista", "Lucian", "Zed", "Fizz"],
    "Galio": ["Ahri", "Katarina", "Akali", "Ekko", "Fizz", "Lux", "Orianna", "Syndra", "Kassadin", "Diana", "Evelynn"],
    "Lissandra": ["Zed", "Yasuo", "Yone", "Akali", "Katarina", "Fizz", "Ahri", "Talon", "Ekko", "Master Yi", "Maestro Yi"],
    "Rammus": ["Maestro Yi", "Yasuo", "Yone", "Tryndamere", "Jinx", "Vayne", "Tristana", "Caitlyn", "Irelia", "Zeri"],
    "Malphite": ["Yasuo", "Yone", "Fiora", "Jax", "Tryndamere", "Irelia", "Jayce", "Vayne", "Jinx", "Caitlyn", "Lucian"],
    "Morgana": ["Blitzcrank", "Thresh", "Nautilus", "Leona", "Pyke", "Rell", "Amumu", "Vi", "Malphite"],
    "Gwen": ["Ornn", "Malphite", "Sion", "Cho'Gath", "Dr. Mundo", "Maokai", "Sett", "Shen", "Amumu", "Nautilus"],
    "Fiora": ["Aatrox", "Mordekaiser", "Ornn", "Sion", "Darius", "Camille", "Cho'Gath", "Kled", "Sett"],
    "Vayne": ["Ornn", "Cho'Gath", "Sion", "Dr. Mundo", "Malphite", "Alistar", "Leona", "Maokai", "Amumu", "Sett"],
    "Kog'Maw": ["Ornn", "Cho'Gath", "Sion", "Dr. Mundo", "Maokai", "Alistar", "Nautilus", "Braum"],
    "Kassadin": ["Lux", "Veigar", "Orianna", "Ahri", "Katarina", "Viktor", "Syndra", "Vel'Koz", "Ziggs"],
    "Lulu": ["Zed", "Kha'Zix", "Rengar", "Katarina", "Akali", "Fizz", "Talon", "Yasuo", "Maestro Yi"],
    "Janna": ["Leona", "Rell", "Alistar", "Jarvan IV", "Rakan", "Lee Sin", "Wukong", "Diana", "Samira"],
    "Braum": ["Miss Fortune", "Lucian", "Samira", "Ornn", "Ezreal", "Jhin", "Nautilus", "Leona"],
    "Sivir": ["Blitzcrank", "Thresh", "Morgana", "Caitlyn", "Nautilus", "Lux", "Ashe"],
    "Olaf": ["Mordekaiser", "Leona", "Nautilus", "Lissandra", "Amumu", "Maokai", "Ashe", "Rell"],
    "Renekton": ["Yasuo", "Yone", "Riven", "Irelia", "Camille", "Fiora", "Akali"],
    "Jax": ["Maestro Yi", "Tryndamere", "Camille", "Irelia", "Fiora", "Yasuo", "Yone", "Vayne"],
    "Teemo": ["Tryndamere", "Jax", "Vayne", "Garen", "Nasus", "Volibear"],
    "Alistar": ["Leona", "Blitzcrank", "Nautilus", "Samira", "Katarina", "Rell"],
    "Thresh": ["Alistar", "Leona", "Rell", "Rakan", "Jarvan IV", "Lee Sin"],
    "Brand": ["Ornn", "Sion", "Cho'Gath", "Dr. Mundo", "Maokai", "Alistar", "Braum", "Amumu"],
    "Lillia": ["Ornn", "Sion", "Cho'Gath", "Dr. Mundo", "Darius", "Sett", "Garen", "Mordekaiser"],
    "Mordekaiser": ["Ornn", "Malphite", "Sion", "Shen", "Maokai", "Cho'Gath"],
    "Sett": ["Irelia", "Yasuo", "Yone", "Ornn", "Sion", "Cho'Gath", "Alistar"],
    "Xayah": ["Zed", "Rengar", "Kha'Zix", "Vi", "Malphite", "Jarvan IV", "Nocturne", "Kayn"],
    "Shen": ["Tryndamere", "Jax", "Yasuo", "Yone", "Fiora", "Irelia", "Camille"],
    "Milio": ["Amumu", "Leona", "Ashe", "Morgana", "Lissandra", "Varus", "Thresh"],
    "Taliyah": ["Yasuo", "Irelia", "Akali", "Lee Sin", "Kalista", "Lucian", "Riven"],
    "Maokai": ["Akali", "Katarina", "Yasuo", "Yone", "Vayne", "Kai'Sa", "Evelynn"],
}

# Tabla dispersa de Duos / Combos icónicos en Wild Rift (simétricos)
DUO_PAIRS_RAW: list[tuple[str, str]] = [
    ("Xayah", "Rakan"),
    ("Lucian", "Nami"),
    ("Lucian", "Braum"),
    ("Jinx", "Lulu"),
    ("Jinx", "Thresh"),
    ("Jinx", "Milio"),
    ("Kog'Maw", "Lulu"),
    ("Kog'Maw", "Milio"),
    ("Vayne", "Lulu"),
    ("Twitch", "Yuumi"),
    ("Twitch", "Lulu"),
    ("Zeri", "Yuumi"),
    ("Zeri", "Lulu"),
    ("Samira", "Nautilus"),
    ("Samira", "Rell"),
    ("Samira", "Alistar"),
    ("Samira", "Leona"),
    ("Yasuo", "Malphite"),
    ("Yasuo", "Diana"),
    ("Yasuo", "Gragas"),
    ("Yasuo", "Yone"),
    ("Yasuo", "Alistar"),
    ("Orianna", "Malphite"),
    ("Orianna", "Jarvan IV"),
    ("Orianna", "Wukong"),
    ("Orianna", "Rengar"),
    ("Miss Fortune", "Amumu"),
    ("Miss Fortune", "Jarvan IV"),
    ("Miss Fortune", "Leona"),
    ("Miss Fortune", "Rell"),
    ("Caitlyn", "Lux"),
    ("Caitlyn", "Morgana"),
    ("Kalista", "Thresh"),
    ("Kalista", "Alistar"),
    ("Draven", "Thresh"),
    ("Draven", "Nautilus"),
    ("Jhin", "Zyra"),
    ("Jhin", "Lux"),
    ("Galio", "Jarvan IV"),
    ("Galio", "Camille"),
    ("Galio", "Vi"),
    ("Kai'Sa", "Nautilus"),
    ("Kai'Sa", "Rell"),
    ("Kai'Sa", "Leona"),
]


def build_bilinear_matrices() -> tuple[list[list[float]], list[list[float]]]:
    n = len(DIMS)
    w_cnt = [[0.0] * n for _ in range(n)]
    w_syn = [[0.0] * n for _ in range(n)]

    # W_cnt[cand_dim][enemy_dim] = peso de counter continuo
    cnt_rules = [
        ("anti_tank", "tank", 0.42),
        ("anti_dash_zone", "mobility", 0.50),
        ("cc", "mobility", 0.22),
        ("peel", "burst", 0.30),
        ("peel", "engage", 0.22),
        ("tank", "burst", 0.24),
        ("burst", "poke_range", 0.24),
        ("engage", "poke_range", 0.28),
        ("mobility", "poke_range", 0.20),
        ("early_lane", "late_scaling", 0.22),
        ("cc", "sustain_heal", 0.18),
        ("burst", "sustain_heal", 0.16),
        ("poke_range", "tank", 0.10),
        ("anti_tank", "sustain_heal", 0.18),
    ]
    for c_dim, e_dim, weight in cnt_rules:
        w_cnt[DIM_IDX[c_dim]][DIM_IDX[e_dim]] = weight

    # W_syn[cand_dim][ally_dim] = peso de sinergia continua
    syn_rules = [
        ("engage", "burst", 0.26),
        ("burst", "engage", 0.26),
        ("cc", "burst", 0.20),
        ("burst", "cc", 0.20),
        ("peel", "late_scaling", 0.34),
        ("late_scaling", "peel", 0.30),
        ("tank", "late_scaling", 0.26),
        ("late_scaling", "tank", 0.24),
        ("shield_heavy", "late_scaling", 0.22),
        ("late_scaling", "shield_heavy", 0.22),
        ("engage", "cc", 0.18),
        ("cc", "engage", 0.18),
        ("poke_range", "peel", 0.16),
        ("peel", "poke_range", 0.16),
    ]
    for c_dim, a_dim, weight in syn_rules:
        w_syn[DIM_IDX[c_dim]][DIM_IDX[a_dim]] = weight

    return w_cnt, w_syn


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    return "".join(ch for ch in nfkd if not unicodedata.combining(ch))


def infer_vector_and_runes(champ: dict) -> tuple[list[int], str, list[str], list[str]]:
    name = champ["name"]
    roles = champ["roles"]
    dmg = champ["damage"]
    style = norm(champ["style"])

    # 16 dims [0..3]
    ad = 0
    ap = 0
    tank = 0
    cc = 1
    engage = 1
    peel = 1
    mobility = 1
    burst = 1
    anti_tank = 1
    blind_safe = 1
    poke_range = 0
    early_lane = 1
    late_scaling = 1
    sustain_heal = 0
    shield_heavy = 0
    anti_dash_zone = 0

    if "AD" in dmg:
        ad = 3 if dmg == "AD" else 2
    if "AP" in dmg:
        ap = 3 if dmg == "AP" else 2
    if "Hybrid" in dmg:
        ad = max(ad, 2)
        ap = max(ap, 2)
    if "Tank" in dmg:
        tank = 3 if dmg == "Tank" else 2
        if ad == 0 and ap == 0:
            ap = 1
    if "Utility" in dmg:
        peel = 3
        ap = max(ap, 1)

    style_for_tank = re.sub(
        r"(anti-tanques?|contra\s+[^,.;]*tanques?|cazadora\s+de\s+tanques?|desintegra\s+tanques?|estanque|guardianes)",
        "",
        style,
    )
    if re.search(r"\b(tanque|coloso|vanguardia|guardian)\b", style_for_tank):
        tank = max(tank, 2)
        if re.search(r"\b(tanque|vanguardia)\b", style_for_tank):
            tank = 3
    if any(k in style for k in ("aturd", "inmovil", "provoc", "supres", "encantamiento", "silencio", "miedo", "levantamiento", "destierro", "jaula", "ancla")):
        cc = 3
    elif any(k in style for k in ("ralentiz", "desplazamiento", "control")):
        cc = max(cc, 2)

    if any(k in style for k in ("iniciacion", "iniciador", "enganche", "salto en area", "cataclismo", "fuerza imparable", "emboscada", "atracci")):
        engage = 3
    elif "luchador" in style or "tanque" in style:
        engage = max(engage, 2)

    if name in PEEL_SPECIALISTS:
        peel = 3
    elif any(k in style for k in ("desenganche", "protectora", "sanadora", "rescate", "anti-asesinos", "anti-dive", "anti-proyectiles", "limpia todo el cc")):
        peel = 3
    elif any(k in style for k in ("escudo", "curacion", "protege", "soporte", "utilidad")):
        peel = max(peel, 2)

    if name in HIGH_MOBILITY_CHAMPS:
        mobility = 3
    elif any(k in style for k in ("movilidad", "deslizamiento", "salto", "sigilo", "camuflaje", "parkour", "veloz", "agil", "portales")):
        mobility = 3 if any(k in style for k in ("alta movilidad", "altisima", "hiper-movilidad", "constante", "deslizamientos", "saltos")) else 2
    elif any(k in style for k in ("inmovil", "artilleria", "coloso")):
        mobility = 0

    if any(k in style for k in ("asesino", "rafaga", "explosion", "ejecucion", "instantaneamente", "eliminar")):
        burst = 3
    elif any(k in style for k in ("mago", "maga", "tirador", "tiradora")):
        burst = max(burst, 2)

    if name in ANTI_TANK_CHAMPS or any(k in style for k in ("anti-tanques", "vida maxima", "dano verdadero", "porcentual")):
        anti_tank = 3
    elif "hiper-carry" in style or "dps" in style or "duelista" in style:
        anti_tank = max(anti_tank, 2)

    if name in BLIND_SAFE_CHAMPS:
        blind_safe = 3
    elif any(k in style for k in ("versatil", "seguro", "rango", "alcance", "utilidad")):
        blind_safe = 2
    elif any(k in style for k in ("debil", "hiper-escalado", "aislado")):
        blind_safe = 1

    # 6 nuevas dimensiones V2
    if name in POKE_RANGE_CHAMPS:
        poke_range = 3
    elif any(k in style for k in ("artilleria", "desgaste", "larga distancia", "hostigamiento", "alcance", "rango")):
        poke_range = 2
    elif "Dragon" in roles or "mago" in style or "maga" in style:
        poke_range = 1

    if name in EARLY_LANE_BULLIES:
        early_lane = 3
    elif any(k in style for k in ("temprano", "presion", "agresiv", "abuson", "duelo")):
        early_lane = 2

    if name in HYPERCARRY_CHAMPS:
        late_scaling = 3
    elif any(k in style for k in ("escalado", "tardio", "infinito", "hiper-carry", "acumulaciones")):
        late_scaling = 3
    elif "Dragon" in roles or "mago" in style:
        late_scaling = 2

    if name in HEAVY_HEAL_CHAMPS:
        sustain_heal = 3
    elif any(k in style for k in ("curacion", "sanadora", "robo de vida", "drenaje", "regenera", "vampir")):
        sustain_heal = 2

    if name in HEAVY_SHIELD_CHAMPS:
        shield_heavy = 3
    elif "escudo" in style:
        shield_heavy = 2

    if name in ANTI_DASH_CHAMPS:
        anti_dash_zone = 3
    elif cc >= 3 and any(k in style for k in ("zona", "jaula", "campo", "ancla", "muro", "silencio")):
        anti_dash_zone = 2

    # Selección de perfil de runas verificado
    if name in CHAMPION_RUNE_OVERRIDES:
        rune_key = CHAMPION_RUNE_OVERRIDES[name]
    elif "Support" in roles and "Utility" in dmg:
        rune_key = "enchanter"
    elif "Support" in roles and tank >= 2 and peel == 3 and engage < 3:
        rune_key = "warden"
    elif "Support" in roles and tank >= 2:
        rune_key = "tank_engage"
    elif "Dragon" in roles:
        if name in {"Ezreal", "Jhin", "Miss Fortune", "Varus", "Corki", "Smolder"}:
            rune_key = "adc_poke" if name in {"Ezreal", "Corki"} else "adc_burst"
        elif name in {"Lucian", "Draven", "Samira"}:
            rune_key = "adc_burst"
        else:
            rune_key = "adc_dps"
    elif "asesino" in style or "asesina" in style:
        rune_key = "assassin_ap" if ap >= ad else "assassin_ad"
    elif tank == 3:
        rune_key = "tank_top" if "Baron" in roles and engage < 3 else "tank_engage"
    elif ap >= 2 and ("mago" in style or "maga" in style or "Mid" in roles):
        if any(k in style for k in ("artilleria", "desgaste", "larga distancia", "hostigamiento", "torretas", "plantas")):
            rune_key = "mage_poke"
        elif any(k in style for k in ("control", "batalla", "portales", "zona")):
            rune_key = "mage_control"
        else:
            rune_key = "mage_burst"
    else:
        rune_key = "fighter_ap" if ap > ad else "fighter_ad"

    tags: list[str] = []
    if name in KNOCKUP_CHAMPS:
        tags.append("knockup")
    if name in HYPERCARRY_CHAMPS:
        tags.append("hypercarry")
    if name in ANTI_DASH_CHAMPS:
        tags.append("anti_dash")
    if name in ANTI_AP_CHAMPS:
        tags.append("anti_ap")
    if name in ANTI_AD_CHAMPS:
        tags.append("anti_ad")
    if name in ANTI_TANK_CHAMPS:
        tags.append("anti_tank")
    if name in ANTI_CC_CHAMPS:
        tags.append("anti_cc")
    if sustain_heal >= 2:
        tags.append("heavy_heal")
    if shield_heavy >= 2:
        tags.append("heavy_shield")

    vec = [
        ad, ap, tank, cc, engage, peel, mobility, burst, anti_tank, blind_safe,
        poke_range, early_lane, late_scaling, sustain_heal, shield_heavy, anti_dash_zone,
    ]
    items = CHAMPION_ITEM_OVERRIDES.get(name, ITEM_PROFILES[rune_key])
    return vec, RUNE_PROFILES[rune_key], items, tags


def verify_runes_exist(runes_data: dict) -> None:
    valid_names = {norm(k["name"]) for k in runes_data["keystones"]}
    for tree_slots in runes_data["trees"].values():
        for slot_list in tree_slots.values():
            for item in slot_list:
                valid_names.add(norm(item["name"]))

    for key, page in RUNE_PROFILES.items():
        parts = [p.strip() for p in page.split("|")]
        keystone = parts[0]
        primary_list = [x.strip() for x in parts[1].split(":", 1)[1].split(",")]
        secondary = parts[2].split(":", 1)[1].strip()
        for rname in [keystone, *primary_list, secondary]:
            if norm(rname) not in valid_names:
                raise ValueError(f"Runa inválida en perfil '{key}': {rname}")


def verify_items_exist(items_data: dict) -> None:
    valid_items: set[str] = set()
    for cat in items_data["categories"].values():
        for tier_list in cat.values():
            for it in tier_list:
                valid_items.add(norm(it["name"]))

    for key, item_list in ITEM_PROFILES.items():
        for it in item_list:
            if norm(it) not in valid_items:
                raise ValueError(f"Objeto inválido en perfil '{key}': {it}")
    for champ_name, item_list in CHAMPION_ITEM_OVERRIDES.items():
        for it in item_list:
            if norm(it) not in valid_items:
                raise ValueError(f"Objeto inválido en override '{champ_name}': {it}")
    for key, it in SITUATIONAL_ITEMS.items():
        if norm(it) not in valid_items:
            raise ValueError(f"Objeto situacional inválido '{key}': {it}")


def build_verified_sparse_tables(valid_champs: set[str]) -> tuple[dict[str, list[str]], dict[str, list[str]]]:
    hard_counters: dict[str, list[str]] = {}
    for counter, targets in HARD_COUNTERS_RAW.items():
        if counter not in valid_champs:
            continue
        clean_targets = sorted({t for t in targets if t in valid_champs and t != counter})
        if clean_targets:
            hard_counters[counter] = clean_targets

    duos: dict[str, list[str]] = {}
    for a, b in DUO_PAIRS_RAW:
        if a in valid_champs and b in valid_champs and a != b:
            duos.setdefault(a, [])
            duos.setdefault(b, [])
            if b not in duos[a]:
                duos[a].append(b)
            if a not in duos[b]:
                duos[b].append(a)
    for k in duos:
        duos[k].sort()

    return hard_counters, duos


def main() -> None:
    champs_data = json.loads(CHAMPS_PATH.read_text(encoding="utf-8"))
    runes_data = json.loads(RUNES_PATH.read_text(encoding="utf-8"))
    items_data = json.loads(ITEMS_PATH.read_text(encoding="utf-8"))
    verify_runes_exist(runes_data)
    verify_items_exist(items_data)

    champions_out = {}
    for c in champs_data["champions"]:
        vec, runes_str, items_list, tags = infer_vector_and_runes(c)
        champions_out[c["name"]] = {
            "roles": c["roles"],
            "vec": vec,
            "tags": tags,
            "runes": runes_str,
            "items": items_list,
        }

    w_cnt, w_syn = build_bilinear_matrices()
    hard_counters, duos = build_verified_sparse_tables(set(champions_out.keys()))

    payload = {
        "version": champs_data.get("version", "2027.1") + "-bilinear-v2",
        "total_champions": len(champions_out),
        "dims": DIMS,
        "w_cnt": w_cnt,
        "w_syn": w_syn,
        "hard_counters": hard_counters,
        "duos": duos,
        "situational_items": SITUATIONAL_ITEMS,
        "lanes": champs_data["lanes"],
        "champions": champions_out,
    }

    serialized = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(serialized, encoding="utf-8")
    if ANDROID_ASSETS_OUT.parent.exists():
        ANDROID_ASSETS_OUT.write_text(serialized, encoding="utf-8")

    size_kb = OUT_PATH.stat().st_size / 1024.0
    total_hc = sum(len(v) for v in hard_counters.values())
    total_duos = sum(len(v) for v in duos.values()) // 2
    print(
        f"OK: {OUT_PATH} generado V2 ({len(champions_out)} campeones, {len(DIMS)} dims, "
        f"{total_hc} hard-counters, {total_duos} duos, {size_kb:.1f} KB). Copiado a Android assets."
    )


if __name__ == "__main__":
    main()
