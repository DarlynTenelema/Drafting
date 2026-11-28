"""
Motor Matemático de Draft Bilineal V2 con Poda por Rol (Paridad 1:1 con Kotlin DraftMathEngine.kt).

Capa B (Álgebra Lineal + Tablas Dispersas + Diagnóstico Táctico):
  1. Poda inmediata por rol: C_valido = Lanes[role] - (bans U allies U enemies U exclude)
  2. Interacción bilineal continua sobre 16 dimensiones:
       S_cnt(c, E) = sum_e (v_c^T W_cnt v_e * lane_weight + hard_counter_bonus)
       S_syn(c, A) = sum_a (v_c^T W_syn v_a + duo_bonus)
  3. Balance de composición, psicología de baneos, regla OTP segura.
  4. Inyección automática de objetos anti-curación / anti-escudos según el equipo enemigo.
  5. Extracción de diagnóstico compacto para el Micro-SLM: lane_rival, win_con, danger.
"""

from __future__ import annotations

import json
import time
import unicodedata
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
VECTORS_PATH = ROOT / "local_ai" / "data" / "wr_vectors.json"

# Índices del vector de 16 dimensiones
(
    AD, AP, TANK, CC, ENGAGE, PEEL, MOBILITY, BURST, ANTI_TANK, BLIND_SAFE,
    POKE_RANGE, EARLY_LANE, LATE_SCALING, SUSTAIN_HEAL, SHIELD_HEAVY, ANTI_DASH_ZONE,
) = range(16)

ROLE_ALIASES = {
    "baron": "Baron",
    "top": "Baron",
    "solo": "Baron",
    "jungle": "Jungle",
    "jungla": "Jungle",
    "jg": "Jungle",
    "mid": "Mid",
    "medio": "Mid",
    "central": "Mid",
    "dragon": "Dragon",
    "adc": "Dragon",
    "bot": "Dragon",
    "duo": "Dragon",
    "support": "Support",
    "soporte": "Support",
    "apoyo": "Support",
    "supp": "Support",
    "sup": "Support",
}


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    cleaned = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return cleaned.replace("'", "").replace(".", "").replace(" ", "")


def bilinear_dot(v1: list[int], mat: list[list[float]], v2: list[int]) -> float:
    total = 0.0
    n = min(len(v1), len(mat), len(v2))
    for i in range(n):
        vi = v1[i]
        if vi == 0:
            continue
        row = mat[i]
        s = 0.0
        for j in range(n):
            vj = v2[j]
            if vj != 0 and row[j] != 0.0:
                s += row[j] * vj
        total += vi * s
    return total


class DraftMathEngine:
    def __init__(self, vectors_path: Path = VECTORS_PATH) -> None:
        raw = json.loads(vectors_path.read_text(encoding="utf-8"))
        self.lanes: dict[str, list[str]] = raw["lanes"]
        self.champions: dict[str, dict[str, Any]] = raw["champions"]
        self.w_cnt: list[list[float]] = raw.get("w_cnt", [])
        self.w_syn: list[list[float]] = raw.get("w_syn", [])
        self.hard_counters: dict[str, set[str]] = {
            k: set(v) for k, v in raw.get("hard_counters", {}).items()
        }
        self.duos: dict[str, set[str]] = {
            k: set(v) for k, v in raw.get("duos", {}).items()
        }
        self.situational_items: dict[str, str] = raw.get("situational_items", {
            "anti_heal_ad": "Recordatorio letal",
            "anti_heal_ap": "Morellonomicón",
            "anti_heal_tank": "Malla de espinas",
            "anti_shield_ad": "Colmillo de serpiente",
            "anti_shield_ap": "Tridente de oceánida",
        })
        self._lookup: dict[str, str] = {norm(name): name for name in self.champions}
        self._lookup.update({
            "masteryi": "Maestro Yi",
            "bard": "Bardo",
            "nunu": "Nunu y Willump",
            "mundo": "Dr. Mundo",
            "drmundo": "Dr. Mundo",
            "tf": "Twisted Fate",
            "mf": "Miss Fortune",
            "j4": "Jarvan IV",
            "aurelion": "Aurelion Sol",
            "asol": "Aurelion Sol",
        })

    def normalize_role(self, role: str) -> str:
        return ROLE_ALIASES.get(norm(role), "Mid")

    def normalize_champ(self, name: str) -> str | None:
        if not name:
            return None
        return self._lookup.get(norm(name))

    def _normalize_list(self, items: list[str]) -> list[str]:
        out: list[str] = []
        for item in items:
            c = self.normalize_champ(item)
            if c and c not in out:
                out.append(c)
        return out

    def _infer_lane_rival(self, norm_role: str, norm_enemies: list[str]) -> str:
        if not norm_enemies:
            return ""
        # 1. Priorizar enemigo cuyo rol principal coincida exactamente con nuestra línea
        for e in norm_enemies:
            roles = self.champions[e]["roles"]
            if roles and roles[0] == norm_role:
                return e
        # 2. Enemigo flexible que pueda jugarse en nuestra línea
        for e in norm_enemies:
            if norm_role in self.champions[e]["roles"]:
                return e
        return norm_enemies[0] if len(norm_enemies) == 1 else ""

    def _analyze_ban_psychology(self, norm_bans: list[str]) -> dict[str, int]:
        anti_tank_banned = 0
        anti_dash_banned = 0
        assassins_banned = 0
        peel_banned = 0
        tanks_banned = 0

        for b in norm_bans:
            info = self.champions.get(b)
            if not info:
                continue
            v = info["vec"]
            tags = set(info["tags"])
            if "anti_tank" in tags or v[ANTI_TANK] >= 3:
                anti_tank_banned += 1
            if "anti_dash" in tags or v[CC] >= 3:
                anti_dash_banned += 1
            if v[BURST] >= 3 and v[MOBILITY] >= 3:
                assassins_banned += 1
            if v[PEEL] >= 3:
                peel_banned += 1
            if v[TANK] >= 3:
                tanks_banned += 1

        return {
            "anti_tank_banned": anti_tank_banned,
            "anti_dash_banned": anti_dash_banned,
            "assassins_banned": assassins_banned,
            "peel_banned": peel_banned,
            "tanks_banned": tanks_banned,
        }

    def detect_draft_phase(
        self,
        norm_allies: list[str],
        norm_enemies: list[str],
        norm_my_pick: str | None = None,
        explicit_phase: str = "",
        my_slot: int = 0,
    ) -> str:
        exp = norm(explicit_phase)
        if norm_my_pick or exp in {"fulllocked", "locked", "full", "ingame", "postpick"}:
            return "full_locked"
        if len(norm_allies) >= 4 and len(norm_enemies) >= 5:
            return "full_locked"
        if len(norm_enemies) == 0:
            return "first_pick"
        if my_slot >= 5 or exp == "lastpick" or len(norm_enemies) >= 4:
            return "last_pick"
        return "mid_draft"

    def _inject_situational_items(
        self,
        base_items: list[str],
        cand_vec: list[int],
        need_anti_heal: bool,
        need_anti_shield: bool,
    ) -> list[str]:
        items = list(base_items[:3])
        if not items:
            return items

        def pick_item(kind: str) -> str | None:
            if kind == "heal":
                if cand_vec[TANK] >= 3:
                    return self.situational_items.get("anti_heal_tank")
                if cand_vec[AP] >= cand_vec[AD]:
                    return self.situational_items.get("anti_heal_ap")
                return self.situational_items.get("anti_heal_ad")
            else:
                if cand_vec[AP] >= cand_vec[AD] and cand_vec[AP] >= 2:
                    return self.situational_items.get("anti_shield_ap")
                if cand_vec[AD] >= 2:
                    return self.situational_items.get("anti_shield_ad")
                return None

        if need_anti_heal:
            it = pick_item("heal")
            if it and it not in items:
                items[-1] = it
        elif need_anti_shield:
            it = pick_item("shield")
            if it and it not in items:
                items[-1] = it
        return items

    def _build_tactical_diagnosis(
        self,
        top1_name: str,
        top1_reasons: list[str],
        lane_rival: str,
        norm_allies: list[str],
        norm_enemies: list[str],
        enemy_tanks: int,
        enemy_high_mob: int,
        enemy_burst: int,
        need_anti_heal: bool,
        need_anti_shield: bool,
    ) -> tuple[str, str]:
        # Condición de victoria
        r0 = top1_reasons[0] if top1_reasons else "balanced_meta_pick"
        if r0 == "duo_synergy":
            partner = next((a for a in norm_allies if a in self.duos.get(top1_name, set())), "")
            win_con = f"combo_duo_{partner}" if partner else "combo_duo_aliado"
        elif r0 == "hard_counter_pick" and lane_rival:
            win_con = f"dominar_linea_vs_{lane_rival}"
        elif r0 in {"knockup_synergy", "combo_with_yasuo"}:
            win_con = "combo_5v5_levantamientos"
        elif r0 in {"protect_hypercarry", "enchanter_hypercarry_combo"}:
            win_con = "escalar_y_proteger_carry"
        elif r0 == "anti_tank_shred":
            win_con = "derretir_frontline_en_5v5"
        elif r0 in {"hard_anti_mobility", "lockdown_vs_mobility"}:
            win_con = "frenar_entradas_y_movilidad"
        elif r0 == "safe_blind_pick":
            win_con = "prioridad_segura_y_rotaciones"
        else:
            win_con = "control_objetivos_y_peleas_5v5"

        # Amenaza principal rival
        if need_anti_heal:
            healers = [e for e in norm_enemies if self.champions[e]["vec"][SUSTAIN_HEAL] >= 3]
            danger = f"curacion_alta_{healers[0]}" if healers else "curacion_enemiga_alta"
        elif enemy_burst >= 2:
            danger = f"burst_asesinos_{lane_rival or norm_enemies[0]}"
        elif enemy_high_mob >= 2:
            danger = "alta_movilidad_rival"
        elif enemy_tanks >= 2:
            danger = "doble_frontline_tanque"
        elif need_anti_shield:
            danger = "escudos_enemigos_altos"
        elif lane_rival:
            danger = f"presion_linea_{lane_rival}"
        else:
            danger = "draft_abierto"

        return win_con, danger

    def recommend(
        self,
        role: str,
        bans: list[str] | None = None,
        allies: list[str] | None = None,
        enemies: list[str] | None = None,
        otp: str = "",
        my_pick: str = "",
        draft_phase: str = "",
        my_slot: int = 0,
        exclude: list[str] | None = None,
        lang: str = "es",
        top_k: int = 3,
    ) -> dict[str, Any]:
        t0 = time.perf_counter()

        norm_role = self.normalize_role(role)
        norm_bans = self._normalize_list(bans or [])
        norm_allies = self._normalize_list(allies or [])
        norm_enemies = self._normalize_list(enemies or [])
        norm_exclude = self._normalize_list(exclude or [])
        norm_otp = self.normalize_champ(otp)
        norm_my_pick = self.normalize_champ(my_pick)

        if norm_my_pick and norm_my_pick in norm_allies:
            norm_allies = [a for a in norm_allies if a != norm_my_pick]

        detected_phase = self.detect_draft_phase(
            norm_allies=norm_allies,
            norm_enemies=norm_enemies,
            norm_my_pick=norm_my_pick,
            explicit_phase=draft_phase,
            my_slot=my_slot,
        )
        lane_rival = self._infer_lane_rival(norm_role, norm_enemies)

        blocked = set(norm_bans) | set(norm_allies) | set(norm_enemies) | set(norm_exclude)
        lane_pool = self.lanes.get(norm_role, self.lanes["Mid"])
        candidates = [c for c in lane_pool if c not in blocked and c in self.champions]

        if norm_my_pick and norm_my_pick in self.champions and norm_my_pick not in candidates:
            candidates.insert(0, norm_my_pick)

        otp_viable_in_role = bool(norm_otp and norm_otp in lane_pool)
        otp_available = bool(otp_viable_in_role and norm_otp not in blocked)
        ban_psych = self._analyze_ban_psychology(norm_bans)

        ally_ad = sum(self.champions[a]["vec"][AD] for a in norm_allies)
        ally_ap = sum(self.champions[a]["vec"][AP] for a in norm_allies)
        ally_tank = sum(self.champions[a]["vec"][TANK] for a in norm_allies)
        ally_cc = sum(self.champions[a]["vec"][CC] for a in norm_allies)
        ally_has_knockup = any("knockup" in self.champions[a]["tags"] for a in norm_allies)
        ally_has_hypercarry = any("hypercarry" in self.champions[a]["tags"] for a in norm_allies)

        enemy_ad = sum(self.champions[e]["vec"][AD] for e in norm_enemies)
        enemy_ap = sum(self.champions[e]["vec"][AP] for e in norm_enemies)
        enemy_tanks = sum(1 for e in norm_enemies if self.champions[e]["vec"][TANK] >= 2)
        enemy_high_mob = sum(1 for e in norm_enemies if self.champions[e]["vec"][MOBILITY] >= 3)
        enemy_burst = sum(1 for e in norm_enemies if self.champions[e]["vec"][BURST] >= 3)
        enemy_cc = sum(1 for e in norm_enemies if self.champions[e]["vec"][CC] >= 3)
        enemy_immobile = sum(1 for e in norm_enemies if self.champions[e]["vec"][MOBILITY] <= 1)
        enemy_heal_sum = sum(self.champions[e]["vec"][SUSTAIN_HEAL] for e in norm_enemies)
        enemy_shield_sum = sum(self.champions[e]["vec"][SHIELD_HEAVY] for e in norm_enemies)

        rival_heavy_heal = bool(lane_rival and self.champions[lane_rival]["vec"][SUSTAIN_HEAL] >= 3)
        need_anti_heal = enemy_heal_sum >= 5 or rival_heavy_heal
        need_anti_shield = enemy_shield_sum >= 6

        is_blind = detected_phase == "first_pick"
        is_last_pick = detected_phase == "last_pick"
        counter_mult = 1.25 if is_last_pick else 1.0
        scored: list[tuple[float, str, list[str]]] = []

        for cand in candidates:
            info = self.champions[cand]
            v = info["vec"]
            tags = set(info["tags"])
            score = 0.0
            reasons: list[tuple[float, str]] = []

            if norm_my_pick and cand == norm_my_pick:
                score += 100.0
                reasons.append((100.0, "locked_champion_gameplan"))

            # 1. Interacción Bilineal Continua: Counter vs Enemigos (rival de línea pesa 1.5x)
            if norm_enemies and self.w_cnt:
                bilinear_cnt = 0.0
                for e in norm_enemies:
                    w_lane = 1.5 if e == lane_rival else 1.0
                    bilinear_cnt += bilinear_dot(v, self.w_cnt, self.champions[e]["vec"]) * w_lane
                # Normalizar suavemente por tamaño de muestra
                b_cnt_pts = (bilinear_cnt / max(1, len(norm_enemies))) * 0.45 * counter_mult
                score += b_cnt_pts

                # Hard Counters directos verificados
                hc_targets = self.hard_counters.get(cand, set())
                hc_hits = [e for e in norm_enemies if e in hc_targets]
                if hc_hits:
                    rival_bonus = 2.0 if lane_rival in hc_hits else 0.0
                    hc_pts = (3.8 * len(hc_hits) + rival_bonus) * counter_mult
                    score += hc_pts
                    reasons.append((hc_pts, "hard_counter_pick"))

                # Penalización si un enemigo es hard counter nuestro
                countered_by = [e for e in norm_enemies if cand in self.hard_counters.get(e, set())]
                if countered_by:
                    pen = 3.5 * len(countered_by) + (2.0 if lane_rival in countered_by else 0.0)
                    score -= pen

            # 2. Interacción Bilineal Continua: Sinergia con Aliados + Duos Icónicos
            if norm_allies and self.w_syn:
                bilinear_syn = sum(
                    bilinear_dot(v, self.w_syn, self.champions[a]["vec"]) for a in norm_allies
                )
                score += (bilinear_syn / max(1, len(norm_allies))) * 0.35

                duo_partners = self.duos.get(cand, set())
                duo_hits = [a for a in norm_allies if a in duo_partners]
                if duo_hits:
                    duo_pts = 5.2 * len(duo_hits)
                    score += duo_pts
                    reasons.append((duo_pts, "duo_synergy"))

            # 3. Blind Pick + Psicología de Baneos
            if is_blind:
                pts = v[BLIND_SAFE] * 3.0
                score += pts
                if v[BLIND_SAFE] >= 3:
                    reasons.append((pts, "safe_blind_pick"))
                if ban_psych["anti_tank_banned"] >= 2 and (v[TANK] >= 2 or v[ANTI_TANK] >= 3):
                    score += 3.8
                    reasons.append((3.8, "ban_read_tanks_expected"))
                if ban_psych["anti_dash_banned"] >= 2 and ("anti_dash" in tags or v[CC] >= 3):
                    score += 4.0
                    reasons.append((4.0, "ban_read_mobility_expected"))
                if ban_psych["assassins_banned"] >= 2 and (v[ENGAGE] >= 3 or v[BURST] >= 2):
                    score += 3.4
                    reasons.append((3.4, "ban_read_carries_exposed"))
                if ban_psych["peel_banned"] >= 2 and (v[PEEL] >= 2 or v[TANK] >= 2):
                    score += 3.5
                    reasons.append((3.5, "ban_read_dive_expected"))
            elif len(norm_enemies) == 1:
                score += v[BLIND_SAFE] * 1.1

            # 4. Balance de composición aliado (AD/AP, Frontline, CC)
            if norm_allies:
                dmg_balance_mult = 0.7 if norm_role == "Support" else 2.2
                if ally_ad >= 5 and ally_ap <= 2 and v[AP] >= 2:
                    pts = v[AP] * dmg_balance_mult
                    score += pts
                    reasons.append((pts, "ap_needed"))
                elif ally_ap >= 5 and ally_ad <= 2 and v[AD] >= 2:
                    pts = v[AD] * dmg_balance_mult
                    score += pts
                    reasons.append((pts, "ad_needed"))
                if ally_tank <= 1 and v[TANK] >= 2 and norm_role in {"Baron", "Jungle", "Support"}:
                    pts = v[TANK] * 1.8
                    score += pts
                    reasons.append((pts, "frontline_needed"))
                if ally_cc <= 2 and v[CC] >= 3:
                    score += 2.6
                    reasons.append((2.6, "cc_needed"))

            # 5. Reglas tácticas de alto impacto (para etiquetas explicables)
            if enemy_tanks >= 2 and (v[ANTI_TANK] >= 3 or "anti_tank" in tags):
                pts = (4.0 + enemy_tanks * 1.0) * counter_mult
                score += pts
                reasons.append((pts, "anti_tank_shred"))
            if enemy_high_mob >= 2:
                if "anti_dash" in tags or v[ANTI_DASH_ZONE] >= 3:
                    pts = 4.8 * counter_mult
                    score += pts
                    reasons.append((pts, "hard_anti_mobility"))
                elif v[CC] >= 3:
                    pts = 2.8 * counter_mult
                    score += pts
                    reasons.append((pts, "lockdown_vs_mobility"))
            if enemy_burst >= 2 and (v[PEEL] >= 3 or v[TANK] >= 3):
                pts = 3.0 * counter_mult
                score += pts
                reasons.append((pts, "anti_burst_peel"))
            if enemy_ad >= 6 and enemy_ap <= 2 and "anti_ad" in tags:
                pts = 5.5 * counter_mult
                score += pts
                reasons.append((pts, "hard_anti_ad"))
            if enemy_ap >= 6 and enemy_ad <= 2 and "anti_ap" in tags:
                pts = 5.5 * counter_mult
                score += pts
                reasons.append((pts, "hard_anti_ap"))
            if enemy_cc >= 2 and "anti_cc" in tags:
                pts = 4.0 * counter_mult
                score += pts
                reasons.append((pts, "anti_cc_shield"))
            if enemy_immobile >= 2 and (v[ENGAGE] >= 3 or v[BURST] >= 3):
                pts = 2.5 * counter_mult
                score += pts
                reasons.append((pts, "punish_immobile"))

            # 6. Sinergias clásicas de composición
            if cand == "Yasuo" and ally_has_knockup:
                score += 4.5
                reasons.append((4.5, "knockup_synergy"))
            if "knockup" in tags and "Yasuo" in norm_allies:
                score += 4.2
                reasons.append((4.2, "combo_with_yasuo"))
            if ally_has_hypercarry and norm_role == "Support" and v[PEEL] >= 3:
                score += 4.2
                reasons.append((4.2, "protect_hypercarry"))
            if "hypercarry" in tags and any(a in {"Lulu", "Milio", "Yuumi", "Janna", "Braum"} for a in norm_allies):
                score += 3.8
                reasons.append((3.8, "enchanter_hypercarry_combo"))

            # 7. Bono OTP (solo si es viable en la línea asignada y disponible)
            if otp_available and cand == norm_otp:
                score += 9.0
                reasons.append((9.0, "otp_priority"))

            score += v[BLIND_SAFE] * 0.15 + v[CC] * 0.10
            top_reasons = [r for _, r in sorted(reasons, key=lambda x: x[0], reverse=True)[:3]]
            if not top_reasons:
                top_reasons = ["balanced_meta_pick"]

            scored.append((round(score, 2), cand, top_reasons))

        scored.sort(key=lambda x: (-x[0], x[1]))
        top_picks = []
        for sc, name, rsn in scored[:top_k]:
            c_info = self.champions[name]
            adj_items = self._inject_situational_items(
                c_info.get("items", []), c_info["vec"], need_anti_heal, need_anti_shield
            )
            top_picks.append({
                "name": name,
                "score": sc,
                "runes": c_info["runes"],
                "items": adj_items,
                "reasons": rsn,
            })

        win_con, danger = ("control_objetivos", "draft_abierto")
        if top_picks:
            win_con, danger = self._build_tactical_diagnosis(
                top1_name=top_picks[0]["name"],
                top1_reasons=top_picks[0]["reasons"],
                lane_rival=lane_rival,
                norm_allies=norm_allies,
                norm_enemies=norm_enemies,
                enemy_tanks=enemy_tanks,
                enemy_high_mob=enemy_high_mob,
                enemy_burst=enemy_burst,
                need_anti_heal=need_anti_heal,
                need_anti_shield=need_anti_shield,
            )

        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        return {
            "lang": lang,
            "role": norm_role,
            "draft_phase": detected_phase,
            "my_slot": my_slot,
            "my_pick": norm_my_pick or "",
            "lane_rival": lane_rival,
            "win_con": win_con,
            "danger": danger,
            "need_anti_heal": need_anti_heal,
            "need_anti_shield": need_anti_shield,
            "otp": norm_otp or "",
            "otp_viable": otp_viable_in_role if norm_otp else True,
            "allies": norm_allies,
            "enemies": norm_enemies,
            "bans": norm_bans,
            "evaluated_candidates": len(candidates),
            "latency_ms": round(elapsed_ms, 3),
            "top3": top_picks,
        }


def run_demo_suite() -> None:
    engine = DraftMathEngine()
    scenarios = [
        (
            "1. Mid vs Alta Movilidad (Ahri/Akali) + Falta AP",
            dict(role="Mid", bans=["Zed", "Yuumi", "Darius"], allies=["Malphite", "Lee Sin", "Jinx"], enemies=["Ahri", "Vi", "Akali", "Ezreal"]),
        ),
        (
            "2. Support con Xayah aliada vs Blitzcrank (Debe priorizar Rakan/Morgana)",
            dict(role="Support", bans=["Lux"], allies=["Xayah", "Lee Sin"], enemies=["Blitzcrank", "Caitlyn", "Soraka"]),
        ),
        (
            "3. Dragon (ADC) vs Composición 3 Tanques + Soraka (Anti-heal automático)",
            dict(role="Dragon", bans=["Vayne", "Yuumi"], allies=["Lulu", "Orianna"], enemies=["Ornn", "Amumu", "Soraka", "Malphite"]),
        ),
        (
            "4. Baron vs Aatrox + Dr. Mundo (Anti-heal + Hard counter)",
            dict(role="Baron", bans=["Darius"], allies=["Orianna", "Vi"], enemies=["Aatrox", "Dr. Mundo", "Jinx"]),
        ),
        (
            "5. Jugador OTP Yasuo en Autofill Support (NO debe forzar Yasuo)",
            dict(role="Support", bans=["Lux"], allies=["Jinx"], enemies=["Leona", "Draven"], otp="Yasuo"),
        ),
    ]

    for title, kwargs in scenarios:
        res = engine.recommend(**kwargs)
        picks = ", ".join(f"{p['name']} ({p['score']} | {p['reasons']})" for p in res["top3"])
        print(f"\n=== {title} ===")
        print(
            f"Candidatos: {res['evaluated_candidates']} | Tiempo: {res['latency_ms']:.3f} ms | "
            f"Rival: {res['lane_rival']} | WinCon: {res['win_con']} | Danger: {res['danger']}"
        )
        print(f"Top 3: {picks}")
        print(f"Items PLAN A ({res['top3'][0]['name']}): {res['top3'][0]['items']}")


if __name__ == "__main__":
    run_demo_suite()
