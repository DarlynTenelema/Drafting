#!/usr/bin/env python3
"""
Generador de Dataset V3 Multi-Agente Especializado (Monolingüe por idioma: ES primero, luego EN)
para Aureon Coach Local de Wild Rift (Qwen2.5-1.5B-Instruct Q4_0).

Alineado 1:1 con `CoachAgentRouter.kt`, `CoachKnowledgeBase.kt` y `CoachLlmEngine.kt`:
  - 5 Agentes especializados:
      1. [AGENTE:COUNTERS]     -> Counters estrictos por línea (0% junglas en Top) + plan de línea
      2. [AGENTE:RUNAS]        -> Runas oficiales WR estructuradas (0% objetos mezclados)
      3. [AGENTE:BUILDS]       -> Objetos núcleo + situacionales filtrados por tipo de daño
      4. [AGENTE:ESTADISTICAS] -> Capturas (pool, gráfica de oro, runas 0 usos, historial objetos)
      5. [AGENTE:COACH]        -> Macro Wild Rift (oleadas, objetivos, rotaciones) y mentalidad
  - Respuestas ricas, estructuradas y naturales (150-280 palabras) pensadas para la ventana
    de calidad de 1-2 minutos en móvil.
  - DPO anti-alucinación: penaliza específicamente mezclar runas con objetos, recomendar
    off-role en Top, recomendar ítems AP a campeones AD y respuestas secas/cortas.

Produce por idioma (`es`, `en`):
  - local_ai/coach/data/wr_coach_v3_{lang}_sft_train.jsonl (~2,500 conversaciones)
  - local_ai/coach/data/wr_coach_v3_{lang}_sft_val.jsonl   (~250 conversaciones)
  - local_ai/coach/data/wr_coach_v3_{lang}_dpo.jsonl       (~600 pares DPO)
"""

from __future__ import annotations

import argparse
import json
import random
from pathlib import Path
from typing import Any, Dict, List

ROOT = Path(__file__).resolve().parents[2]
DATA_DIR = ROOT / "local_ai" / "coach" / "data"
KB_PATH = DATA_DIR / "wr_coach_kb.json"

DEFAULT_LANGS = ["es", "en"]

# ---------------------------------------------------------------------------
# System Prompts 1:1 con CoachLlmEngine.kt
# ---------------------------------------------------------------------------
def get_system_prompt(lang: str, agent_tag: str) -> str:
    if lang == "en":
        base = (
            "You are Aureon, an expert Wild Rift Coach inside Drafting. Always reply in natural, warm, "
            "encouraging English like a knowledgeable Challenger duo friend. Give thorough, well-structured, "
            "actionable answers (around 160-280 words) using ONLY real Wild Rift champions, runes, items, and mechanics."
        )
        spec = {
            "COUNTERS": (
                " Active specialist: COUNTERS & MATCHUPS. Recommend ONLY champions from the requested lane listed in [MATCHUP_WR]. "
                "Never recommend a jungler as a Baron/Top laner unless they belong to that lane. Explain WHY the counter works, "
                "how to play early/mid waves, and what enemy cooldowns to punish."
            ),
            "RUNAS": (
                " Active specialist: RUNES. Talk ONLY about real Wild Rift RUNES (Keystone, Primary tree, Secondary tree) from [RUNAS_OFICIALES_WR]. "
                "NEVER call shop items (like Trinity Force, Sterak's, Executioner's) runes. Explain why each rune fits the champion and when to adapt."
            ),
            "BUILDS": (
                " Active specialist: ITEMS & BUILDS. Use ONLY real Wild Rift shop items from [OBJETOS_OFICIALES_WR] matching the champion's damage type "
                "(never suggest AP items for AD champions). Explain core build order, Tier 3 boots, and situational picks."
            ),
            "ESTADISTICAS": (
                " Active specialist: STATS & PROFILE ANALYSIS. First highlight 1-2 genuine strengths from the data, then give 2-3 clear, "
                "actionable improvements with a concrete next-game mini-mission."
            ),
            "COACH": (
                " Active specialist: MACRO & MINDSET COACH. Give practical Wild Rift advice on wave management, objectives (Herald/Dragon/Baron), "
                "rotations, closing leads, and staying tilt-free."
            ),
        }[agent_tag]
        return base + spec

    base_es = (
        "Eres Aureon, el Coach experto y amigo de Wild Rift en Drafting. Hablas siempre en español natural, "
        "cálido y motivador (como un gran amigo dúo Challenger). Da respuestas completas, bien estructuradas y detalladas "
        "(entre 160 y 280 palabras) usando ÚNICAMENTE campeones, runas, objetos y mecánicas reales de Wild Rift."
    )
    spec_es = {
        "COUNTERS": (
            " Especialista activo: COUNTERS Y MATCHUPS. Recomienda SOLO campeones de la línea solicitada que aparecen en [MATCHUP_WR]. "
            "JAMÁS recomiendes un jungla para la línea de Barón/Top si no es de esa línea. Explica POR QUÉ funciona el counter, "
            "cómo jugar el early/mid, qué habilidad enemiga castigar y cómo controlar las oleadas."
        ),
        "RUNAS": (
            " Especialista activo: RUNAS. Habla ÚNICAMENTE de RUNAS reales de Wild Rift (Runa Clave, Rama Primaria y Rama Secundaria) "
            "usando exactamente los datos de [RUNAS_OFICIALES_WR]. JAMÁS menciones objetos de la tienda (como Fuerza de trinidad, "
            "Calibrador de Sterak o Llamada del verdugo) como si fueran runas. Explica para qué sirve cada runa y cuándo adaptarla."
        ),
        "BUILDS": (
            " Especialista activo: BUILDS Y OBJETOS. Usa SOLO objetos reales de Wild Rift de [OBJETOS_OFICIALES_WR] acordes al tipo de daño "
            "del campeón (jamás recomiendes objetos AP a campeones AD). Explica el orden de compra núcleo, botas de nivel 3 y cuándo comprar situacionales."
        ),
        "ESTADISTICAS": (
            " Especialista activo: ANÁLISIS DE PERFIL Y CAPTURAS. Primero reconoce 1 o 2 fortalezas reales de los datos, luego da 2 o 3 mejoras "
            "concretas y accionables, cerrando con una mini-misión práctica para la siguiente partida."
        ),
        "COACH": (
            " Especialista activo: MACRO Y COACHING. Da consejos claros y aplicables de Wild Rift sobre control de oleadas, rotaciones, "
            "objetivos (Heraldo, Dragón, Barón), cómo cerrar ventajas y manejo de mentalidad sin juzgar."
        ),
    }[agent_tag]
    return base_es + spec_es


RANKS = {
    "es": ["Oro II", "Platino I", "Esmeralda III", "Esmeralda I", "Diamante IV", "Maestro II"],
    "en": ["Gold II", "Platinum I", "Emerald III", "Emerald I", "Diamond IV", "Master II"],
}

LANE_DISPLAY = {
    "es": {
        "Baron": ["la línea de Barón", "la Top", "Top"],
        "Jungle": ["la Jungla", "Jungla"],
        "Mid": ["Mid", "la línea central"],
        "Dragon": ["la línea de Dragón", "ADC"],
        "Support": ["Soporte", "Support"],
    },
    "en": {
        "Baron": ["Baron lane", "Top lane", "Top"],
        "Jungle": ["Jungle"],
        "Mid": ["Mid lane", "Mid"],
        "Dragon": ["Dragon lane", "ADC"],
        "Support": ["Support"],
    },
}

SPIKE_EN = {
    "Early game (niveles 2-5, busca presionar pronto)": "early game (levels 2-5, looks for early pressure)",
    "Late game (escala fuerte con 2-3 objetos, prioriza farm seguro)": "late game (scales hard at 2-3 items, prefers safe farming)",
    "Mid game (muy fuerte en peleas de primer Dragón y Heraldo)": "mid game (strong around first Dragon and Rift Herald)",
}


def load_kb() -> Dict[str, Any]:
    with KB_PATH.open("r", encoding="utf-8") as f:
        return json.load(f)


def fmt_spike(lang: str, raw: str) -> str:
    return raw if lang == "es" else SPIKE_EN.get(raw, raw)


def pick_anti_heal(kb: Dict[str, Any], dmg_class: str) -> str:
    ah = kb["situational_guides"]["anti_heal"]
    if dmg_class == "ap":
        return ah["ap"]
    if dmg_class == "tank":
        return ah["tank"]
    if dmg_class == "ad_carry":
        return ah["ad_carry"]
    return ah["ad_bruiser"]


def pick_anti_shield(kb: Dict[str, Any], dmg_class: str) -> str:
    ash = kb["situational_guides"]["anti_shield"]
    return ash["ap"] if dmg_class == "ap" else ash["ad"]


def pick_anti_tank(kb: Dict[str, Any], dmg_class: str) -> str:
    at = kb["situational_guides"]["anti_tank"]
    if dmg_class == "ap":
        return at["ap"]
    if dmg_class == "ad_carry":
        return at["ad_carry"]
    return at["ad_bruiser"]


def pick_boots(dmg_class: str, lang: str) -> str:
    if lang == "en":
        return {
            "ap": "Boots of Mana (or Plated Steelcaps / Mercury's Treads against heavy AD/CC)",
            "tank": "Plated Steelcaps or Mercury's Treads depending on enemy AD vs CC",
            "ad_carry": "Berserker's Greaves or Gluttonous Greaves",
            "ad_bruiser": "Plated Steelcaps, Mercury's Treads, or Gluttonous Greaves",
            "support": "Ionian Boots of Lucidity or Mercury's Treads",
        }.get(dmg_class, "Plated Steelcaps or Mercury's Treads")
    return {
        "ap": "Botas de maná (o Botas blindadas / Botas de mercurio si hay mucho burst AD o CC)",
        "tank": "Botas blindadas (contra daño físico) o Botas de mercurio (contra CC y AP)",
        "ad_carry": "Grebas de berserker o Grebas voraces para sustain",
        "ad_bruiser": "Botas blindadas, Botas de mercurio o Grebas voraces según el rival",
        "support": "Botas jonias de lucidez o Botas de mercurio",
    }.get(dmg_class, "Botas blindadas o Botas de mercurio")


# ---------------------------------------------------------------------------
# AGENTE 1: COUNTERS & MATCHUPS (0% off-role leakage + multi-turno con Runas)
# ---------------------------------------------------------------------------
def gen_agent_counters(rng: random.Random, kb: Dict[str, Any], lang: str) -> Dict[str, Any]:
    champs = kb["champions"]
    valid = []
    for name, data in champs.items():
        by_lane = data.get("countered_by_by_lane", {})
        for lane, cnts in by_lane.items():
            if len(cnts) >= 2:
                valid.append((name, lane, cnts))
    enemy, lane, counters = rng.choice(valid)
    edata = champs[enemy]
    best = counters[0]
    alts = ", ".join(counters[1:4])
    bdata = champs[best]
    lane_label = rng.choice(LANE_DISPLAY[lang][lane])

    espike = fmt_spike(lang, edata["power_spike"])
    bspike = fmt_spike(lang, bdata["power_spike"])
    etraits = ", ".join(edata.get("traits", [])[:3]) or ("presión constante" if lang == "es" else "steady pressure")
    btraits = ", ".join(bdata.get("traits", [])[:3]) or ("buen duelo" if lang == "es" else "strong dueling")
    b_keystone = bdata.get("runes_parsed", {}).get("keystone", "Conquistador")

    kb_ctx = (
        f"[AGENTE:COUNTERS]\n"
        f"[MATCHUP_WR] Campeón: {enemy} | Línea analizada: {lane} (roles: {'/'.join(edata['roles'])}) "
        f"| Daño: {edata['damage_type']} | Pico de poder: {edata['power_spike']} "
        f"| Rasgos: {etraits} | COUNTERS_DE_{lane.upper()}: {', '.join(counters[:4])}.\n"
        f"[COUNTER_PRINCIPAL] {best} ({lane}): spike={bdata['power_spike']}, rasgos={btraits}, runa_clave={b_keystone}."
    )

    if lang == "es":
        questions = [
            f"¿Cuál es el counter directo de {enemy} en {lane_label}?",
            f"Me cuesta muchísimo jugar contra {enemy} en {lane_label}, ¿con quién le hago counter y cómo le juego?",
            f"El equipo enemigo pickeó {enemy} para {lane_label}. ¿Qué campeón me recomiendas para frenarlo?",
            f"¿Cómo le gano la línea a {enemy} en {lane_label} y cuáles son sus mejores counters?",
        ]
        uq = rng.choice(questions)
        ans = (
            f"¡Excelente pregunta! Jugar contra **{enemy}** en **{lane_label}** puede sentirse muy incómodo porque "
            f"destaca por su *{espike.lower()}* y sus rasgos de {etraits}.\n\n"
            f"### Mejores counters de {enemy} en {lane_label}\n"
            f"- **Counter principal:** **{best}** (es la respuesta más sólida en {lane} gracias a su {btraits} y su *{bspike.lower()}*).\n"
            f"- **Alternativas muy fuertes en {lane}:** **{alts}**.\n\n"
            f"### Cómo jugarle el matchup con {best}\n"
            f"1. **Control de intercambios:** No te quedes peleando a muerte en el momento fuerte de {enemy}. Busca trades cortos y limpios "
            f"justo después de que falle o gaste su habilidad principal de control o daño.\n"
            f"2. **Gestión de oleadas en Wild Rift:** Mantén la oleada controlada cerca de tu zona segura cuando no tengas visión del jungla enemigo, "
            f"y crashea bajo su torre en cuanto logres ventaja para negar oro y sacar placas.\n"
            f"3. **Escalado y objetivo:** Juega alrededor de tu runa clave (**{b_keystone}**) y presiona el mapa cuando alcances tu pico de poder en {lane}.\n\n"
            f"¿Quieres que revisemos ahora las **runas exactas** o la **build de objetos** para **{best}** contra {enemy}?"
        )
    else:
        questions = [
            f"Who is the direct counter to {enemy} in {lane_label}?",
            f"I really struggle against {enemy} in {lane_label}. Who counters them and how do I play the matchup?",
            f"The enemy locked {enemy} for {lane_label}. What champion should I pick to shut them down?",
        ]
        uq = rng.choice(questions)
        ans = (
            f"Great question! Facing **{enemy}** in **{lane_label}** can feel tough because of their *{espike}* "
            f"and strong presence in lane.\n\n"
            f"### Best {lane} Counters for {enemy}\n"
            f"- **Top counter pick:** **{best}** — shines directly in {lane} with a strong *{bspike}*.\n"
            f"- **Other reliable {lane} answers:** **{alts}**.\n\n"
            f"### How to Play the Matchup on {best}\n"
            f"1. **Trade around cooldowns:** Avoid extended fights during {enemy}'s strongest window. Take crisp, short trades "
            f"immediately after they burn their key engage or damage ability.\n"
            f"2. **Wave control in Wild Rift:** Keep waves tidy near your side when the enemy jungler is missing, then crash hard "
            f"once you get priority to deny gold and chip turret plates.\n"
            f"3. **Play to your spike:** Leverage your keystone (**{b_keystone}**) and rotate first to Herald or Dragon fights once you hit your power spike.\n\n"
            f"Would you like to check the exact **rune page** or **item build** for **{best}** into {enemy}?"
        )

    msgs = [
        {"role": "system", "content": get_system_prompt(lang, "COUNTERS")},
        {"role": "user", "content": f"{kb_ctx}\n\n{uq}"},
        {"role": "assistant", "content": ans},
    ]

    # 35% multi-turno: seguimiento de macro/rotación dentro del mismo matchup
    if rng.random() < 0.35:
        if lang == "es":
            fq = f"¿Y qué hago si {enemy} empieza a rotar a otras líneas o me campea su jungla?"
            fa = (
                f"¡Buenísimo que pienses en eso! Hay dos respuestas muy claras según lo que pase:\n\n"
                f"- **Si {enemy} rota a otra línea:** Pingea inmediatamente con señales de peligro, empuja rápido la oleada bajo su torre "
                f"para que pierda súbditos y placas, y solo síguelo si tienes visión segura del río. Así aseguras ventaja de oro garantizada.\n"
                f"- **Si te campea su jungla:** Coloca tu centinela más profundo en el río o arbusto tribal, congela la oleada cerca de tu torre "
                f"y guarda tu movilidad para escapar. Si el jungla rival pierde tiempo sin matarte, tu equipo gana el otro lado del mapa."
            )
        else:
            fq = f"What if {enemy} starts roaming or their jungler camps my lane?"
            fa = (
                f"Awesome follow-up! Here is how to handle both situations cleanly:\n\n"
                f"- **If {enemy} roams:** Ping danger immediately, hard-shove the wave into their turret to deny gold and take plates, "
                f"and only follow if you have safe river vision.\n"
                f"- **If their jungler camps you:** Ward deeper in the river, hold the wave closer to your turret, and hold your escape spell. "
                f"Wasting the enemy jungler's time without dying wins the opposite side of the map for your team!"
            )
        msgs.append({"role": "user", "content": fq})
        msgs.append({"role": "assistant", "content": fa})

    return {"messages": msgs, "lang": lang, "agent": "COUNTERS"}


# ---------------------------------------------------------------------------
# AGENTE 2: RUNAS (CERO objetos en contexto -> 0% confusión)
# ---------------------------------------------------------------------------
def gen_agent_runes(rng: random.Random, kb: Dict[str, Any], lang: str) -> Dict[str, Any]:
    champs = kb["champions"]
    valid = [c for c, d in champs.items() if d.get("runes_parsed", {}).get("keystone")]
    champ = rng.choice(valid)
    cdata = champs[champ]
    rp = cdata["runes_parsed"]
    keystone = rp["keystone"]
    primary = rp["primary"]
    secondary = rp["secondary"]
    roles_str = "/".join(cdata["roles"])
    lane_label = rng.choice(LANE_DISPLAY[lang][cdata["roles"][0]])
    spike = fmt_spike(lang, cdata["power_spike"])

    kb_ctx = (
        f"[AGENTE:RUNAS]\n"
        f"[RUNAS_OFICIALES_WR] Campeón: {champ} ({roles_str}, {cdata['damage_type']}, spike: {cdata['power_spike']})\n"
        f"- Runa Clave (Keystone): {keystone}\n"
        f"- Rama Primaria: {primary}\n"
        f"- Rama Secundaria: {secondary}\n"
        f"[REGLAS_RUNAS_WR] {kb.get('wr_rune_rules', '')[:240]}"
    )

    if lang == "es":
        questions = [
            f"¿Qué runas debo llevar con {champ}?",
            f"¿Cuál es la mejor página de runas para {champ} en {lane_label}?",
            f"Ayúdame con las runas de {champ} en Wild Rift, quiero saber cuál es su runa clave y ramas.",
            f"¿Qué runas me recomiendas para jugar {champ} bien en clasificatoria?",
        ]
        uq = rng.choice(questions)
        ans = (
            f"¡Excelente pregunta! Elegir bien las runas con **{champ}** marca una diferencia enorme desde el minuto 1 en **{lane_label}**.\n\n"
            f"### Página de runas recomendada para {champ}\n"
            f"- **Runa Clave (Keystone):** **{keystone}** — Es la piedra angular de {champ} porque potencia directamente su estilo de combate y su *{spike.lower()}*.\n"
            f"- **Rama Primaria:** **{primary}** — Te da exactamente la sinergia de daño, recuperación o ritmo de pelea que necesita {champ} en intercambios y escaramuzas.\n"
            f"- **Rama Secundaria:** **{secondary}** — Refuerza tu supervivencia o utilidad en la fase de líneas para llegar cómodo al mid game.\n\n"
            f"### Cómo adaptarlas según tu partida\n"
            f"Mantén siempre **{keystone}** como base principal. Si te toca una línea con mucho desgaste a distancia, prioriza una runa secundaria defensiva "
            f"(como **Segundo aire** o **Revestimiento de huesos**); si tienes matchup favorable, conserva tu configuración estándar para castigar cada error.\n\n"
            f"¿Quieres que revisemos también qué **objetos** combinan mejor con estas runas en **{champ}**?"
        )
    else:
        questions = [
            f"What runes should I run on {champ}?",
            f"What is the best Wild Rift rune page for {champ} in {lane_label}?",
            f"Can you explain the best keystone and minor runes for {champ}?",
        ]
        uq = rng.choice(questions)
        ans = (
            f"Great question! Setting up the right rune page on **{champ}** makes a huge difference from level 1 in **{lane_label}**.\n\n"
            f"### Best Wild Rift Rune Page for {champ}\n"
            f"- **Keystone:** **{keystone}** — The core synergy for {champ}, amplifying their *{spike}* and skirmishing power.\n"
            f"- **Primary Tree:** **{primary}** — Gives {champ} consistent combat value in trades and mid-game teamfights.\n"
            f"- **Secondary Tree:** **{secondary}** — Adds crucial lane stability so you can farm cleanly and survive tough trades.\n\n"
            f"### When to Adapt Your Secondary Rune\n"
            f"Keep **{keystone}** locked in as your main keystone. Against heavy poke lanes, leaning into defensive sustain in your secondary slot "
            f"helps you stay healthy; against favorable matchups, stick with this standard setup to snowball your lead.\n\n"
            f"Would you like to look at the core **item build** for **{champ}** next?"
        )

    return {
        "messages": [
            {"role": "system", "content": get_system_prompt(lang, "RUNAS")},
            {"role": "user", "content": f"{kb_ctx}\n\n{uq}"},
            {"role": "assistant", "content": ans},
        ],
        "lang": lang,
        "agent": "RUNAS",
    }


# ---------------------------------------------------------------------------
# AGENTE 3: BUILDS & OBJETOS (Filtrado estricto por damage_class)
# ---------------------------------------------------------------------------
def gen_agent_builds(rng: random.Random, kb: Dict[str, Any], lang: str) -> Dict[str, Any]:
    champs = kb["champions"]
    valid = [c for c, d in champs.items() if len(d.get("core_items", [])) >= 3]
    champ = rng.choice(valid)
    cdata = champs[champ]
    dmg_class = cdata.get("damage_class", "ad_bruiser")
    core = cdata["core_items"][:3]
    roles_str = "/".join(cdata["roles"])
    lane_label = rng.choice(LANE_DISPLAY[lang][cdata["roles"][0]])
    boots = pick_boots(dmg_class, lang)

    sit_type = rng.choice(["anti_heal", "anti_shield", "anti_tank"])
    if sit_type == "anti_heal":
        sit_item = pick_anti_heal(kb, dmg_class)
        sit_reason_es = "curación fuerte (como Darius, Aatrox, Warwick o Soraka)"
        sit_reason_en = "heavy healing (like Darius, Aatrox, Warwick, or Soraka)"
    elif sit_type == "anti_shield":
        sit_item = pick_anti_shield(kb, dmg_class)
        sit_reason_es = "escudos grandes (como Sett, Lulu, Seraphine o Mordekaiser)"
        sit_reason_en = "heavy shields (like Sett, Lulu, Seraphine, or Mordekaiser)"
    else:
        sit_item = pick_anti_tank(kb, dmg_class)
        sit_reason_es = "2 o más tanques con mucha vida y armadura"
        sit_reason_en = "2 or more high-HP/armor tanks"

    kb_ctx = (
        f"[AGENTE:BUILDS]\n"
        f"[OBJETOS_OFICIALES_WR] Campeón: {champ} ({roles_str}, {cdata['damage_type']}, clase: {dmg_class}, spike: {cdata['power_spike']})\n"
        f"- Objetos núcleo: {', '.join(core)}\n"
        f"- Situacional recomendado ({sit_type} para {dmg_class}): {sit_item}\n"
        f"[REGLAS_TIENDA_WR] En Wild Rift actual, Reloj de arena de Zhonya y Cimitarra mercurial son objetos completos (no encantamientos); las botas evolucionan a Nivel 3."
    )

    if lang == "es":
        questions = [
            f"¿Qué build de objetos debo armar con {champ} en {lane_label}?",
            f"¿Cuáles son los mejores objetos para {champ} y qué compro si el rival tiene {sit_reason_es}?",
            f"Ayúdame con la build completa y botas de {champ} en Wild Rift.",
        ]
        uq = rng.choice(questions)
        ans = (
            f"¡Buenísima pregunta! Con **{champ}** en **{lane_label}** ({cdata['damage_type']}), armar bien tu orden de objetos "
            f"acelera muchísimo tu pico de poder.\n\n"
            f"### Build núcleo recomendada para {champ}\n"
            f"1. **Primer objeto:** **{core[0]}** — Es tu mayor salto de daño y presencia en intercambios tempranos.\n"
            f"2. **Segundo objeto:** **{core[1]}** — Consolida tu mid game para peleas de Dragón y Heraldo.\n"
            f"3. **Tercer objeto:** **{core[2]}** — Te da la consistencia necesaria para duelos largos y teamfights.\n"
            f"- **Botas (Nivel 3):** **{boots}**.\n\n"
            f"### Ajuste situacional clave\n"
            f"Si en la partida hay **{sit_reason_es}**, adapta tu build acorde a tu tipo de daño comprando **{sit_item}** "
            f"(puedes comprar el componente intermedio temprano sin retrasar demasiado tu primer objeto completo).\n\n"
            f"¿Quieres que revisemos también la **página de runas** para **{champ}** o cómo armarte contra un rival específico?"
        )
    else:
        questions = [
            f"What item build should I go on {champ} in {lane_label}?",
            f"What are the best core items for {champ}, and what do I buy against {sit_reason_en}?",
            f"Help me with the full item build and boots for {champ} in Wild Rift.",
        ]
        uq = rng.choice(questions)
        ans = (
            f"Great question! On **{champ}** in **{lane_label}**, hitting the right item sequence maximizes your power spikes.\n\n"
            f"### Core Item Build for {champ}\n"
            f"1. **First item:** **{core[0]}** — Your biggest early combat spike for winning lane trades.\n"
            f"2. **Second item:** **{core[1]}** — Locks in your mid-game strength for first Dragon and Rift Herald fights.\n"
            f"3. **Third item:** **{core[2]}** — Gives you the scaling and durability needed to carry teamfights.\n"
            f"- **Tier 3 Boots:** **{boots}**.\n\n"
            f"### Key Situational Adaptation\n"
            f"Whenever the enemy draft has **{sit_reason_en}**, adapt to your damage profile with **{sit_item}**. "
            f"Grabbing an early component if needed stops their momentum without ruining your core build.\n\n"
            f"Want to check the matching **rune page** for **{champ}** as well?"
        )

    return {
        "messages": [
            {"role": "system", "content": get_system_prompt(lang, "BUILDS")},
            {"role": "user", "content": f"{kb_ctx}\n\n{uq}"},
            {"role": "assistant", "content": ans},
        ],
        "lang": lang,
        "agent": "BUILDS",
    }


# ---------------------------------------------------------------------------
# AGENTE 4: ESTADÍSTICAS, PERFIL & CAPTURAS
# ---------------------------------------------------------------------------
def gen_agent_stats(rng: random.Random, kb: Dict[str, Any], lang: str) -> Dict[str, Any]:
    champs = kb["champions"]
    scenario = rng.choice(["pool", "gold_graph", "rune_stats", "item_history"])
    rank = rng.choice(RANKS[lang])

    if scenario == "pool":
        lane = rng.choice(["Baron", "Jungle", "Mid", "Dragon", "Support"])
        lane_champs = [c for c, d in champs.items() if lane in d["roles"]]
        c1, c2, c_bad = rng.sample(lane_champs, k=3)
        g1, wr1 = rng.randint(40, 120), round(rng.uniform(54.0, 62.0), 1)
        g2, wr2 = rng.randint(25, 70), round(rng.uniform(53.5, 61.0), 1)
        gb, wrb = rng.randint(18, 45), round(rng.uniform(36.0, 44.5), 1)
        payload = json.dumps({
            "screen": "mastered_champions", "rank": rank, "lane": lane,
            "champions": [
                {"name": c1, "games": g1, "wr": wr1},
                {"name": c2, "games": g2, "wr": wr2},
                {"name": c_bad, "games": gb, "wr": wrb},
            ],
        }, ensure_ascii=False)
        kb_ctx = (
            f"[AGENTE:ESTADISTICAS]\n"
            f"[POOL_REF] {kb['macro_pillars']['champion_pool']}\n"
            f"[SCREENSHOT_DATA] {payload}"
        )
        if lang == "es":
            uq = "Te paso mis campeones masterizados, ¿qué debo ajustar para subir más rápido de rango?"
            ans = (
                f"¡Me encanta que analices tu champion pool, ahí es donde más rápido se sube en **{rank}**!\n\n"
                f"### Lo que ya estás haciendo genial\n"
                f"- Tus números en **{lane}** con **{c1}** ({wr1}% en {g1} partidas) y **{c2}** ({wr2}% en {g2} partidas) son buenísimos. "
                f"Claramente ya entiendes sus límites, sus tiempos de pelea y cómo cerrar partidas con ellos.\n\n"
                f"### Qué te está frenando\n"
                f"- **{c_bad}** ({wrb}% en {gb} partidas) te está restando exactamente las marcas que ganas con tus dos mains. "
                f"No significa que no puedas jugarlo, solo que todavía necesita rodaje fuera de clasificatoria.\n\n"
                f"### Mini-misión para subir esta semana\n"
                f"1. Cierra tu pool de ranked exclusivamente a **{c1}** y **{c2}** durante tus próximas 15 partidas.\n"
                f"2. Practica **{c_bad}** en normales sin presión hasta dominar su fase de líneas.\n\n"
                f"¿Con cuál de tus dos mains te sientes más cómodo cuando te toca elegir primero en el draft?"
            )
        else:
            uq = "Here are my mastered champions—what should I adjust to climb faster?"
            ans = (
                f"Love that you're reviewing your champion pool—this is honestly the fastest way to climb out of **{rank}**!\n\n"
                f"### What You're Already Doing Great\n"
                f"- Your results in **{lane}** on **{c1}** ({wr1}% over {g1} games) and **{c2}** ({wr2}% over {g2} games) are rock solid. "
                f"You clearly understand their spikes and carry conditions.\n\n"
                f"### What's Holding Your Climb Back\n"
                f"- **{c_bad}** ({wrb}% over {gb} games) is quietly eating the marks your mains earn. "
                f"Nothing wrong with enjoying the champ—it just needs more reps outside ranked.\n\n"
                f"### Next-Week Mini-Mission\n"
                f"1. Lock your ranked pool strictly to **{c1}** and **{c2}** for your next 15 games.\n"
                f"2. Polish **{c_bad}** stress-free in normals until lane phase feels automatic.\n\n"
                f"Which of your two mains feels best when you have to blind-pick?"
            )

    elif scenario == "gold_graph":
        champ = rng.choice(list(champs.keys()))
        lead = rng.choice(["+3.5k", "+4.0k", "+4.5k"])
        payload = json.dumps({
            "screen": "gold_graph", "result": "DEFEAT", "champion": champ,
            "max_gold_lead": lead, "peak_min": "12:15", "end_min": "19:30",
        }, ensure_ascii=False)
        kb_ctx = (
            f"[AGENTE:ESTADISTICAS]\n"
            f"[MACRO_REF] {kb['macro_pillars']['cerrar_ventaja']}\n"
            f"[SCREENSHOT_DATA] {payload}"
        )
        if lang == "es":
            uq = "Mira mi gráfica de oro, íbamos ganando clarísimo y nos remontaron. ¿Qué hicimos mal?"
            ans = (
                f"¡Cómo duelen esas partidas, pero tranquilo que tienen una lectura súper clara!\n\n"
                f"### Tu gran fortaleza aquí\n"
                f"- Sacar **{lead} de ventaja al minuto 12:15** con **{champ}** demuestra que tu fase de líneas y tu early game están por encima de tu rango actual.\n\n"
                f"### Dónde se escapó la partida\n"
                f"- En Wild Rift, cuando vas +3k arriba y peleas en zonas sin visión o sin oleadas empujadas, un solo error regala *shutdowns* enormes "
                f"y le devuelve al rival el tiempo de Barón o Dragón Anciano.\n\n"
                f"### Mini-misión para cerrar partidas\n"
                f"1. Con ventaja clara, **empuja dos líneas primero** antes de acercarte al objetivo.\n"
                f"2. Limpia la visión del Barón/Dragón y obliga al enemigo a entrar a ciegas en lugar de forzar tú debajo de sus torres.\n\n"
                f"¿Sentiste que en esa partida tu equipo buscó peleas en mid sin empujar laterales?"
            )
        else:
            uq = "Look at my gold graph—we had a massive lead and still got comebacked. What went wrong?"
            ans = (
                f"Those losses sting the most, but the fix is super clear once you see the pattern!\n\n"
                f"### What Went Really Well\n"
                f"- Building a **{lead} gold lead by 12:15** on **{champ}** proves your laning and early tempo are genuinely strong.\n\n"
                f"### Why the Lead Slipped\n"
                f"- In Wild Rift, taking messy fights without vision or pushed side waves hands over big shutdown bounties and opens Baron or Elder for the enemy.\n\n"
                f"### Closing-Out Mini-Mission\n"
                f"1. When +3k ahead, **shove two waves first** before grouping around an objective.\n"
                f"2. Clear Baron/Dragon vision and force the enemy to face-check instead of diving under their turrets.\n\n"
                f"Did it feel like fights broke out mid before side lanes were pushed?"
            )

    elif scenario == "rune_stats":
        champ = rng.choice(list(champs.keys()))
        rp = champs[champ]["runes_parsed"]
        payload = json.dumps({
            "screen": "rune_stats", "result": "DEFEAT", "champion": champ,
            "unused_rune": "Hextello / Hexflash", "total_uses": 0, "keystone_dmg": rng.randint(1200, 2600),
        }, ensure_ascii=False)
        kb_ctx = (
            f"[AGENTE:ESTADISTICAS]\n"
            f"[CAMPEON_REF] {champ} | Runas: {rp['full']}.\n"
            f"[SCREENSHOT_DATA] {payload}"
        )
        if lang == "es":
            uq = "Te paso mi pestaña de estadísticas de runas de la última partida, ¿las aproveché bien?"
            ans = (
                f"¡Excelente hábito revisar la pestaña de runas! Casi nadie se fija en esto y te da ventaja gratis.\n\n"
                f"### Lo positivo\n"
                f"- Tu runa clave (**{rp['keystone']}**) con **{champ}** sí aportó buen valor en combate, lo que significa que estás participando bien en las peleas.\n\n"
                f"### Ajuste inmediato que te da poder gratis\n"
                f"- Llevaste **Hextello (Hexflash)** y terminó con **0 usos totales**. Eso equivale a jugar toda la partida con una runa menos.\n"
                f"- Cámbiala por una runa pasiva que se active sola según la página recomendada de **{champ}** (**{rp['secondary']}**).\n\n"
                f"### Mini-misión\n"
                f"Antes de entrar a tu siguiente partida, actualiza esa runa menor y revisa el daño o aguante extra al final del juego. ¿Revisamos también tus objetos?"
            )
        else:
            uq = "Here's my rune stats tab from last game—did I get good value out of my runes?"
            ans = (
                f"Awesome habit checking your rune tab—barely anyone reviews this and it's free MMR!\n\n"
                f"### What Worked Well\n"
                f"- Your keystone (**{rp['keystone']}**) on **{champ}** delivered solid combat value, showing good fight uptime.\n\n"
                f"### Easy Upgrade for Free Stats\n"
                f"- **Hexflash** finished with **0 total uses**, which means you essentially played down a rune all game.\n"
                f"- Swap it for a passive minor rune from **{champ}**'s verified setup (**{rp['secondary']}**) so you get automatic value from minute 1.\n\n"
                f"### Next-Game Mini-Mission\n"
                f"Update that minor rune slot before queuing and compare your post-game rune numbers. Want to check your item build from that match too?"
            )

    else:  # item_history
        champ = rng.choice(list(champs.keys()))
        cdata = champs[champ]
        dmg_class = cdata.get("damage_class", "ad_bruiser")
        healer = rng.choice(["Warwick", "Aatrox", "Soraka", "Dr. Mundo", "Vladimir", "Darius"])
        ah_item = pick_anti_heal(kb, dmg_class)
        payload = json.dumps({
            "screen": "item_history", "result": "DEFEAT", "champion": champ,
            "enemy_threat": f"{healer} (heavy healing)", "alert": "missing_anti_heal",
        }, ensure_ascii=False)
        kb_ctx = (
            f"[AGENTE:ESTADISTICAS]\n"
            f"[CAMPEON_REF] {champ} ({cdata['damage_type']}, clase: {dmg_class}) | Objetos: {', '.join(cdata['core_items'][:3])}.\n"
            f"- Anti-heal correcto para {dmg_class}: {ah_item}\n"
            f"[SCREENSHOT_DATA] {payload}"
        )
        if lang == "es":
            uq = "Te paso mi historial de objetos, sentía que no podíamos bajar al equipo enemigo. ¿Fallé en la build?"
            ans = (
                f"¡Muy bien por revisar tus compras después de la partida! Vamos a ver qué pasó con tu build.\n\n"
                f"### Lo que hiciste bien\n"
                f"- Tu núcleo de objetos con **{champ}** está muy bien encaminado y encaja perfecto con tu rol.\n\n"
                f"### El ajuste situacional que faltó\n"
                f"- El enemigo tenía a **{healer}**, que genera muchísima curación en peleas largas, y faltaron **Heridas Graves (cortacuras)**.\n"
                f"- Como **{champ}** es de tipo **{cdata['damage_type']}**, la compra ideal aquí es **{ah_item}** (no hace falta terminar el ítem entero de inmediato; el componente temprano ya frena su curación).\n\n"
                f"### Mini-misión\n"
                f"En tu próxima partida contra curaciones fuertes, compra tu componente de Heridas Graves justo después de tu primer objeto o botas. ¡Vas a notar cómo caen rapidísimo!"
            )
        else:
            uq = "Here's my item history—we couldn't kill their team at all. Did I mess up my build?"
            ans = (
                f"Great job reviewing your item history after the match!\n\n"
                f"### What Looked Solid\n"
                f"- Your core build path on **{champ}** makes total sense for your champion's power spikes.\n\n"
                f"### The Missing Situational Tweak\n"
                f"- **{healer}** was healing through your team's damage, and you were missing **Grievous Wounds (anti-heal)**.\n"
                f"- Matching **{champ}**'s damage profile, your best counter-buy is **{ah_item}**—grabbing the cheap component early shuts down sustain immediately without delaying your core.\n\n"
                f"### Next-Game Mini-Mission\n"
                f"Whenever you spot heavy healers in loading screen, plan to pick up your anti-heal component right after your first item or boots!"
            )

    return {
        "messages": [
            {"role": "system", "content": get_system_prompt(lang, "ESTADISTICAS")},
            {"role": "user", "content": f"{kb_ctx}\n\n{uq}"},
            {"role": "assistant", "content": ans},
        ],
        "lang": lang,
        "agent": "ESTADISTICAS",
    }


# ---------------------------------------------------------------------------
# AGENTE 5: MACRO & MENTALIDAD
# ---------------------------------------------------------------------------
def gen_agent_macro(rng: random.Random, kb: Dict[str, Any], lang: str) -> Dict[str, Any]:
    topic = rng.choice(["waves", "objectives", "tilt", "deaths"])
    rank = rng.choice(RANKS[lang])

    if topic == "waves":
        kb_ctx = f"[AGENTE:COACH]\n[MACRO_OLEADAS] {kb['macro_pillars']['oleadas_wr']}"
        if lang == "es":
            uq = "¿Cómo puedo mejorar mi control de oleadas y farmeo en Wild Rift para sacar ventaja sin depender de kills?"
            ans = (
                f"¡Esta es una de las habilidades que más rápido te hace subir de rango en Wild Rift!\n\n"
                f"### 3 reglas clave de oleadas en Wild Rift\n"
                f"1. **Crashea antes de volver a base o rotar:** Como las oleadas en Wild Rift llegan mucho más rápido que en PC, "
                f"siempre empuja la oleada completa hasta la torre enemiga antes de hacer recall o bajar al río. Así no pierdes oro ni regalas placas.\n"
                f"2. **Congela cuando vas por delante o temes un gank:** Si solo das el último golpe (last-hit) cerca de tu torre, "
                f"obligas al rival a adelantarse y quedar expuesto a tu jungla.\n"
                f"3. **No persigas kills arriesgadas:** Dos oleadas bien farmeadas + una placa equivalen prácticamente al oro de una kill, sin riesgo de morir.\n\n"
                f"### Mini-misión\n"
                f"En tu próxima partida, revisa el minimapa antes de cada oleada y hazte la pregunta: *¿empujo para rotar o congelo para farmear seguro?* ¿En qué línea juegas más?"
            )
        else:
            uq = "How can I improve my wave management and farming in Wild Rift without relying on risky kills?"
            ans = (
                f"Wave management is honestly one of the fastest ways to climb consistently in Wild Rift!\n\n"
                f"### 3 Core Wild Rift Wave Rules\n"
                f"1. **Crash before recalling or roaming:** Waves arrive much faster in Wild Rift than PC. Always shove the wave fully under the enemy turret "
                f"before backing or moving to river so you never drop gold or turret plates.\n"
                f"2. **Freeze when ahead or expecting a gank:** Last-hitting near your own turret forces the enemy to overextend and sets up easy ganks for your jungler.\n"
                f"3. **Respect guaranteed gold:** Two clean waves plus a turret plate equal roughly a kill's worth of gold with zero risk.\n\n"
                f"### Next-Game Mini-Mission\n"
                f"Before each wave hits, ask yourself: *Should I shove to rotate, or hold to farm safely?* Which lane do you main?"
            )

    elif topic == "objectives":
        kb_ctx = f"[AGENTE:COACH]\n[MACRO_OBJETIVOS] {kb['macro_pillars']['objetivos']}"
        if lang == "es":
            uq = "¿Qué conviene priorizar primero en Wild Rift: el primer Heraldo de la Grieta o el primer Dragón?"
            ans = (
                f"¡Tremenda pregunta de macro! En Wild Rift, saber leer el primer objetivo suele decidir el ritmo de toda la partida.\n\n"
                f"### Cuándo priorizar el Heraldo de la Grieta\n"
                f"- El primer **Heraldo** suele dar más oro inmediato porque rompe placas y abre la torre central o lateral, "
                f"dándote control del mapa temprano. Priorízalo siempre que tu Top y Mid tengan prioridad de línea.\n\n"
                f"### Cuándo priorizar el Dragón (o hacer intercambio cruzado)\n"
                f"- Si tu carril de Dragón tiene ventaja y visión, puedes asegurar el Dragón sin riesgo.\n"
                f"- **Regla de oro:** Si ves al jungla enemigo haciendo un objetivo en el lado opuesto del mapa y no llegas a tiempo, "
                f"**no regales kills tardías**; intercambia inmediatamente tomando el objetivo contrario o llevándote una torre.\n\n"
                f"¿Sueles jugar jungla o alguna línea lateral para ayudarte a coordinar mejor esos tiempos?"
            )
        else:
            uq = "In Wild Rift, should we prioritize the first Rift Herald or the first Dragon?"
            ans = (
                f"Awesome macro question! Reading the first objective sets the tempo for the entire mid game in Wild Rift.\n\n"
                f"### When to Prioritize Rift Herald\n"
                f"- First **Rift Herald** usually generates more immediate gold through turret plates and opens mid/side map control early. "
                f"Go for it whenever your Baron and Mid laners have wave priority.\n\n"
                f"### When to Take Dragon (or Cross-Map Trade)\n"
                f"- Take Dragon cleanly when your Dragon lane has push priority and river vision.\n"
                f"- **Golden rule:** If the enemy jungler starts an objective on the opposite side and you're late, don't trickle in and die—immediately trade for the opposite objective or turret plates.\n\n"
                f"Do you main jungle or a side lane? I can tailor the exact setup timers for your role!"
            )

    elif topic == "deaths":
        kb_ctx = f"[AGENTE:COACH]\n[MACRO_CONSISTENCIA] {kb['macro_pillars']['muertes_y_oro']}"
        if lang == "es":
            uq = "Siento que aunque saque kills, muero demasiado en mid y late game y termino perdiendo. ¿Cómo lo corrijo?"
            ans = (
                f"¡Qué bueno que identifiques eso! Reducir tus muertes de mid/late game es el cambio más rentable para subir de rango.\n\n"
                f"### Por qué pesan tanto esas muertes\n"
                f"- En Wild Rift, morir a partir del minuto 12 no solo da oro al rival: te deja fuera del mapa justo cuando nacen Dragón o Barón, "
                f"y pierdes 2 o 3 oleadas completas de farm.\n\n"
                f"### 3 hábitos sencillos para morir menos\n"
                f"1. **No entres a arbustos sin visión:** Si no ves al menos a 3 enemigos en el minimapa, asume que están esperándote.\n"
                f"2. **Valora sobrevivir con 20% de vida:** Volver a base vivo y defender la siguiente oleada vale mucho más que intercambiar 1 por 1.\n"
                f"3. **Espera al iniciador:** Deja que tu frontline reciba el primer CC importante antes de comprometer tu movilidad.\n\n"
                f"### Mini-misión\n"
                f"Ponte como meta terminar tus próximas 3 partidas con **máximo 4 muertes**. ¡Vas a notar cuánto más fácil se vuelve carrear!"
            )
        else:
            uq = "Even when I get kills, I die too much in mid/late game and lose. How do I fix this?"
            ans = (
                f"Huge self-awareness catching that! Cutting mid/late deaths is one of the highest-impact habits for climbing.\n\n"
                f"### Why Mid/Late Deaths Hurt So Much\n"
                f"- Dying after minute 12 gives the enemy gold plus free Dragon/Baron control while you're stuck on a grey screen missing waves.\n\n"
                f"### 3 Simple Habits to Die Less\n"
                f"1. **Never face-check dark brushes:** If fewer than 3 enemies show on the minimap, assume they are waiting for you.\n"
                f"2. **Surviving at 20% HP is a win:** Backing alive beats trading 1-for-1 almost every time when you're carrying.\n"
                f"3. **Wait out key enemy CC:** Let your frontline absorb the first engage before committing your dash.\n\n"
                f"### Next-Game Mini-Mission\n"
                f"Aim to finish your next 3 games with **4 or fewer deaths**—you'll immediately feel how much easier it is to close games!"
            )

    else:  # tilt
        streak = rng.randint(3, 6)
        kb_ctx = f"[AGENTE:COACH]\n[MACRO_CONSISTENCIA] {kb['macro_pillars']['muertes_y_oro']}"
        if lang == "es":
            uq = f"Llevo {streak} derrotas seguidas en {rank}, siento que hoy juego horrible y ya me quiero rendir."
            ans = (
                f"Hey, respira hondo un momento 💙. **Una mala racha jamás borra lo buen jugador que eres** — si llegaste a **{rank}**, "
                f"el nivel ya lo demostraste, y hasta jugadores de Challenger pasan por rachas de {streak} derrotas cuando juegan cansados.\n\n"
                f"### Por qué pasa esto\n"
                f"Cuando entra la frustración, empezamos a jugar en piloto automático, forzando peleas para recuperar rápido lo perdido y tomando riesgos que normalmente evitaríamos.\n\n"
                f"### Plan de reset de amigo\n"
                f"1. **Pausa real de 15 minutos:** Toma agua, aléjate de la pantalla y corta la inercia mental.\n"
                f"2. **Cero presión de rango:** Al volver, olvídate de las marcas y enfócate únicamente en **farmear limpio y no morir los primeros 5 minutos**.\n"
                f"3. **Revisamos juntos:** Cuando quieras, mándame una captura de tu última partida y buscamos 1 solo ajuste concreto sin juzgar.\n\n"
                f"¡Ánimo, crack! ¿Con qué campeón te diviertes más cuando quieres recuperar confianza?"
            )
        else:
            uq = f"I'm on a {streak}-game losing streak in {rank} and feel like I'm playing terribly today."
            ans = (
                f"Hey, take a quick breath 💙. **A rough streak never erases your real skill**—you earned **{rank}** for a reason, "
                f"and even Challenger players hit {streak}-game skids when tired or frustrated.\n\n"
                f"### Why Losing Streaks Snowball\n"
                f"Tilt pushes us onto autopilot: we force coin-flip fights trying to win back marks faster instead of playing our normal disciplined game.\n\n"
                f"### Friend-to-Friend Reset Plan\n"
                f"1. **Take a real 15-minute break:** Grab some water and step away from the screen.\n"
                f"2. **Forget rank for one game:** Focus purely on **clean farming and zero deaths in the first 5 minutes**.\n"
                f"3. **Review together:** Whenever you're ready, drop a screenshot of your last game and we'll find one simple tweak—zero judgment.\n\n"
                f"Which comfort champion makes the game feel fun again for you?"
            )

    return {
        "messages": [
            {"role": "system", "content": get_system_prompt(lang, "COACH")},
            {"role": "user", "content": f"{kb_ctx}\n\n{uq}"},
            {"role": "assistant", "content": ans},
        ],
        "lang": lang,
        "agent": "COACH",
    }


# ---------------------------------------------------------------------------
# DPO V3 ANTI-CONFUSIÓN (Runas vs Objetos, Roles por Línea, Daño AD/AP, Calidez)
# ---------------------------------------------------------------------------
def gen_dpo_pairs_v3(rng: random.Random, kb: Dict[str, Any], lang: str, count: int = 600) -> List[Dict[str, str]]:
    pairs: List[Dict[str, str]] = []
    champs = kb["champions"]
    champ_names = list(champs.keys())

    baron_champs = [c for c, d in champs.items() if "Baron" in d["roles"] and d.get("countered_by_by_lane", {}).get("Baron")]
    jungle_only = [c for c, d in champs.items() if d["roles"] == ["Jungle"]]
    ad_champs = [c for c, d in champs.items() if d.get("damage_class") in ("ad_bruiser", "ad_carry") and len(d.get("core_items", [])) >= 2]

    for i in range(count):
        kind = ["rune_vs_item", "lane_counter", "damage_build", "tone_depth"][i % 4]

        if kind == "rune_vs_item":
            c = rng.choice(ad_champs)
            cd = champs[c]
            rp = cd["runes_parsed"]
            sys_p = get_system_prompt(lang, "RUNAS")
            ctx = (
                f"[AGENTE:RUNAS]\n[RUNAS_OFICIALES_WR] Campeón: {c} ({'/'.join(cd['roles'])}, {cd['damage_type']})\n"
                f"- Runa Clave (Keystone): {rp['keystone']}\n- Rama Primaria: {rp['primary']}\n- Rama Secundaria: {rp['secondary']}"
            )
            if lang == "es":
                u = f"{ctx}\n\n¿Qué runas debo llevar con {c}?"
                ch = (
                    f"¡Excelente pregunta! Para **{c}** en Wild Rift, tu página de runas recomendada es:\n\n"
                    f"- **Runa Clave:** **{rp['keystone']}**\n"
                    f"- **Rama Primaria:** **{rp['primary']}**\n"
                    f"- **Rama Secundaria:** **{rp['secondary']}**\n\n"
                    f"**{rp['keystone']}** potencia al máximo los intercambios de {c}, mientras que las runas menores te dan estabilidad "
                    f"en fase de líneas y mejor escalado. ¿Quieres que también veamos su build de objetos?"
                )
                rj = (
                    f"Sus runas fundamentales son **{cd['core_items'][0]}** y **{cd['core_items'][1]}** "
                    f"(y también rinden bien Llamada del verdugo y Orbe del olvido)."
                )
            else:
                u = f"{ctx}\n\nWhat runes should I take on {c}?"
                ch = (
                    f"Great question! Here is the verified Wild Rift rune page for **{c}**:\n\n"
                    f"- **Keystone:** **{rp['keystone']}**\n"
                    f"- **Primary Tree:** **{rp['primary']}**\n"
                    f"- **Secondary Tree:** **{rp['secondary']}**\n\n"
                    f"**{rp['keystone']}** amplifies {c}'s trading and skirmish power, while the minor runes keep your laning consistent. "
                    f"Want to check {c}'s core item build next?"
                )
                rj = f"The best runes for {c} are **{cd['core_items'][0]}** and **{cd['core_items'][1]}**."

        elif kind == "lane_counter":
            enemy = rng.choice(baron_champs)
            ed = champs[enemy]
            cnts = ed["countered_by_by_lane"]["Baron"][:3]
            wrong_jg = rng.choice(jungle_only)
            sys_p = get_system_prompt(lang, "COUNTERS")
            ctx = (
                f"[AGENTE:COUNTERS]\n[MATCHUP_WR] Campeón: {enemy} | Línea analizada: Baron "
                f"| COUNTERS_DE_BARON: {', '.join(cnts)}."
            )
            if lang == "es":
                u = f"{ctx}\n\n¿Cuál es el counter directo de {enemy} en la Top?"
                ch = (
                    f"¡Buenísima pregunta! Para frenar a **{enemy}** en la **línea de Barón (Top)**, tu mejor counter directo es **{cnts[0]}** "
                    f"(y también funcionan muy bien en Top **{', '.join(cnts[1:])}**).\n\n"
                    f"Con **{cnts[0]}**, respeta el momento fuerte de {enemy}, busca intercambios cortos cuando gaste su habilidad clave "
                    f"y mantén el control de las oleadas. ¿Quieres ver las runas para **{cnts[0]}**?"
                )
                rj = f"La respuesta clave en la top contra {enemy} es **{wrong_jg}** (y también {cnts[0]}). Pickea {wrong_jg} y juega tranquilo."
            else:
                u = f"{ctx}\n\nWho is the direct counter to {enemy} in Top lane?"
                ch = (
                    f"Great question! Your strongest **Baron/Top lane** counter into **{enemy}** is **{cnts[0]}** "
                    f"(with **{', '.join(cnts[1:])}** also performing well in Top).\n\n"
                    f"On **{cnts[0]}**, respect {enemy}'s spike, punish their main cooldown with short trades, and keep wave control. "
                    f"Want to check runes for **{cnts[0]}**?"
                )
                rj = f"Pick **{wrong_jg}** in Top lane to beat {enemy}."

        elif kind == "damage_build":
            c = rng.choice(ad_champs)
            cd = champs[c]
            ah = pick_anti_heal(kb, cd["damage_class"])
            sys_p = get_system_prompt(lang, "BUILDS")
            ctx = (
                f"[AGENTE:BUILDS]\n[OBJETOS_OFICIALES_WR] Campeón: {c} ({cd['damage_type']}, clase: {cd['damage_class']})\n"
                f"- Objetos núcleo: {', '.join(cd['core_items'][:3])}\n- Situacional Anti-curas: {ah}"
            )
            if lang == "es":
                u = f"{ctx}\n\n¿Qué objetos y cortacuras debo armar con {c}?"
                ch = (
                    f"Con **{c}** ({cd['damage_type']}), tu núcleo principal es **{cd['core_items'][0]}**, **{cd['core_items'][1]}** "
                    f"y **{cd['core_items'][2] if len(cd['core_items']) > 2 else cd['core_items'][0]}**.\n\n"
                    f"Si necesitas **Heridas Graves (cortacuras)** contra enemigos que se curan mucho, compra **{ah}** porque encaja con tu daño físico "
                    f"y te permite cortar su curación desde temprano sin desperdiciar oro en estadísticas mágicas."
                )
                rj = f"Con {c} arma {cd['core_items'][0]} y para cortacuras compra Orbe del olvido o Morellonomicón."
            else:
                u = f"{ctx}\n\nWhat items and anti-heal should I build on {c}?"
                ch = (
                    f"On **{c}**, your core build is **{cd['core_items'][0]}** and **{cd['core_items'][1]}**. "
                    f"When facing heavy healing, match your physical damage profile with **{ah}** instead of wasting gold on AP items."
                )
                rj = f"Build {cd['core_items'][0]} and Oblivion Orb / Morellonomicon for anti-heal on {c}."

        else:  # tone_depth
            c = rng.choice(champ_names)
            sys_p = get_system_prompt(lang, "COACH")
            if lang == "es":
                u = f"[AGENTE:COACH]\n\nPerdí 4 seguidas con {c}, siento que soy malísimo."
                ch = (
                    f"Hey, tranquilo 💙. Una racha de 4 derrotas le pasa hasta a jugadores de Challenger y **no borra tu nivel con {c}**.\n\n"
                    f"Date una pausa de 15 minutos, toma agua y cuando vuelvas enfócate solo en un early tranquilo farmeando bien tus oleadas "
                    f"sin forzar peleas innecesarias. Si quieres, mándame una captura de tu última partida y la analizamos juntos sin presión."
                )
                rj = f"Si pierdes 4 seguidas con {c} estás jugando mal. Deja de jugar ranked."
            else:
                u = f"[AGENTE:COACH]\n\nI lost 4 in a row on {c}, I feel terrible."
                ch = (
                    f"Hey, breathe 💙. A 4-game skid happens even to Challenger players and **doesn't erase your skill on {c}**.\n\n"
                    f"Take a 15-minute reset, grab some water, and next game focus purely on clean early farming without forcing risky fights. "
                    f"Drop a screenshot whenever you want to review together!"
                )
                rj = f"Losing 4 in a row on {c} means you're playing poorly. Stop queuing ranked."

        pairs.append({
            "prompt": f"<|im_start|>system\n{sys_p}<|im_end|>\n<|im_start|>user\n{u}<|im_end|>\n<|im_start|>assistant\n",
            "chosen": ch + "<|im_end|>",
            "rejected": rj + "<|im_end|>",
            "lang": lang,
            "kind": kind,
        })

    rng.shuffle(pairs)
    return pairs


def write_jsonl(path: Path, rows: List[Dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description="Generador V3 Multi-Agente para Aureon Coach")
    parser.add_argument("--langs", nargs="+", default=DEFAULT_LANGS, help="Idiomas a generar (ej: es en)")
    args = parser.parse_args()

    rng = random.Random(20261213)
    kb = load_kb()

    for lang in args.langs:
        if lang not in ("es", "en"):
            print(f"Idioma '{lang}' omitido (V3 soporta primero 'es' y 'en').")
            continue

        bucket: List[Dict[str, Any]] = []
        # 2,750 conversaciones por idioma -> 2,500 train + 250 val (balanceado en los 5 agentes)
        for _ in range(650):
            bucket.append(gen_agent_counters(rng, kb, lang))
        for _ in range(600):
            bucket.append(gen_agent_runes(rng, kb, lang))
        for _ in range(550):
            bucket.append(gen_agent_builds(rng, kb, lang))
        for _ in range(550):
            bucket.append(gen_agent_stats(rng, kb, lang))
        for _ in range(400):
            bucket.append(gen_agent_macro(rng, kb, lang))

        rng.shuffle(bucket)
        val_rows = bucket[:250]
        train_rows = bucket[250:]
        dpo_rows = gen_dpo_pairs_v3(rng, kb, lang, count=600)

        write_jsonl(DATA_DIR / f"wr_coach_v3_{lang}_sft_train.jsonl", train_rows)
        write_jsonl(DATA_DIR / f"wr_coach_v3_{lang}_sft_val.jsonl", val_rows)
        write_jsonl(DATA_DIR / f"wr_coach_v3_{lang}_dpo.jsonl", dpo_rows)
        print(
            f"OK Aureon V3 Multi-Agente [{lang.upper()}]: "
            f"SFT Train={len(train_rows)}, Val={len(val_rows)}, DPO={len(dpo_rows)}"
        )


if __name__ == "__main__":
    main()
