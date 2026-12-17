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
FLUTTER_ASSETS_OUT = ROOT / "drafting" / "assets" / "data" / "wr_vectors.json"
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
    "fighter_ad_valor": "Conquistador | Valor: Fuerzas renovadas, Revestimiento de huesos, Sobrecrecimiento | Precisión: Triunfo",
    "fighter_ad_dom": "Conquistador | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Valor: Revestimiento de huesos",
    "fighter_ad_haste": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Velocidad | Valor: Revestimiento de huesos",
    "fighter_ad_grasp": "Garras del inmortal | Valor: Demoler, Revestimiento de huesos, Sobrecrecimiento | Precisión: Triunfo",
    "fighter_ap": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Velocidad | Valor: Revestimiento de huesos",
    "tank_engage": "Soberano gélido | Valor: Coraje del coloso, Revestimiento de huesos, Sobrecrecimiento | Inspiración: Trascendencia",
    "tank_top": "Garras del inmortal | Valor: Demoler, Fuerzas renovadas, Sobrecrecimiento | Precisión: Triunfo",
    "assassin_ad": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Valor: Revestimiento de huesos",
    "assassin_ad_fs": "Primer golpe | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Inspiración: Trascendencia",
    "assassin_ap": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Inspiración: Trascendencia",
    "assassin_ap_nomana": "Electrocutar | Dominación: Impacto repentino, Tirano, Colección de globos oculares | Valor: Revestimiento de huesos",
    "assassin_ap_conq": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Velocidad | Valor: Revestimiento de huesos",
    "mage_burst": "Electrocutar | Dominación: Golpe bajo, Asalto encadenado, Colección de globos oculares | Inspiración: Banda de maná",
    "mage_burst_nomana": "Electrocutar | Dominación: Golpe bajo, Asalto encadenado, Colección de globos oculares | Valor: Revestimiento de huesos",
    "mage_poke": "Cometa arcano | Inspiración: Banda de maná, Trascendencia, Piroláser | Dominación: Golpe bajo",
    "mage_poke_nomana": "Cometa arcano | Inspiración: Trascendencia, Celeridad, Piroláser | Valor: Revestimiento de huesos",
    "mage_control": "Irrupción de fase | Inspiración: Banda de maná, Trascendencia, Se avecina tormenta | Valor: Revestimiento de huesos",
    "mage_control_nomana": "Irrupción de fase | Inspiración: Trascendencia, Celeridad, Se avecina tormenta | Valor: Revestimiento de huesos",
    "mage_fs": "Primer golpe | Inspiración: Banda de maná, Trascendencia, Se avecina tormenta | Dominación: Golpe bajo",
    "adc_dps": "Compás letal | Precisión: Brutal, Derribado, Leyenda: Presteza | Valor: Orbe anulador",
    "adc_burst": "Fortalecimiento | Precisión: Brutal, Golpe de gracia, Leyenda: Linaje | Valor: Revestimiento de huesos",
    "adc_conq": "Conquistador | Precisión: Brutal, Último esfuerzo, Leyenda: Linaje | Valor: Revestimiento de huesos",
    "adc_fleet": "Pies veloces | Precisión: Brutal, Golpe de gracia, Leyenda: Linaje | Valor: Orbe anulador",
    "adc_poke": "Primer golpe | Inspiración: Banda de maná, Trascendencia, Piroláser | Precisión: Golpe de gracia",
    "enchanter": "Aery | Inspiración: Banda de maná, Trascendencia, Piroláser | Valor: Revitalizar",
    "warden": "Guardián | Valor: Fuente de vida, Revestimiento de huesos, Revitalizar | Inspiración: Trascendencia",
}

# Perfiles de objetos core 100% verificados contra backend/json/wr_items.json (Wild Rift Patch 7.3+)
ITEM_PROFILES = {
    "fighter_ad": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
    "fighter_ad_valor": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
    "fighter_ad_dom": ["Eclipse", "Filo fantasmal de Youmuu", "Cuchilla negra"],
    "fighter_ad_haste": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
    "fighter_ad_grasp": ["Desgarrador divino", "Cuchilla negra", "Calibrador de Sterak"],
    "fighter_ap": ["Creagrietas", "Tormento de Liandry", "Reloj de arena de Zhonya"],
    "tank_engage": ["Convergencia de Zeke", "Medallón de los Solari de Hierro", "Protector pétreo de gárgola"],
    "tank_top": ["Corazón de acero", "Égida de fuego solar", "Coraza dual purpúrea"],
    "assassin_ad": ["Filo fantasmal de Youmuu", "Filoscuro de Draktharr", "Rencor de Serylda"],
    "assassin_ad_fs": ["Filo fantasmal de Youmuu", "Eclipse", "Rencor de Serylda"],
    "assassin_ap": ["Perdición del liche", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "assassin_ap_nomana": ["Creagrietas", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "assassin_ap_conq": ["Creagrietas", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "mage_burst": ["Eco de Luden", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "mage_burst_nomana": ["Orbe infinito", "Sombrero mortal de Rabadon", "Reloj de arena de Zhonya"],
    "mage_poke": ["Eco de Luden", "Tormento de Liandry", "Sombrero mortal de Rabadon"],
    "mage_poke_nomana": ["Tormento de Liandry", "Creagrietas", "Sombrero mortal de Rabadon"],
    "mage_control": ["Vara de las edades", "Impulso cósmico", "Sombrero mortal de Rabadon"],
    "mage_control_nomana": ["Creagrietas", "Impulso cósmico", "Sombrero mortal de Rabadon"],
    "mage_fs": ["Eco de Luden", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "adc_dps": ["Flechas de los Yun Tal", "Filo infinito", "Sanguinaria"],
    "adc_burst": ["Recaudadora", "Filo infinito", "Óptica hextech C44"],
    "adc_conq": ["Recaudadora", "Sanguinaria", "Filo infinito"],
    "adc_fleet": ["Navaja de asalto", "Cañón de fuego rápido", "Filo infinito"],
    "adc_poke": ["Manamune", "Fuerza de trinidad", "Rencor de Serylda"],
    "enchanter": ["Eco armónico", "Incensario ardiente", "Redención"],
    "warden": ["Promesa de caballero", "Medallón de los Solari de Hierro", "Redención"],
}

CHAMPION_ITEM_OVERRIDES = {
    # --- ADCs y Tiradores (builds específicas por kit) ---
    "Vayne": ["Hoja del rey arruinado", "Hoja de furia de Guinsoo", "Final del ingenio"],
    "Kog'Maw": ["Hoja del rey arruinado", "Huracán de Runaan", "Hoja de furia de Guinsoo"],
    "Kai'Sa": ["Verdugo de krakens", "Hoja de furia de Guinsoo", "Diente de Nashor"],
    "Ashe": ["Hoja del rey arruinado", "Huracán de Runaan", "Filo infinito"],
    "Kalista": ["Hoja del rey arruinado", "Huracán de Runaan", "Sanguinaria"],
    "Twitch": ["Hoja del rey arruinado", "Huracán de Runaan", "Filo infinito"],
    "Varus": ["Hoja del rey arruinado", "Huracán de Runaan", "Hoja de furia de Guinsoo"],
    "Jinx": ["Huracán de Runaan", "Filo infinito", "Cañón de fuego rápido"],
    "Caitlyn": ["Recaudadora", "Filo infinito", "Cañón de fuego rápido"],
    "Tristana": ["Sanguinaria", "Filo infinito", "Cañón de fuego rápido"],
    "Xayah": ["Filoveloz de Navori", "Filo infinito", "Sanguinaria"],
    "Sivir": ["Segador de esencia", "Filoveloz de Navori", "Filo infinito"],
    "Zeri": ["Sanguinaria", "Huracán de Runaan", "Filo infinito"],
    "Lucian": ["Segador de esencia", "Filoveloz de Navori", "Filo infinito"],
    "Draven": ["Sanguinaria", "Recaudadora", "Filo infinito"],
    "Smolder": ["Segador de esencia", "Manamune", "Fuerza de trinidad"],
    "Akshan": ["Hoja del rey arruinado", "Recaudadora", "Filo infinito"],
    "Miss Fortune": ["Recaudadora", "Filo infinito", "Sanguinaria"],
    "Yunara": ["Flechas de los Yun Tal", "Huracán de Runaan", "Filo infinito"],
    "Nilah": ["Recaudadora", "Sanguinaria", "Filo infinito"],
    "Samira": ["Recaudadora", "Sanguinaria", "Filo infinito"],
    "Kindred": ["Fuerza de trinidad", "Recaudadora", "Filo infinito"],
    # --- Luchadores y Asesinos AD ---
    "Yasuo": ["Hoja del rey arruinado", "Arcoescudo inmortal", "Filo infinito"],
    "Yone": ["Hoja del rey arruinado", "Arcoescudo inmortal", "Filo infinito"],
    "Tryndamere": ["Hoja del rey arruinado", "Filoveloz de Navori", "Filo infinito"],
    "Maestro Yi": ["Hoja del rey arruinado", "Final del ingenio", "Hoja de furia de Guinsoo"],
    "Nocturne": ["Filo fantasmal de Youmuu", "Eclipse", "Baile de la muerte"],
    "Aatrox": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
    "Riven": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
    "Ambessa": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
    "Pantheon": ["Filo fantasmal de Youmuu", "Eclipse", "Cuchilla negra"],
    "Lee Sin": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
    "Rek'Sai": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
    "Renekton": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
    "Jarvan IV": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
    "Xin Zhao": ["Eclipse", "Firmamento desgarrado", "Baile de la muerte"],
    "Viego": ["Hoja del rey arruinado", "Fuerza de trinidad", "Baile de la muerte"],
    "Irelia": ["Hoja del rey arruinado", "Fuerza de trinidad", "Final del ingenio"],
    "Fiora": ["Desgarrador divino", "Hoja del rey arruinado", "Baile de la muerte"],
    "Camille": ["Fuerza de trinidad", "Firmamento desgarrado", "Baile de la muerte"],
    "Jax": ["Fuerza de trinidad", "Firmamento desgarrado", "Final del ingenio"],
    "Darius": ["Fuerza de trinidad", "Calibrador de Sterak", "Coraza del muerto"],
    "Garen": ["Cuchilla negra", "Calibrador de Sterak", "Coraza del muerto"],
    "Sett": ["Corazón de acero", "Hidra titánica", "Calibrador de Sterak"],
    "Urgot": ["Cuchilla negra", "Hidra titánica", "Calibrador de Sterak"],
    "Wukong": ["Desgarrador divino", "Cuchilla negra", "Baile de la muerte"],
    "Vi": ["Fuerza de trinidad", "Firmamento desgarrado", "Calibrador de Sterak"],
    "Hecarim": ["Filo fantasmal de Youmuu", "Fuerza de trinidad", "Baile de la muerte"],
    "Olaf": ["Hoja del rey arruinado", "Cuchilla negra", "Baile de la muerte"],
    "Warwick": ["Hoja del rey arruinado", "Fuerza de trinidad", "Baile de la muerte"],
    "Volibear": ["Corazón de acero", "Desgarrador divino", "Calibrador de Sterak"],
    "Shyvana": ["Fuerza de trinidad", "Hoja del rey arruinado", "Calibrador de Sterak"],
    "Gnar": ["Cuchilla negra", "Fuerza de trinidad", "Calibrador de Sterak"],
    "Nasus": ["Desgarrador divino", "Corazón de hielo", "Calibrador de Sterak"],
    # --- Campeones AP SIN MANÁ (Energía / Calor / Vida / Sin recurso) ---
    "Akali": ["Creagrietas", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Katarina": ["Orbe infinito", "Creagrietas", "Sombrero mortal de Rabadon"],
    "Kennen": ["Orbe infinito", "Sombrero mortal de Rabadon", "Cintomisil hextech"],
    "Vladimir": ["Creagrietas", "Impulso cósmico", "Sombrero mortal de Rabadon"],
    "Rumble": ["Tormento de Liandry", "Creagrietas", "Sombrero mortal de Rabadon"],
    "Mordekaiser": ["Creagrietas", "Cetro de cristal de Rylai", "Tormento de Liandry"],
    # --- Asesinos, Junglas y Luchadores AP (sin Luden innecesario) ---
    "Diana": ["Diente de Nashor", "Creagrietas", "Sombrero mortal de Rabadon"],
    "Ekko": ["Perdición del liche", "Diente de Nashor", "Sombrero mortal de Rabadon"],
    "Evelynn": ["Perdición del liche", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Fizz": ["Perdición del liche", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Nidalee": ["Perdición del liche", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Fiddlesticks": ["Tormento de Liandry", "Orbe infinito", "Reloj de arena de Zhonya"],
    "Gwen": ["Diente de Nashor", "Creagrietas", "Sombrero mortal de Rabadon"],
    "Lillia": ["Tormento de Liandry", "Creagrietas", "Impulso cósmico"],
    "Sylas": ["Vara de las edades", "Perdición del liche", "Sombrero mortal de Rabadon"],
    "Singed": ["Cetro de cristal de Rylai", "Tormento de Liandry", "Coraza del muerto"],
    "Kayle": ["Diente de Nashor", "Creagrietas", "Sombrero mortal de Rabadon"],
    "Teemo": ["Diente de Nashor", "Tormento de Liandry", "Sombrero mortal de Rabadon"],
    "Twisted Fate": ["Vara de las edades", "Perdición del liche", "Reloj de arena de Zhonya"],
    "Gragas": ["Vara de las edades", "Impulso cósmico", "Reloj de arena de Zhonya"],
    # --- Magos AP (diferenciados por escalado, DPS, quemadura o burst) ---
    "Kassadin": ["Vara de las edades", "Bastón del arcángel", "Sombrero mortal de Rabadon"],
    "Ryze": ["Vara de las edades", "Bastón del arcángel", "Sombrero mortal de Rabadon"],
    "Aurelion Sol": ["Cetro de cristal de Rylai", "Tormento de Liandry", "Sombrero mortal de Rabadon"],
    "Swain": ["Vara de las edades", "Tormento de Liandry", "Cetro de cristal de Rylai"],
    "Brand": ["Tormento de Liandry", "Cetro de cristal de Rylai", "Morellonomicón"],
    "Zyra": ["Tormento de Liandry", "Cetro de cristal de Rylai", "Morellonomicón"],
    "Heimerdinger": ["Tormento de Liandry", "Cetro de cristal de Rylai", "Sombrero mortal de Rabadon"],
    "Morgana": ["Tormento de Liandry", "Cetro de cristal de Rylai", "Reloj de arena de Zhonya"],
    "Viktor": ["Eco de Luden", "Perdición del liche", "Sombrero mortal de Rabadon"],
    "Zoe": ["Eco de Luden", "Perdición del liche", "Sombrero mortal de Rabadon"],
    "Orianna": ["Eco de Luden", "Bastón del arcángel", "Sombrero mortal de Rabadon"],
    "Ahri": ["Eco de Luden", "Sobrecarga tormentosa", "Sombrero mortal de Rabadon"],
    "Lissandra": ["Eco de Luden", "Orbe infinito", "Reloj de arena de Zhonya"],
    "Annie": ["Sobrecarga tormentosa", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Aurora": ["Sobrecarga tormentosa", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Veigar": ["Eco de Luden", "Sombrero mortal de Rabadon", "Bastón del Vacío"],
    "Vex": ["Eco de Luden", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Taliyah": ["Eco de Luden", "Cetro de cristal de Rylai", "Sombrero mortal de Rabadon"],
    "Lux": ["Eco de Luden", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Syndra": ["Eco de Luden", "Orbe infinito", "Sombrero mortal de Rabadon"],
    "Ziggs": ["Eco de Luden", "Tormento de Liandry", "Sombrero mortal de Rabadon"],
    "Vel'Koz": ["Antorcha de fuego negro", "Tormento de Liandry", "Sombrero mortal de Rabadon"],
    "Hwei": ["Antorcha de fuego negro", "Tormento de Liandry", "Sombrero mortal de Rabadon"],
    "Norra": ["Eco de Luden", "Sobrecarga tormentosa", "Sombrero mortal de Rabadon"],
    "Mel": ["Eco de Luden", "Antorcha de fuego negro", "Sombrero mortal de Rabadon"],
    # --- Tanques de Jungla y Soportes específicos (evitar items de support en jungla) ---
    "Amumu": ["Égida de fuego solar", "Tormento de Liandry", "Coraza dual purpúrea"],
    "Rammus": ["Malla de espinas", "Égida de fuego solar", "Coraza dual purpúrea"],
    "Nunu y Willump": ["Égida de fuego solar", "Coraza del muerto", "Coraza dual purpúrea"],
    "Maokai": ["Corazón de acero", "Égida de fuego solar", "Coraza dual purpúrea"],
    "Cho'Gath": ["Corazón de acero", "Égida de fuego solar", "Armadura de Warmog"],
    "Rell": ["Convergencia de Zeke", "Medallón de los Solari de Hierro", "Protector pétreo de gárgola"],
    "Bardo": ["Mandato imperial", "Coraza del muerto", "Redención"],
    "Zilean": ["Bastón de aguas fluidas", "Impulso cósmico", "Redención"],
    "Soraka": ["Eco armónico", "Redención", "Armadura de Warmog"],
    "Sona": ["Eco armónico", "Bastón de aguas fluidas", "Incensario ardiente"],
    "Janna": ["Eco armónico", "Bastón de aguas fluidas", "Redención"],
}

CHAMPION_RUNE_OVERRIDES = {
    "Yasuo": "adc_dps",
    "Yone": "adc_dps",
    "Maestro Yi": "adc_dps",
    "Tryndamere": "adc_dps",
    "Kayle": "adc_dps",
    "Nocturne": "assassin_ad",
    "Kindred": "adc_dps",
    "Varus": "adc_dps",
    "Jhin": "adc_fleet",
    "Senna": "adc_fleet",
    "Graves": "adc_fleet",
    "Twisted Fate": "mage_control",
    "Samira": "adc_conq",
    "Nilah": "adc_conq",
    "Aatrox": "fighter_ad_haste",
    "Riven": "fighter_ad_haste",
    "Ambessa": "fighter_ad_valor",
    "Fiora": "fighter_ad_grasp",
    "Sett": "fighter_ad_valor",
    "Pantheon": "fighter_ad_dom",
    "Akshan": "adc_burst",
    "Teemo": "mage_poke",
    "Brand": "mage_poke",
    "Vel'Koz": "mage_poke",
    "Lillia": "fighter_ap",
    "Swain": "fighter_ap",
    "Gwen": "fighter_ap",
    "Mordekaiser": "fighter_ap",
    "Sylas": "fighter_ap",
    "Diana": "assassin_ap_conq",
    "Akali": "assassin_ap_nomana",
    "Katarina": "assassin_ap_conq",
    "Kennen": "mage_burst_nomana",
    "Vladimir": "mage_control_nomana",
    "Rumble": "mage_poke_nomana",
    "Singed": "mage_control",
    "Nidalee": "assassin_ap",
    "Jayce": "adc_poke",
    "Miss Fortune": "adc_burst",
    "Malphite": "tank_top",
    "Ornn": "tank_top",
    "Sion": "tank_top",
}

# Builds y runas específicas por rol + múltiples opciones (Principal / Alternativa)
# Cada entrada es: {rol: [{"label": str, "runes": clave_o_pagina, "items": [3 items]}]}
ROLE_BUILD_OVERRIDES: dict[str, dict[str, list[dict]]] = {
    "Ambessa": {
        "Baron": [
            {
                "label": "Top Estándar (Valor · Verde)",
                "runes": "fighter_ad_valor",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
            {
                "label": "Top Duelo (Precisión · Amarillo)",
                "runes": "fighter_ad_haste",
                "items": ["Eclipse", "Firmamento desgarrado", "Calibrador de Sterak"],
            },
        ],
        "Jungle": [
            {
                "label": "Jungla Estándar (Precisión · Amarillo)",
                "runes": "fighter_ad",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
            {
                "label": "Jungla Agresiva (Dominación · Rojo)",
                "runes": "fighter_ad_dom",
                "items": ["Filo fantasmal de Youmuu", "Eclipse", "Rencor de Serylda"],
            },
        ],
    },
    "Pantheon": {
        "Jungle": [
            {
                "label": "Jungla Burst (Dominación · Rojo)",
                "runes": "assassin_ad",
                "items": ["Filo fantasmal de Youmuu", "Eclipse", "Cuchilla negra"],
            },
            {
                "label": "Jungla Luchador (Precisión · Amarillo)",
                "runes": "fighter_ad",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
        ],
        "Baron": [
            {
                "label": "Top Bruiser (Precisión · Amarillo)",
                "runes": "fighter_ad_haste",
                "items": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
            },
            {
                "label": "Top Aguante (Valor · Verde)",
                "runes": "fighter_ad_valor",
                "items": ["Cuchilla negra", "Firmamento desgarrado", "Calibrador de Sterak"],
            },
        ],
    },
    "Aatrox": {
        "Baron": [
            {
                "label": "Top Bruiser (Precisión)",
                "runes": "fighter_ad_haste",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
            {
                "label": "Top Aguante (Valor)",
                "runes": "fighter_ad_valor",
                "items": ["Eclipse", "Calibrador de Sterak", "Baile de la muerte"],
            },
        ],
        "Jungle": [
            {
                "label": "Jungla Letalidad / Drain",
                "runes": "fighter_ad_dom",
                "items": ["Filo fantasmal de Youmuu", "Eclipse", "Cuchilla negra"],
            },
            {
                "label": "Jungla Bruiser",
                "runes": "fighter_ad_haste",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
        ],
    },
    "Nilah": {
        "Jungle": [
            {
                "label": "Crítico + Robo de Vida",
                "runes": "adc_conq",
                "items": ["Recaudadora", "Sanguinaria", "Filo infinito"],
            },
            {
                "label": "Anti-Burst (Escudo)",
                "runes": "adc_dps",
                "items": ["Recaudadora", "Arcoescudo inmortal", "Filo infinito"],
            },
        ],
    },
    "Samira": {
        "Dragon": [
            {
                "label": "Crítico Explosivo",
                "runes": "adc_conq",
                "items": ["Recaudadora", "Sanguinaria", "Filo infinito"],
            },
            {
                "label": "Supervivencia",
                "runes": "adc_conq",
                "items": ["Recaudadora", "Arcoescudo inmortal", "Filo infinito"],
            },
        ],
    },
    "Riven": {
        "Baron": [
            {
                "label": "Top Haste / Bruiser",
                "runes": "fighter_ad_haste",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
            {
                "label": "Top Aguante (Valor)",
                "runes": "fighter_ad_valor",
                "items": ["Cuchilla negra", "Firmamento desgarrado", "Calibrador de Sterak"],
            },
        ],
        "Jungle": [
            {
                "label": "Jungla Tempo / Burst",
                "runes": "fighter_ad_dom",
                "items": ["Filo fantasmal de Youmuu", "Eclipse", "Cuchilla negra"],
            },
            {
                "label": "Jungla Bruiser",
                "runes": "fighter_ad_haste",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
        ],
    },
    "Lee Sin": {
        "Jungle": [
            {
                "label": "Bruiser Estándar",
                "runes": "fighter_ad",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
            {
                "label": "Asesino Letalidad",
                "runes": "assassin_ad",
                "items": ["Filo fantasmal de Youmuu", "Eclipse", "Filo de la noche"],
            },
        ],
    },
    "Rek'Sai": {
        "Jungle": [
            {
                "label": "Jungla Bruiser (Precisión · Amarillo)",
                "runes": "fighter_ad",
                "items": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
            },
            {
                "label": "Jungla Explosiva (Dominación · Rojo)",
                "runes": "assassin_ad",
                "items": ["Filo fantasmal de Youmuu", "Eclipse", "Filo de la noche"],
            },
        ],
        "Baron": [
            {
                "label": "Top Bruiser (Valor · Verde)",
                "runes": "fighter_ad_valor",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
        ],
    },
    "Viego": {
        "Jungle": [
            {
                "label": "Bruiser / On-Hit",
                "runes": "fighter_ad",
                "items": ["Hoja del rey arruinado", "Fuerza de trinidad", "Baile de la muerte"],
            },
            {
                "label": "Crítico Explosivo",
                "runes": "adc_conq",
                "items": ["Recaudadora", "Arcoescudo inmortal", "Filo infinito"],
            },
        ],
        "Baron": [
            {
                "label": "Top Duelo",
                "runes": "fighter_ad",
                "items": ["Hoja del rey arruinado", "Firmamento desgarrado", "Baile de la muerte"],
            },
        ],
    },
    "Kayn": {
        "Jungle": [
            {
                "label": "Asesino Azul (Burst)",
                "runes": "assassin_ad_fs",
                "items": ["Filo fantasmal de Youmuu", "Filoscuro de Draktharr", "Rencor de Serylda"],
            },
            {
                "label": "Rhaast Rojo (Anti-Tanques)",
                "runes": "fighter_ad_haste",
                "items": ["Eclipse", "Cuchilla negra", "Baile de la muerte"],
            },
        ],
    },
    "Gragas": {
        "Baron": [
            {
                "label": "Top AP Fase / Aguante",
                "runes": "mage_control",
                "items": ["Vara de las edades", "Impulso cósmico", "Reloj de arena de Zhonya"],
            },
            {
                "label": "Top Tanque",
                "runes": "tank_top",
                "items": ["Corazón de acero", "Égida de fuego solar", "Coraza dual purpúrea"],
            },
        ],
        "Jungle": [
            {
                "label": "Jungla AP Burst",
                "runes": "assassin_ap",
                "items": ["Eco de Luden", "Orbe infinito", "Reloj de arena de Zhonya"],
            },
        ],
    },
    "Malphite": {
        "Baron": [
            {
                "label": "Top Tanque Anti-AD",
                "runes": "tank_top",
                "items": ["Corazón de acero", "Égida de fuego solar", "Malla de espinas"],
            },
            {
                "label": "Top AP Cometa",
                "runes": "mage_poke",
                "items": ["Eco de Luden", "Orbe infinito", "Sombrero mortal de Rabadon"],
            },
        ],
        "Support": [
            {
                "label": "Soporte Iniciador",
                "runes": "tank_engage",
                "items": ["Convergencia de Zeke", "Medallón de los Solari de Hierro", "Protector pétreo de gárgola"],
            },
            {
                "label": "Soporte AP Poke",
                "runes": "mage_poke",
                "items": ["Eco de Luden", "Tormento de Liandry", "Orbe infinito"],
            },
        ],
    },
    "Galio": {
        "Mid": [
            {
                "label": "Mid AP Bruiser",
                "runes": "mage_control",
                "items": ["Vara de las edades", "Impulso cósmico", "Reloj de arena de Zhonya"],
            },
            {
                "label": "Mid AP Burst",
                "runes": "mage_burst",
                "items": ["Eco de Luden", "Orbe infinito", "Reloj de arena de Zhonya"],
            },
        ],
        "Support": [
            {
                "label": "Soporte Guardián",
                "runes": "warden",
                "items": ["Promesa de caballero", "Medallón de los Solari de Hierro", "Redención"],
            },
        ],
    },
    "Lux": {
        "Mid": [
            {
                "label": "Mid Burst AP",
                "runes": "mage_burst",
                "items": ["Eco de Luden", "Sombrero mortal de Rabadon", "Orbe infinito"],
            },
        ],
        "Support": [
            {
                "label": "Soporte Poke / Utilidad",
                "runes": "mage_poke",
                "items": ["Eco de Luden", "Antorcha de fuego negro", "Reloj de arena de Zhonya"],
            },
            {
                "label": "Soporte Escudos",
                "runes": "enchanter",
                "items": ["Eco armónico", "Incensario ardiente", "Redención"],
            },
        ],
    },
    "Twisted Fate": {
        "Mid": [
            {
                "label": "Mid AP Estándar",
                "runes": "mage_control",
                "items": ["Vara de las edades", "Perdición del liche", "Reloj de arena de Zhonya"],
            },
            {
                "label": "Mid AD / Velocidad",
                "runes": "adc_fleet",
                "items": ["Navaja de asalto", "Cañón de fuego rápido", "Filo infinito"],
            },
        ],
    },
    "Akali": {
        "Mid": [
            {
                "label": "Mid Asesina Burst",
                "runes": "assassin_ap_nomana",
                "items": ["Orbe infinito", "Perdición del liche", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "Mid Bruiser Sostenido",
                "runes": "assassin_ap_conq",
                "items": ["Creagrietas", "Orbe infinito", "Sombrero mortal de Rabadon"],
            },
        ],
        "Baron": [
            {
                "label": "Top Bruiser AP (Conquistador)",
                "runes": "assassin_ap_conq",
                "items": ["Creagrietas", "Tormento de Liandry", "Orbe infinito"],
            },
            {
                "label": "Top Burst (Electrocutar)",
                "runes": "assassin_ap_nomana",
                "items": ["Orbe infinito", "Creagrietas", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Kennen": {
        "Baron": [
            {
                "label": "Top Teamfight Burst",
                "runes": "mage_burst_nomana",
                "items": ["Orbe infinito", "Sombrero mortal de Rabadon", "Cintomisil hextech"],
            },
            {
                "label": "Top Anti-Tanques",
                "runes": "mage_poke_nomana",
                "items": ["Tormento de Liandry", "Creagrietas", "Sombrero mortal de Rabadon"],
            },
        ],
        "Mid": [
            {
                "label": "Mid Explosivo",
                "runes": "mage_burst_nomana",
                "items": ["Orbe infinito", "Sobrecarga tormentosa", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Katarina": {
        "Mid": [
            {
                "label": "AP Burst (Orbe)",
                "runes": "assassin_ap_nomana",
                "items": ["Orbe infinito", "Creagrietas", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "AP Conquistador (Peleas Largas)",
                "runes": "assassin_ap_conq",
                "items": ["Diente de Nashor", "Creagrietas", "Orbe infinito"],
            },
        ],
    },
    "Vladimir": {
        "Mid": [
            {
                "label": "Mid Escalado / Fase",
                "runes": "mage_control_nomana",
                "items": ["Creagrietas", "Impulso cósmico", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "Mid Burst",
                "runes": "mage_burst_nomana",
                "items": ["Orbe infinito", "Sombrero mortal de Rabadon", "Creagrietas"],
            },
        ],
        "Baron": [
            {
                "label": "Top Sostenido",
                "runes": "mage_control_nomana",
                "items": ["Creagrietas", "Impulso cósmico", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Rumble": {
        "Baron": [
            {
                "label": "Top Quemadura / Bruiser",
                "runes": "mage_poke_nomana",
                "items": ["Tormento de Liandry", "Creagrietas", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "Top Burst Teamfight",
                "runes": "mage_burst_nomana",
                "items": ["Tormento de Liandry", "Orbe infinito", "Reloj de arena de Zhonya"],
            },
        ],
        "Mid": [
            {
                "label": "Mid Burst",
                "runes": "mage_burst_nomana",
                "items": ["Tormento de Liandry", "Orbe infinito", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Diana": {
        "Jungle": [
            {
                "label": "Jungla Bruiser (Nashor)",
                "runes": "assassin_ap_conq",
                "items": ["Diente de Nashor", "Creagrietas", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "Jungla Burst",
                "runes": "assassin_ap",
                "items": ["Orbe infinito", "Perdición del liche", "Sombrero mortal de Rabadon"],
            },
        ],
        "Mid": [
            {
                "label": "Mid Asesina AP",
                "runes": "assassin_ap",
                "items": ["Orbe infinito", "Perdición del liche", "Sombrero mortal de Rabadon"],
            },
            {
                "label": "Mid Duelo",
                "runes": "assassin_ap_conq",
                "items": ["Diente de Nashor", "Creagrietas", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Ekko": {
        "Jungle": [
            {
                "label": "Jungla Burst (Liche)",
                "runes": "assassin_ap",
                "items": ["Perdición del liche", "Diente de Nashor", "Sombrero mortal de Rabadon"],
            },
        ],
        "Mid": [
            {
                "label": "Mid Burst",
                "runes": "assassin_ap",
                "items": ["Perdición del liche", "Orbe infinito", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Amumu": {
        "Jungle": [
            {
                "label": "Jungla Tanque + Quemadura",
                "runes": "tank_engage",
                "items": ["Égida de fuego solar", "Tormento de Liandry", "Coraza dual purpúrea"],
            },
            {
                "label": "Jungla AP Bruiser",
                "runes": "fighter_ap",
                "items": ["Tormento de Liandry", "Creagrietas", "Reloj de arena de Zhonya"],
            },
        ],
    },
    "Seraphine": {
        "Support": [
            {
                "label": "Soporte Escudos / Utilidad",
                "runes": "enchanter",
                "items": ["Bastón de aguas fluidas", "Eco armónico", "Redención"],
            },
        ],
        "Mid": [
            {
                "label": "Mid Mago Control",
                "runes": "mage_poke",
                "items": ["Eco de Luden", "Tormento de Liandry", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Karma": {
        "Support": [
            {
                "label": "Soporte Escudos",
                "runes": "enchanter",
                "items": ["Eco armónico", "Bastón de aguas fluidas", "Redención"],
            },
        ],
        "Mid": [
            {
                "label": "Mid Poke / Burst",
                "runes": "mage_poke",
                "items": ["Eco de Luden", "Orbe infinito", "Sombrero mortal de Rabadon"],
            },
        ],
    },
    "Varus": {
        "Dragon": [
            {
                "label": "On-Hit (Velocidad de Ataque)",
                "runes": "adc_dps",
                "items": ["Hoja del rey arruinado", "Huracán de Runaan", "Hoja de furia de Guinsoo"],
            },
            {
                "label": "Poke / Letalidad",
                "runes": "adc_poke",
                "items": ["Manamune", "Filo fantasmal de Youmuu", "Rencor de Serylda"],
            },
        ],
    },
}

# Curva de poder por etapa [Temprano, Medio, Tardío]: 1 = Rojo (Débil), 2 = Amarillo (Medio), 3 = Verde (Fuerte)
POWER_CURVE_OVERRIDES: dict[str, list[int]] = {
    "Lee Sin": [3, 2, 1],
    "Rek'Sai": [3, 3, 1],
    "Pantheon": [3, 3, 1],
    "Renekton": [3, 3, 1],
    "Darius": [3, 3, 1],
    "Draven": [3, 2, 1],
    "Lucian": [3, 2, 1],
    "Kalista": [3, 2, 1],
    "Caitlyn": [3, 2, 3],
    "Xin Zhao": [3, 2, 1],
    "Olaf": [3, 2, 1],
    "Warwick": [3, 2, 1],
    "Talon": [3, 3, 1],
    "Pyke": [3, 2, 1],
    "Jayce": [3, 3, 1],
    "Akshan": [3, 2, 1],
    "Ambessa": [2, 3, 3],
    "Aatrox": [2, 3, 2],
    "Riven": [2, 3, 2],
    "Fiora": [2, 3, 3],
    "Camille": [1, 3, 3],
    "Jax": [1, 2, 3],
    "Irelia": [2, 3, 2],
    "Sett": [3, 2, 2],
    "Garen": [2, 3, 2],
    "Nasus": [1, 2, 3],
    "Kayle": [1, 2, 3],
    "Kassadin": [1, 2, 3],
    "Aurelion Sol": [1, 2, 3],
    "Veigar": [1, 2, 3],
    "Vladimir": [1, 2, 3],
    "Viktor": [1, 2, 3],
    "Gwen": [1, 2, 3],
    "Nilah": [1, 2, 3],
    "Jinx": [1, 2, 3],
    "Vayne": [1, 2, 3],
    "Kog'Maw": [1, 2, 3],
    "Twitch": [1, 2, 3],
    "Zeri": [1, 2, 3],
    "Tristana": [2, 2, 3],
    "Smolder": [1, 2, 3],
    "Maestro Yi": [1, 2, 3],
    "Samira": [2, 3, 2],
    "Yasuo": [2, 3, 3],
    "Yone": [1, 3, 3],
    "Senna": [1, 2, 3],
    "Sona": [1, 2, 3],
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


def infer_vector_and_runes(champ: dict) -> tuple[list[int], str, list[str], list[str], list[int], dict[str, list[dict]]]:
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
    power_curve = infer_power_curve(name, roles, vec)
    role_builds = build_role_builds_for_champion(name, roles, vec, rune_key, items)
    return vec, RUNE_PROFILES[rune_key], items, tags, power_curve, role_builds


def infer_power_curve(name: str, roles: list[str], vec: list[int]) -> list[int]:
    """Devuelve [early, mid, late] en {1=Rojo/Débil, 2=Amarillo/Medio, 3=Verde/Fuerte}."""
    if name in POWER_CURVE_OVERRIDES:
        return POWER_CURVE_OVERRIDES[name]

    early_v = vec[DIM_IDX["early_lane"]]
    late_v = vec[DIM_IDX["late_scaling"]]
    tank_v = vec[DIM_IDX["tank"]]
    burst_v = vec[DIM_IDX["burst"]]
    engage_v = vec[DIM_IDX["engage"]]

    # Early game
    if early_v >= 3:
        early = 3
    elif late_v >= 3 and early_v <= 1:
        early = 1
    elif early_v == 2:
        early = 2
    else:
        early = 2 if ("Support" in roles or "Jungle" in roles) else 2

    # Late game
    if late_v >= 3:
        late = 3
    elif early_v >= 3 and late_v <= 1:
        late = 1
    elif late_v == 2 or tank_v >= 3:
        late = 2 if late_v == 2 else 3
    else:
        late = 2

    # Mid game
    if burst_v >= 3 or engage_v >= 3 or (early == 2 and late == 2):
        mid = 3
    elif early == 1 and late == 3:
        mid = 2
    elif early == 3 and late == 1:
        mid = 2
    else:
        mid = 2

    return [early, mid, late]


def build_role_builds_for_champion(
    name: str,
    roles: list[str],
    vec: list[int],
    default_rune_key: str,
    default_items: list[str],
) -> dict[str, list[dict]]:
    """Construye opciones de build/runas por rol (al menos Principal + Alternativa cuando aplica)."""
    ad_v = vec[DIM_IDX["ad"]]
    ap_v = vec[DIM_IDX["ap"]]
    tank_v = vec[DIM_IDX["tank"]]

    def resolve_rune(r: str) -> str:
        return RUNE_PROFILES.get(r, r)

    out: dict[str, list[dict]] = {}
    override_map = ROLE_BUILD_OVERRIDES.get(name, {})

    for role in roles:
        if role in override_map:
            out[role] = [
                {
                    "label": opt["label"],
                    "runes": resolve_rune(opt["runes"]),
                    "items": list(opt["items"]),
                }
                for opt in override_map[role]
            ]
            continue

        # Generar opciones inteligentes diferenciadas por rol cuando no hay override manual
        if role == "Support" and len(roles) > 1:
            if tank_v >= 2:
                out[role] = [
                    {
                        "label": "Soporte Iniciador",
                        "runes": RUNE_PROFILES["tank_engage"],
                        "items": list(ITEM_PROFILES["tank_engage"]),
                    },
                    {
                        "label": "Soporte Guardián",
                        "runes": RUNE_PROFILES["warden"],
                        "items": list(ITEM_PROFILES["warden"]),
                    },
                ]
            else:
                out[role] = [
                    {
                        "label": "Soporte Utilidad / Escudos",
                        "runes": RUNE_PROFILES["enchanter"],
                        "items": list(ITEM_PROFILES["enchanter"]),
                    },
                    {
                        "label": "Soporte Daño / Poke",
                        "runes": RUNE_PROFILES["mage_poke"],
                        "items": list(default_items),
                    },
                ]
            continue

        if role == "Baron" and ad_v >= 2 and tank_v < 3 and "Jungle" in roles:
            out[role] = [
                {
                    "label": "Top Estándar (Valor · Verde)",
                    "runes": RUNE_PROFILES["fighter_ad_valor"],
                    "items": list(default_items),
                },
                {
                    "label": "Top Duelo (Precisión · Amarillo)",
                    "runes": RUNE_PROFILES["fighter_ad"],
                    "items": list(default_items),
                },
            ]
            continue

        if role == "Jungle" and ad_v >= 2 and tank_v < 3 and "Baron" in roles:
            out[role] = [
                {
                    "label": "Jungla Estándar (Precisión · Amarillo)",
                    "runes": RUNE_PROFILES["fighter_ad"],
                    "items": list(default_items),
                },
                {
                    "label": "Jungla Agresiva (Dominación · Rojo)",
                    "runes": RUNE_PROFILES["fighter_ad_dom"],
                    "items": ["Filo fantasmal de Youmuu", "Eclipse", "Cuchilla negra"],
                },
            ]
            continue

        # Opción principal + alternativa útil según perfil
        primary = {
            "label": "Estándar",
            "runes": RUNE_PROFILES[default_rune_key],
            "items": list(default_items),
        }
        alt: dict | None = None
        if default_rune_key in ("fighter_ad", "fighter_ad_haste"):
            alt = {
                "label": "Más Aguante (Valor · Verde)",
                "runes": RUNE_PROFILES["fighter_ad_valor"],
                "items": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
            }
        elif default_rune_key == "fighter_ad_valor":
            alt = {
                "label": "Más Daño (Precisión · Amarillo)",
                "runes": RUNE_PROFILES["fighter_ad"],
                "items": list(default_items),
            }
        elif default_rune_key == "assassin_ad":
            alt = {
                "label": "Escalado (Primer golpe)",
                "runes": RUNE_PROFILES["assassin_ad_fs"],
                "items": ["Filo fantasmal de Youmuu", "Eclipse", "Rencor de Serylda"],
            }
        elif default_rune_key == "adc_dps":
            alt = {
                "label": "Sustento (Pies veloces)",
                "runes": RUNE_PROFILES["adc_fleet"],
                "items": list(default_items),
            }
        elif default_rune_key == "mage_burst":
            alt = {
                "label": "Control / Poke (Cometa)",
                "runes": RUNE_PROFILES["mage_poke"],
                "items": ["Eco de Luden", "Tormento de Liandry", "Reloj de arena de Zhonya"],
            }
        elif default_rune_key == "mage_burst_nomana":
            alt = {
                "label": "Quemadura / Sostenido",
                "runes": RUNE_PROFILES["mage_poke_nomana"],
                "items": ["Tormento de Liandry", "Creagrietas", "Sombrero mortal de Rabadon"],
            }
        elif default_rune_key == "tank_top" and ap_v >= 1:
            alt = {
                "label": "Iniciación en Equipo",
                "runes": RUNE_PROFILES["tank_engage"],
                "items": list(default_items),
            }

        out[role] = [primary, alt] if alt is not None else [primary]

    return out


def verify_runes_exist(runes_data: dict) -> None:
    valid_names = {norm(k["name"]) for k in runes_data["keystones"]}
    for tree_slots in runes_data["trees"].values():
        for slot_list in tree_slots.values():
            for item in slot_list:
                valid_names.add(norm(item["name"]))

    def check_page(label: str, page: str) -> None:
        parts = [p.strip() for p in page.split("|")]
        keystone = parts[0]
        primary_list = [x.strip() for x in parts[1].split(":", 1)[1].split(",")]
        secondary = parts[2].split(":", 1)[1].strip()
        for rname in [keystone, *primary_list, secondary]:
            if norm(rname) not in valid_names:
                raise ValueError(f"Runa inválida en '{label}': {rname}")

    for key, page in RUNE_PROFILES.items():
        check_page(key, page)
    for champ_name, role_map in ROLE_BUILD_OVERRIDES.items():
        for role, opts in role_map.items():
            for opt in opts:
                r = RUNE_PROFILES.get(opt["runes"], opt["runes"])
                check_page(f"{champ_name}:{role}:{opt['label']}", r)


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
    for champ_name, role_map in ROLE_BUILD_OVERRIDES.items():
        for role, opts in role_map.items():
            for opt in opts:
                for it in opt["items"]:
                    if norm(it) not in valid_items:
                        raise ValueError(f"Objeto inválido en role_build '{champ_name}:{role}': {it}")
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


MANALESS_CHAMPS = {
    "Aatrox", "Akali", "Ambessa", "Dr. Mundo", "Garen", "Gnar", "Katarina",
    "Kennen", "Lee Sin", "Mordekaiser", "Rek'Sai", "Renekton", "Rengar", "Riven",
    "Rumble", "Sett", "Shen", "Shyvana", "Tryndamere", "Viego",
    "Vladimir", "Yasuo", "Yone", "Zed",
}

MANA_ITEMS_NORM = {
    norm(x) for x in (
        "Eco de Luden",
        "Vara de las edades",
        "Bastón del arcángel",
        "Antorcha de fuego negro",
        "Malignidad",
        "Manamune",
        "Corazón de hielo",
        "Llegada del invierno",
    )
}


def verify_no_mana_on_manaless(champions_out: dict) -> None:
    for champ_name in MANALESS_CHAMPS:
        c = champions_out.get(champ_name)
        if not c:
            continue
        if "banda de mana" in norm(c["runes"]):
            raise ValueError(f"Campeón sin maná '{champ_name}' tiene Banda de maná en runes base")
        for it in c["items"]:
            if norm(it) in MANA_ITEMS_NORM:
                raise ValueError(f"Campeón sin maná '{champ_name}' tiene objeto de maná '{it}'")
        for role, opts in c.get("role_builds", {}).items():
            for opt in opts:
                if "banda de mana" in norm(opt["runes"]):
                    raise ValueError(f"Campeón sin maná '{champ_name}' ({role}) tiene Banda de maná")
                for it in opt["items"]:
                    if norm(it) in MANA_ITEMS_NORM:
                        raise ValueError(f"Campeón sin maná '{champ_name}' ({role}) tiene objeto de maná '{it}'")


def main() -> None:
    champs_data = json.loads(CHAMPS_PATH.read_text(encoding="utf-8"))
    runes_data = json.loads(RUNES_PATH.read_text(encoding="utf-8"))
    items_data = json.loads(ITEMS_PATH.read_text(encoding="utf-8"))
    verify_runes_exist(runes_data)
    verify_items_exist(items_data)

    champions_out = {}
    for c in champs_data["champions"]:
        vec, runes_str, items_list, tags, power_curve, role_builds = infer_vector_and_runes(c)
        champions_out[c["name"]] = {
            "roles": c["roles"],
            "vec": vec,
            "tags": tags,
            "runes": runes_str,
            "items": items_list,
            "power_curve": power_curve,
            "role_builds": role_builds,
        }

    verify_no_mana_on_manaless(champions_out)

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
    if FLUTTER_ASSETS_OUT.parent.exists():
        FLUTTER_ASSETS_OUT.write_text(serialized, encoding="utf-8")
    if ANDROID_ASSETS_OUT.parent.exists():
        ANDROID_ASSETS_OUT.write_text(serialized, encoding="utf-8")

    size_kb = OUT_PATH.stat().st_size / 1024.0
    total_hc = sum(len(v) for v in hard_counters.values())
    total_duos = sum(len(v) for v in duos.values()) // 2
    print(
        f"OK: {OUT_PATH} generado V2 ({len(champions_out)} campeones, {len(DIMS)} dims, "
        f"{total_hc} hard-counters, {total_duos} duos, {size_kb:.1f} KB). Copiado a Flutter y Android assets."
    )


if __name__ == "__main__":
    main()
