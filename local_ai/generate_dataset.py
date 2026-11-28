"""
Capa C (Multilingüe por Especialistas) — Generador de Datasets Ultra-Compactos V3 (es, en, pt, fr).

Genera datasets separados por idioma (1 modelo especialista 0.5B Q4_0 por idioma):
  - es: local_ai/data/wr_draft_v3_train.jsonl       / wr_draft_v3_val.jsonl
  - en: local_ai/data/wr_draft_v3_en_train.jsonl    / wr_draft_v3_en_val.jsonl
  - pt: local_ai/data/wr_draft_v3_pt_train.jsonl    / wr_draft_v3_pt_val.jsonl
  - fr: local_ai/data/wr_draft_v3_fr_train.jsonl    / wr_draft_v3_fr_val.jsonl

Cada modelo se especializa 100% en un único idioma (0% mezcla de idiomas, ~45–65 tokens de salida, < 2 s en Helio G99).
"""

from __future__ import annotations

import argparse
import json
import random
from pathlib import Path

from draft_math_engine import DraftMathEngine

ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT / "local_ai" / "data"

SYSTEM_PROMPTS = {
    "es": (
        "Eres coach táctico de Wild Rift. Habla en español directo en segunda persona, "
        "SIN asteriscos, SIN listas ni encabezados. Escribe máximo 2 frases concretas: "
        "cómo ganar tu línea y qué hacer en peleas de equipo."
    ),
    "en": (
        "You are a Wild Rift tactical coach. Speak directly to the player in second person, "
        "NO asterisks, NO lists, NO headers. Write at most 2 concrete sentences: "
        "how to win your lane and what to do in teamfights."
    ),
    "pt": (
        "Você é um coach tático de Wild Rift. Fale em português do Brasil direto ao jogador, "
        "SEM asteriscos, SEM listas e SEM títulos. Escreva no máximo 2 frases concretas: "
        "como vencer sua rota e o que fazer nas lutas em equipe."
    ),
    "fr": (
        "Tu es un coach tactique Wild Rift. Parle en français directement au joueur à la deuxième personne, "
        "SANS astérisques, SANS listes ni titres. Écris au maximum 2 phrases concrètes : "
        "comment gagner ta voie et quoi faire en combats d'équipe."
    ),
}

ROLE_NAMES = {
    "es": {"Baron": "línea de Barón", "Jungle": "la jungla", "Mid": "carril central", "Dragon": "línea de Dragón", "Support": "soporte"},
    "en": {"Baron": "Baron lane", "Jungle": "the jungle", "Mid": "Mid lane", "Dragon": "Dragon lane", "Support": "Support"},
    "pt": {"Baron": "rota do Barão", "Jungle": "a selva", "Mid": "rota do Meio", "Dragon": "rota do Dragão", "Support": "Suporte"},
    "fr": {"Baron": "voie du Baron", "Jungle": "la jungle", "Mid": "voie du Milieu", "Dragon": "voie du Dragon", "Support": "Support"},
}

FALLBACK_LABELS = {
    "es": ("tu rival directo", "tu equipo", "el equipo rival", "tu objeto situacional"),
    "en": ("your lane opponent", "your team", "the enemy team", "your situational item"),
    "pt": ("seu oponente de rota", "seu time", "o time inimigo", "seu item situacional"),
    "fr": ("ton adversaire direct", "ton équipe", "l'équipe ennemie", "ton objet situationnel"),
}

LINE_TEMPLATES: dict[str, dict[str, list[str]]] = {
    "es": {
        "hard_counter_pick": [
            "Con {pick} dominas el enfrentamiento directo contra {rival}, así que busca intercambios cortos apenas gaste su habilidad clave.",
            "Tu ventaja con {pick} sobre {rival} te permite controlar la oleada en {role_lbl} y castigar cada intento de farmeo.",
            "Presiona desde los primeros niveles con {pick} ante {rival} para sacar prioridad en {role_lbl} y rotar primero al río.",
        ],
        "duo_synergy": [
            "Coordina tus niveles tempranos con {ally_ref} para explotar el combo de {pick} y forzar eliminaciones en {role_lbl}.",
            "Juega sincronizado con {ally_ref}: con {pick} tienen la iniciativa en intercambios y pueden dominar la presión de línea.",
        ],
        "anti_tank_shred": [
            "Mantén intercambios sostenidos con {pick} en {role_lbl} para desgastar la resistencia de {rival} sin exponerte a emboscadas.",
            "Con {pick} farmea estable y castiga a {rival} cada vez que se adelante, ya que tu daño sostenido rompe su aguante.",
        ],
        "hard_anti_mobility": [
            "Guarda el control de {pick} para cortar en seco los desplazamientos de {rival} y castigarlo en cuanto intente entrar.",
            "Con {pick} anulas la movilidad de {rival} en {role_lbl}; juega paciente con la oleada y castiga cada salto agresivo.",
        ],
        "lockdown_vs_mobility": [
            "Reserva tu aturdimiento con {pick} para frenar a {rival} cuando se lance y asegurar intercambios favorables en {role_lbl}.",
        ],
        "anti_burst_peel": [
            "Juega disciplinado con {pick} respetando la ráfaga de {rival} y usa tu mitigación para girar el intercambio a tu favor.",
        ],
        "hard_anti_ad": [
            "Escala armadura temprano con {pick} frente a {rival} para volver imposibles sus intercambios físicos en {role_lbl}.",
        ],
        "hard_anti_ap": [
            "Absorbe el hostigamiento mágico de {rival} con {pick}, empuja la oleada rápido y busca rotaciones con ventaja numérica.",
        ],
        "anti_cc_shield": [
            "Reserva tu herramienta anti-CC con {pick} para anular la iniciación de {rival} y responder de inmediato con daño.",
        ],
        "ap_needed": [
            "Tu daño mágico con {pick} evita que el rival acumule armadura; busca prioridad en {role_lbl} para presionar el mapa.",
        ],
        "ad_needed": [
            "Con {pick} aportas el daño físico que necesita tu composición; castiga a {rival} con presión constante en {role_lbl}.",
        ],
        "frontline_needed": [
            "Juega sólido en {role_lbl} con {pick} sin regalar vida gratis contra {rival}, pensando en llegar entero a las peleas por objetivo.",
        ],
        "safe_blind_pick": [
            "Como primer pick en {role_lbl}, {pick} te da fase de líneas segura: empuja con control y evita arriesgar sin visión de jungla.",
        ],
        "knockup_synergy": [
            "Juega paciente los primeros niveles con {pick} en {role_lbl} y busca coordinar tu definitiva con los levantamientos de {ally_ref}.",
        ],
        "combo_with_yasuo": [
            "En {role_lbl} asegura tu nivel 5 con {pick} y busca habilitar la definitiva de Yasuo en cada rotación al río.",
        ],
        "protect_hypercarry": [
            "En línea prioriza proteger el farmeo de {ally_ref} con {pick} y controla los arbustos para frenar a {rival}.",
        ],
        "enchanter_hypercarry_combo": [
            "Aprovecha los escudos y mejoras de {ally_ref} para farmear seguro con {pick} y ganar los intercambios largos ante {rival}.",
        ],
        "otp_priority": [
            "Explota tu dominio con {pick} en {role_lbl} castigando los errores de posicionamiento de {rival} desde los primeros niveles.",
        ],
        "locked_champion_gameplan": [
            "Con {pick} ya fijado en {role_lbl}, juega disciplinado ante {rival} y enfócate en llegar fuerte a tu primer objeto.",
        ],
        "default": [
            "En {role_lbl}, controla la oleada con {pick} frente a {rival} y busca intercambios cortos cuando tengas ventaja de enfriamientos.",
            "Con {pick} mantén presión constante en {role_lbl} sin perder visión del jungla rival para llegar fuerte al juego medio.",
        ],
    },
    "en": {
        "hard_counter_pick": [
            "With {pick} you win the direct matchup against {rival}, so force short trades as soon as they burn their key ability.",
            "Your edge with {pick} over {rival} lets you control waves in {role_lbl} and punish every attempt to farm.",
            "Apply early pressure with {pick} into {rival} to secure {role_lbl} priority and rotate first to river fights.",
        ],
        "duo_synergy": [
            "Sync your early power spikes with {ally_ref} to trigger your {pick} combo and force kills in {role_lbl}.",
            "Play in tandem with {ally_ref}: {pick} gives you lane initiative to punish any misstep from {rival}.",
        ],
        "anti_tank_shred": [
            "Take extended trades with {pick} in {role_lbl} to melt {rival} while keeping safe vision against jungle ganks.",
            "Farm steadily on {pick} and punish {rival} whenever they step up, since your sustained damage shreds their durability.",
        ],
        "hard_anti_mobility": [
            "Hold your {pick} crowd control to shut down {rival}'s dashes and punish them the moment they commit.",
            "With {pick} you neutralize {rival}'s mobility in {role_lbl}; manage the wave patiently and punish aggressive jumps.",
        ],
        "lockdown_vs_mobility": [
            "Save your lockdown on {pick} to stop {rival} mid-engage and win favorable trades in {role_lbl}.",
        ],
        "anti_burst_peel": [
            "Play disciplined on {pick} around {rival}'s burst window and use your survivability to turn trades around.",
        ],
        "hard_anti_ad": [
            "Stack early armor on {pick} against {rival} to shut down their physical damage trades in {role_lbl}.",
        ],
        "hard_anti_ap": [
            "Absorb {rival}'s magic poke on {pick}, shove waves fast, and look for numbers-advantage roams.",
        ],
        "anti_cc_shield": [
            "Hold your anti-CC tool on {pick} to negate {rival}'s engage and immediately counter-trade.",
        ],
        "ap_needed": [
            "Your magic damage on {pick} stops enemies from stacking armor; build priority in {role_lbl} to pressure the map.",
        ],
        "ad_needed": [
            "With {pick} you bring crucial physical damage for your comp; keep steady pressure on {rival} in {role_lbl}.",
        ],
        "frontline_needed": [
            "Play solid in {role_lbl} with {pick} without taking free poke from {rival} so you arrive healthy for objectives.",
        ],
        "safe_blind_pick": [
            "As a blind pick in {role_lbl}, {pick} gives you a safe lane: manage waves cleanly and avoid overextending without vision.",
        ],
        "knockup_synergy": [
            "Stay patient early on {pick} in {role_lbl} and look to chain your ultimate with {ally_ref}'s knockups.",
        ],
        "combo_with_yasuo": [
            "Hit level 5 cleanly on {pick} in {role_lbl} and look to enable Yasuo's ultimate around river skirmishes.",
        ],
        "protect_hypercarry": [
            "Prioritize keeping {ally_ref} safe to farm on {pick} and control bush vision to deny {rival}.",
        ],
        "enchanter_hypercarry_combo": [
            "Use {ally_ref}'s shields and buffs to farm safely on {pick} and win extended trades against {rival}.",
        ],
        "otp_priority": [
            "Leverage your mastery on {pick} in {role_lbl} by punishing {rival}'s positioning mistakes from level 1.",
        ],
        "locked_champion_gameplan": [
            "With {pick} locked in {role_lbl}, play disciplined against {rival} and scale cleanly into your first item spike.",
        ],
        "default": [
            "In {role_lbl}, control the wave with {pick} into {rival} and take short trades when you hold a cooldown advantage.",
            "Keep steady pressure with {pick} in {role_lbl} while tracking the enemy jungler to reach mid-game strong.",
        ],
    },
    "pt": {
        "hard_counter_pick": [
            "Com {pick} você vence o confronto direto contra {rival}, então force trocas curtas assim que ele gastar a habilidade principal.",
            "Sua vantagem com {pick} sobre {rival} permite controlar a onda na {role_lbl} e punir cada tentativa de farm.",
            "Pressione cedo com {pick} contra {rival} para garantir prioridade na {role_lbl} e rotacionar primeiro ao rio.",
        ],
        "duo_synergy": [
            "Sincronize os primeiros níveis com {ally_ref} para encaixar o combo de {pick} e buscar abates na {role_lbl}.",
            "Jogue alinhado com {ally_ref}: com {pick} vocês têm iniciativa nas trocas e punem qualquer erro de {rival}.",
        ],
        "anti_tank_shred": [
            "Faça trocas prolongadas com {pick} na {role_lbl} para derreter a resistência de {rival} mantendo visão contra ganks.",
            "Farme seguro com {pick} e puna {rival} sempre que avançar, pois seu dano contínuo quebra a defesa dele.",
        ],
        "hard_anti_mobility": [
            "Guarde o controle de {pick} para cortar os avanços de {rival} e puni-lo assim que tentar entrar.",
            "Com {pick} você anula a mobilidade de {rival} na {role_lbl}; controle a onda com calma e puna cada salto agressivo.",
        ],
        "lockdown_vs_mobility": [
            "Reserve seu controle de grupo com {pick} para travar {rival} na entrada e vencer as trocas na {role_lbl}.",
        ],
        "anti_burst_peel": [
            "Jogue disciplinado com {pick} respeitando a explosão de {rival} e use sua sobrevivência para virar a troca.",
        ],
        "hard_anti_ad": [
            "Faça armadura cedo com {pick} contra {rival} para anular completamente as trocas de dano físico na {role_lbl}.",
        ],
        "hard_anti_ap": [
            "Absorva o poke mágico de {rival} com {pick}, puxe a onda rápido e busque rotações em vantagem numérica.",
        ],
        "anti_cc_shield": [
            "Guarde sua defesa anti-CC com {pick} para anular a iniciação de {rival} e responder imediatamente com dano.",
        ],
        "ap_needed": [
            "Seu dano mágico com {pick} impede o inimigo de acumular armadura; busque prioridade na {role_lbl} para pressionar o mapa.",
        ],
        "ad_needed": [
            "Com {pick} você entrega o dano físico que seu time precisa; mantenha pressão constante sobre {rival} na {role_lbl}.",
        ],
        "frontline_needed": [
            "Jogue sólido na {role_lbl} com {pick} sem entregar vida de graça para {rival} e chegue inteiro aos objetivos.",
        ],
        "safe_blind_pick": [
            "Como primeira escolha na {role_lbl}, {pick} garante rota segura: controle a onda e evite avançar sem visão da selva.",
        ],
        "knockup_synergy": [
            "Jogue paciente no início com {pick} na {role_lbl} e coordene sua ultimate com os arremessos ao ar de {ally_ref}.",
        ],
        "combo_with_yasuo": [
            "Garanta o nível 5 limpo com {pick} na {role_lbl} e prepare seu controle para habilitar a ultimate do Yasuo no rio.",
        ],
        "protect_hypercarry": [
            "Na rota priorize proteger o farm de {ally_ref} com {pick} e domine a visão dos arbustos contra {rival}.",
        ],
        "enchanter_hypercarry_combo": [
            "Aproveite os escudos e buffs de {ally_ref} para farmar seguro com {pick} e vencer trocas longas contra {rival}.",
        ],
        "otp_priority": [
            "Explore seu domínio com {pick} na {role_lbl} punindo os erros de posicionamento de {rival} desde o nível 1.",
        ],
        "locked_champion_gameplan": [
            "Com {pick} confirmado na {role_lbl}, jogue disciplinado contra {rival} e foque em chegar forte ao primeiro item.",
        ],
        "default": [
            "Na {role_lbl}, controle a onda com {pick} frente a {rival} e busque trocas curtas quando tiver vantagem de recarga.",
            "Com {pick} mantenha pressão constante na {role_lbl} rastreando o caçador inimigo para chegar forte ao meio de jogo.",
        ],
    },
    "fr": {
        "hard_counter_pick": [
            "Avec {pick}, tu domines le duel direct contre {rival} : force des échanges courts dès qu'il utilise son sort clé.",
            "Ton avantage avec {pick} sur {rival} te permet de contrôler la vague sur la {role_lbl} et de punir chaque sbire.",
            "Mets la pression tôt avec {pick} face à {rival} pour prendre la priorité en {role_lbl} et décaler le premier en rivière.",
        ],
        "duo_synergy": [
            "Synchronise tes premiers niveaux avec {ally_ref} pour déclencher le combo de {pick} et forcer des éliminations en {role_lbl}.",
            "Joue en rythme avec {ally_ref} : {pick} vous donne l'initiative en ligne pour punir la moindre erreur de {rival}.",
        ],
        "anti_tank_shred": [
            "Prolonge les échanges avec {pick} en {role_lbl} pour faire fondre la résistance de {rival} tout en surveillant les ganks.",
            "Farme proprement avec {pick} et punis {rival} dès qu'il avance, car tes dégâts soutenus brisent sa défense.",
        ],
        "hard_anti_mobility": [
            "Garde le contrôle de {pick} pour stopper net les déplacements de {rival} et le punir dès qu'il s'engage.",
            "Avec {pick}, tu neutralises la mobilité de {rival} en {role_lbl} : gère la vague patiemment et punis chaque saut.",
        ],
        "lockdown_vs_mobility": [
            "Réserve ton contrôle sur {pick} pour bloquer {rival} à l'entrée et remporter tes échanges en {role_lbl}.",
        ],
        "anti_burst_peel": [
            "Joue discipliné avec {pick} face au burst de {rival} et utilise ta survie pour retourner l'échange à ton avantage.",
        ],
        "hard_anti_ad": [
            "Monte de l'armure tôt avec {pick} contre {rival} afin de rendre ses échanges physiques inefficaces en {role_lbl}.",
        ],
        "hard_anti_ap": [
            "Encaisse le poke magique de {rival} avec {pick}, pousse vite la vague et cherche des décalages en supériorité numérique.",
        ],
        "anti_cc_shield": [
            "Garde ton outil anti-CC sur {pick} pour annuler l'engagement de {rival} et contre-attaquer aussitôt.",
        ],
        "ap_needed": [
            "Tes dégâts magiques avec {pick} empêchent l'ennemi d'empiler l'armure ; prends la priorité en {role_lbl} pour presser la carte.",
        ],
        "ad_needed": [
            "Avec {pick}, tu apportes les dégâts physiques indispensables à ton équipe ; maintiens une pression constante sur {rival}.",
        ],
        "frontline_needed": [
            "Joue solide en {role_lbl} avec {pick} sans céder de PV gratuits à {rival} afin d'arriver intact aux objectifs.",
        ],
        "safe_blind_pick": [
            "En premier choix sur la {role_lbl}, {pick} t'assure une phase de ligne sûre : gère la vague sans t'exposer sans vision.",
        ],
        "knockup_synergy": [
            "Reste patient au début avec {pick} en {role_lbl} et coordonne ton ultime avec les projections en l'air de {ally_ref}.",
        ],
        "combo_with_yasuo": [
            "Atteins le niveau 5 proprement avec {pick} en {role_lbl} pour activer l'ultime de Yasuo lors des escarmouches en rivière.",
        ],
        "protect_hypercarry": [
            "Protège avant tout le farm de {ally_ref} avec {pick} et contrôle la vision des buissons pour freiner {rival}.",
        ],
        "enchanter_hypercarry_combo": [
            "Profite des boucliers et bonus de {ally_ref} pour farmer sereinement avec {pick} et gagner les échanges longs face à {rival}.",
        ],
        "otp_priority": [
            "Exploite ta maîtrise de {pick} en {role_lbl} pour punir les erreurs de placement de {rival} dès les premiers niveaux.",
        ],
        "locked_champion_gameplan": [
            "Avec {pick} verrouillé en {role_lbl}, joue proprement face à {rival} et vise ton pic de puissance au premier objet.",
        ],
        "default": [
            "En {role_lbl}, contrôle la vague avec {pick} face à {rival} et cherche des échanges courts quand tu as l'avantage de délais.",
            "Maintiens la pression avec {pick} en {role_lbl} tout en gardant la vision sur le jungler adverse pour dominer le milieu de partie.",
        ],
    },
}

TEAMFIGHT_TEMPLATES: dict[str, dict[str, list[str]]] = {
    "es": {
        "anti_heal": [
            "En peleas 5v5 enfoca tu presión sobre {enemy_ref} y aplica Heridas Graves temprano con {situational_item} para anular su curación.",
            "Para los objetivos épicos, equipa {situational_item} contra la regeneración de {enemy_ref} y pelea siempre agrupado con tu equipo.",
        ],
        "anti_shield": [
            "En peleas de equipo prioriza {situational_item} para romper los escudos rivales y abrir espacio a tus carries en cada objetivo.",
        ],
        "burst_danger": [
            "En 5v5 guarda tu herramienta defensiva o control clave para cortar la ráfaga de {enemy_ref} antes de buscar objetivos traseros.",
        ],
        "mobility_danger": [
            "En peleas de equipo espera a que {enemy_ref} gaste su salto para encerrarlo con CC y asegurar los objetivos épicos.",
        ],
        "tank_danger": [
            "En peleas largas mantén distancia segura, derrite primero a la frontline de {enemy_ref} y no desperdicies tu combo en solitario.",
        ],
        "combo_5v5": [
            "En peleas por Dragón y Barón coordina tu definitiva con {ally_ref} para encerrar a {enemy_ref} y definir la pelea en segundos.",
        ],
        "protect_carry": [
            "En peleas 5v5 juega pegado a {ally_ref}, bloquea cualquier intento de dive rival y deja que su daño gane la pelea.",
        ],
        "default": [
            "En peleas 5v5 controla la visión antes de cada Dragón o Barón y coordina tus tiempos con {ally_ref} para castigar a {enemy_ref}.",
        ],
    },
    "en": {
        "anti_heal": [
            "In 5v5 teamfights focus pressure on {enemy_ref} and build early anti-heal ({situational_item}) to shut down their sustain.",
            "Around Dragon and Baron, grab {situational_item} to cut {enemy_ref}'s healing and fight grouped with your team.",
        ],
        "anti_shield": [
            "In teamfights prioritize {situational_item} to shred enemy shields and open space for your carries around objectives.",
        ],
        "burst_danger": [
            "In 5v5 save your defensive tool or key CC to interrupt {enemy_ref}'s burst before diving the backline.",
        ],
        "mobility_danger": [
            "In teamfights wait for {enemy_ref} to spend their dash, then lock them down with CC to secure epic objectives.",
        ],
        "tank_danger": [
            "In extended fights keep safe spacing, melt {enemy_ref}'s frontline first, and avoid blowing your combo solo.",
        ],
        "combo_5v5": [
            "Around Dragon and Baron chain your ultimate with {ally_ref} to trap {enemy_ref} and win the fight cleanly.",
        ],
        "protect_carry": [
            "In 5v5 stay glued to {ally_ref}, peel every enemy dive attempt, and let their DPS carry the teamfight.",
        ],
        "default": [
            "In 5v5 secure vision before Dragon and Baron and sync your engage timings with {ally_ref} to punish {enemy_ref}.",
        ],
    },
    "pt": {
        "anti_heal": [
            "Nas lutas 5v5 pressione {enemy_ref} e garanta corta-cura cedo ({situational_item}) para anular a regeneração inimiga.",
            "Para Dragão e Barão, equipe {situational_item} contra a cura de {enemy_ref} e lute sempre agrupado com seu time.",
        ],
        "anti_shield": [
            "Nas lutas em equipe priorize {situational_item} para quebrar os escudos inimigos e abrir espaço para seus carregadores.",
        ],
        "burst_danger": [
            "No 5v5 guarde seu recurso defensivo ou controle chave para cortar a explosão de {enemy_ref} antes de avançar.",
        ],
        "mobility_danger": [
            "Nas lutas espere {enemy_ref} gastar o avanço para travá-lo com controle de grupo e garantir os objetivos épicos.",
        ],
        "tank_danger": [
            "Em lutas longas mantenha distância segura, derreta primeiro a linha de frente de {enemy_ref} e evite gastar tudo sozinho.",
        ],
        "combo_5v5": [
            "Nas brigas por Dragão e Barão encaixe sua ultimate com {ally_ref} para prender {enemy_ref} e definir a luta rápido.",
        ],
        "protect_carry": [
            "No 5v5 jogue colado em {ally_ref}, bloqueie qualquer investida inimiga e deixe o dano dele vencer a luta.",
        ],
        "default": [
            "No 5v5 garanta visão antes de cada Dragão ou Barão e coordene seus tempos com {ally_ref} para punir {enemy_ref}.",
        ],
    },
    "fr": {
        "anti_heal": [
            "En combat 5v5 mets la pression sur {enemy_ref} et équipe tôt de l'anti-soin ({situational_item}) pour briser sa régénération.",
            "Avant Dragon et Baron, prends {situational_item} contre les soins de {enemy_ref} et combats toujours groupé avec ton équipe.",
        ],
        "anti_shield": [
            "En combat d'équipe priorise {situational_item} pour détruire les boucliers adverses et libérer l'espace à tes carrys.",
        ],
        "burst_danger": [
            "En 5v5 garde ton outil défensif ou ton contrôle clé pour couper le burst de {enemy_ref} avant de chercher la ligne arrière.",
        ],
        "mobility_danger": [
            "En combat d'équipe attends que {enemy_ref} utilise son saut pour le verrouiller au contrôle et sécuriser les objectifs.",
        ],
        "tank_danger": [
            "Dans les combats longs garde ta distance, fais fondre la première ligne de {enemy_ref} et ne gaspille pas ton combo seul.",
        ],
        "combo_5v5": [
            "Autour du Dragon et du Baron, enchaîne ton ultime avec {ally_ref} pour piéger {enemy_ref} et plier le combat.",
        ],
        "protect_carry": [
            "En 5v5 reste collé à {ally_ref}, bloque chaque tentative d'engagement adverse et laisse ses dégâts gagner le combat.",
        ],
        "default": [
            "En 5v5 sécurise la vision avant chaque Dragon ou Baron et synchronise tes temps avec {ally_ref} pour punir {enemy_ref}.",
        ],
    },
}


def build_compact_user_prompt(res: dict) -> str:
    p1 = res["top3"][0]
    allies = ",".join(res["allies"][:3]) if res["allies"] else "none"
    enemies = ",".join(res["enemies"][:4]) if res["enemies"] else "hidden"
    rival = res["lane_rival"] or "open"
    reasons = ",".join(p1["reasons"][:2])
    if res["lang"] == "es":
        allies = ",".join(res["allies"][:3]) if res["allies"] else "ninguno"
        enemies = ",".join(res["enemies"][:4]) if res["enemies"] else "ocultos"
        rival = res["lane_rival"] or "abierto"
    return (
        f"Rol:{res['role']}|Fase:{res['draft_phase']}|Pick:{p1['name']}|Rival:{rival}|"
        f"Aliados:{allies}|Enemigos:{enemies}|WinCon:{res['win_con']}|Amenaza:{res['danger']}|Claves:{reasons}"
    )


def render_v3_tactic(res: dict, lang: str, rng: random.Random) -> str:
    p1 = res["top3"][0]
    pick = p1["name"]
    role_lbl = ROLE_NAMES[lang].get(res["role"], res["role"])
    fb_rival, fb_ally, fb_enemy, fb_item = FALLBACK_LABELS[lang]

    rival = res["lane_rival"] or (res["enemies"][0] if res["enemies"] else fb_rival)
    ally_ref = res["allies"][0] if res["allies"] else fb_ally
    enemy_ref = res["enemies"][0] if res["enemies"] else fb_enemy
    situational_item = p1["items"][-1] if p1["items"] else fb_item

    r0 = p1["reasons"][0] if p1["reasons"] else "default"
    lang_lines = LINE_TEMPLATES[lang]
    line_pool = lang_lines.get(r0, lang_lines["default"])
    s1 = rng.choice(line_pool).format(
        pick=pick,
        role_lbl=role_lbl,
        rival=rival,
        ally_ref=ally_ref,
    )

    if res["need_anti_heal"]:
        tf_key = "anti_heal"
    elif res["need_anti_shield"]:
        tf_key = "anti_shield"
    elif "combo" in res["win_con"]:
        tf_key = "combo_5v5"
    elif "proteger" in res["win_con"]:
        tf_key = "protect_carry"
    elif "burst" in res["danger"]:
        tf_key = "burst_danger"
    elif "movilidad" in res["danger"]:
        tf_key = "mobility_danger"
    elif "tanque" in res["danger"] or "frontline" in res["win_con"]:
        tf_key = "tank_danger"
    else:
        tf_key = "default"

    s2 = rng.choice(TEAMFIGHT_TEMPLATES[lang][tf_key]).format(
        ally_ref=ally_ref,
        enemy_ref=enemy_ref,
        situational_item=situational_item,
    )
    return f"{s1} {s2}"


def sample_realistic_draft(engine: DraftMathEngine, rng: random.Random, role: str, lang: str) -> dict:
    all_champs = list(engine.champions.keys())
    used: set[str] = set()

    n_bans = rng.randint(1, 4) if rng.random() < 0.15 else rng.randint(5, 10)
    bans = rng.sample(all_champs, n_bans)
    used.update(bans)

    phase_roll = rng.random()
    my_pick = ""
    my_slot = 0
    explicit_phase = ""

    if phase_roll < 0.20:
        n_enemies, n_allies, my_slot, explicit_phase = 0, rng.randint(0, 2), rng.randint(1, 2), "first_pick"
    elif phase_roll < 0.65:
        n_enemies, n_allies, my_slot, explicit_phase = rng.randint(1, 3), rng.randint(0, 3), rng.randint(2, 4), "mid_draft"
    elif phase_roll < 0.85:
        n_enemies, n_allies, my_slot, explicit_phase = rng.randint(4, 5), rng.randint(2, 4), 5, "last_pick"
    else:
        n_enemies, n_allies, explicit_phase = 5, 4, "full_locked"

    other_roles = [r for r in ["Baron", "Jungle", "Mid", "Dragon", "Support"] if r != role]
    rng.shuffle(other_roles)

    allies: list[str] = []
    for r in other_roles[:n_allies]:
        pool = [c for c in engine.lanes[r] if c not in used]
        if pool:
            pick = rng.choice(pool)
            allies.append(pick)
            used.add(pick)

    enemy_roles = ["Baron", "Jungle", "Mid", "Dragon", "Support"]
    rng.shuffle(enemy_roles)
    if n_enemies >= 1 and rng.random() < 0.70:
        enemy_roles.remove(role)
        enemy_roles.insert(0, role)

    enemies: list[str] = []
    for r in enemy_roles[:n_enemies]:
        pool = [c for c in engine.lanes[r] if c not in used]
        if pool:
            pick = rng.choice(pool)
            enemies.append(pick)
            used.add(pick)

    if explicit_phase == "full_locked":
        own_pool = [c for c in engine.lanes[role] if c not in used]
        if own_pool:
            my_pick = rng.choice(own_pool)
            used.add(my_pick)

    otp = ""
    if rng.random() < 0.25:
        if rng.random() < 0.75:
            pool = [c for c in engine.lanes[role] if c not in used]
            if pool:
                otp = rng.choice(pool)
        else:
            wrong_role = rng.choice(other_roles)
            pool = [c for c in engine.lanes[wrong_role] if c not in engine.lanes[role]]
            if pool:
                otp = rng.choice(pool)

    return engine.recommend(
        role=role,
        bans=bans,
        allies=allies,
        enemies=enemies,
        otp=otp,
        my_pick=my_pick,
        draft_phase=explicit_phase,
        my_slot=my_slot,
        lang=lang,
    )


def build_split(engine: DraftMathEngine, n_samples: int, seed: int, lang: str) -> list[dict]:
    rng = random.Random(seed)
    roles = ["Baron", "Jungle", "Mid", "Dragon", "Support"]
    records: list[dict] = []
    sys_prompt = SYSTEM_PROMPTS[lang]

    for i in range(n_samples):
        role = roles[i % len(roles)]
        res = sample_realistic_draft(engine, rng, role, lang)
        if not res["top3"]:
            continue
        records.append({
            "messages": [
                {"role": "system", "content": sys_prompt},
                {"role": "user", "content": build_compact_user_prompt(res)},
                {"role": "assistant", "content": render_v3_tactic(res, lang, rng)},
            ]
        })
    return records


def output_paths_for(lang: str) -> tuple[Path, Path]:
    if lang == "es":
        return DATA_DIR / "wr_draft_v3_train.jsonl", DATA_DIR / "wr_draft_v3_val.jsonl"
    return DATA_DIR / f"wr_draft_v3_{lang}_train.jsonl", DATA_DIR / f"wr_draft_v3_{lang}_val.jsonl"


def main() -> None:
    parser = argparse.ArgumentParser(description="Generador de datasets V3 por idioma (es, en, pt, fr)")
    parser.add_argument("--lang", type=str, default="all", choices=["es", "en", "pt", "fr", "all"])
    parser.add_argument("--train", type=int, default=3000)
    parser.add_argument("--val", type=int, default=300)
    args = parser.parse_args()

    engine = DraftMathEngine()
    langs = ["es", "en", "pt", "fr"] if args.lang == "all" else [args.lang]
    seeds = {"es": (2027, 9091), "en": (3027, 9191), "pt": (4027, 9291), "fr": (5027, 9391)}

    DATA_DIR.mkdir(parents=True, exist_ok=True)
    for lang in langs:
        tr_seed, va_seed = seeds[lang]
        tr_out, va_out = output_paths_for(lang)
        train_recs = build_split(engine, args.train, tr_seed, lang)
        val_recs = build_split(engine, args.val, va_seed, lang)

        with tr_out.open("w", encoding="utf-8") as f:
            for r in train_recs:
                f.write(json.dumps(r, ensure_ascii=False) + "\n")
        with va_out.open("w", encoding="utf-8") as f:
            for r in val_recs:
                f.write(json.dumps(r, ensure_ascii=False) + "\n")
        print(f"OK [{lang}]: {tr_out.name} ({len(train_recs)}) y {va_out.name} ({len(val_recs)}).")


if __name__ == "__main__":
    main()
