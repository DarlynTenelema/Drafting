#!/usr/bin/env python3
"""
Motor de Razonamiento por Ramas V4 (Thinking Simbólico + Descubrimiento Automático).

Lee EXCLUSIVAMENTE del árbol de JSONs en la nube (`website/data/v4/`), diseñado como
referencia 1:1 para:
  - Dart (Libro y Laboratorio)
  - Kotlin (Index y Chatbot/Aureon)
  - Generador de datasets V4 (para entrenar el LLM local V4)

Capacidades clave:
  1. Carga selectiva por RAMAS: para Zed solo lee `assassin_ad` + `fighter_bruiser`,
     nunca pierde tiempo con ramas irrelevantes.
  2. Contexto de partida real: detecta 10 amenazas de la composición enemiga
     (heavy_tank, heavy_heal, heavy_shield, heavy_cc, heavy_ap, heavy_ad,
     heavy_crit, heavy_burst, heavy_poke, heavy_mobility).
  3. Descubrimiento automático de ítems/runas nuevos: si un futuro parche agrega un ítem
     a una rama con `scales_with` y `tags`, el motor lo puntúa y lo recomienda sin
     tener que editar 144 campeones ni reentrenar la IA.
  4. Adaptación dinámica completa:
     - Hechizos de invocador (2)
     - Botas Nivel 3 oficiales de Wild Rift 7.3+
     - Runas con swaps situacionales explicados (Derribado, Perseverancia, Fuerzas renovadas, etc.)
     - Build completa de 5 objetos (3 core + 2 situacionales/descubiertos) con cero violaciones
       de `core/rules.json` (sin maná en campeones sin maná, sin pasivas únicas duplicadas,
       sin armadura vs full AP ni RM vs full AD).
"""

from __future__ import annotations

import json
import re
import time
import unicodedata
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_DATA_DIR = ROOT / "website" / "data" / "v4"

# Índices del vector de 16 dimensiones (idéntico a core/synergies_counters.json)
AD, AP, TANK, CC, ENGAGE, PEEL, MOBILITY, BURST = 0, 1, 2, 3, 4, 5, 6, 7
ANTI_TANK, BLIND_SAFE, POKE_RANGE, EARLY_LANE, LATE_SCALING = 8, 9, 10, 11, 12
SUSTAIN_HEAL, SHIELD_HEAVY, ANTI_DASH_ZONE = 13, 14, 15


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    s = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return re.sub(r"[^a-z0-9]+", "", s)


class DraftReasoningEngineV4:
    """Motor unificado de razonamiento por ramas sobre `website/data/v4/`."""

    def __init__(self, data_dir: Path | str = DEFAULT_DATA_DIR) -> None:
        self.data_dir = Path(data_dir)
        self.manifest = self._load("manifest.json")
        self.rules = self._load("core/rules.json")
        self.taxonomy = self._load("core/taxonomy.json")
        self.synergies = self._load("core/synergies_counters.json")
        self.champions_doc = self._load("champions/index.json")
        self.champions: Dict[str, Any] = self.champions_doc["champions"]
        self.keystones_doc = self._load("catalog/runes/keystones.json")
        self.minor_trees_doc = self._load("catalog/runes/minor_trees.json")
        self.spells_doc = self._load("catalog/spells.json")
        self.boots_doc = self._load("catalog/items/boots_tier3.json")

        # Rama de mundo/mapa/meta (V4.1+: Dragones, Nashor, Heraldo, Torres y Meta del Parche)
        self.world_objectives = self._load_optional("world/objectives_monsters.json")
        self.world_structures = self._load_optional("world/structures_map.json")
        self.world_patch_meta = self._load_optional("world/patch_meta.json")

        # Caché perezoso (lazy) de ramas de ítems y builds OTP por línea
        self._item_branches_cache: Dict[str, List[Dict[str, Any]]] = {}
        self._otp_lane_cache: Dict[str, Dict[str, Any]] = {}

        # Lookup normalizado de campeones (nombre oficial + aliases)
        self._champ_lookup: Dict[str, str] = {}
        self._rebuild_champion_lookup()

        # Triggers situacionales 100% data-driven desde core/taxonomy.json
        self.trigger_weights: Dict[str, Tuple[Set[str], float, str]] = {}
        for trig_id, cfg in self.taxonomy.get("situational_triggers", {}).items():
            it_tags = set(cfg.get("item_tags", []))
            if it_tags:
                self.trigger_weights[trig_id] = (
                    it_tags,
                    float(cfg.get("weight", 4.0)),
                    str(cfg.get("reason_es", f"responde a la amenaza {trig_id}")),
                )

        # Reglas normalizadas
        self.manaless_norm: Set[str] = {norm(c) for c in self.rules.get("manaless_champions", [])}
        self.mana_items_norm: Set[str] = {norm(i) for i in self.rules.get("mana_items", [])}
        self.never_vs_ap_norm: Set[str] = {norm(i) for i in self.rules.get("never_against_ap", [])}
        self.never_vs_ad_norm: Set[str] = {norm(i) for i in self.rules.get("never_against_ad", [])}
        self.crit_champs_norm: Set[str] = {norm(c) for c in self.rules.get("crit_champions", [])}
        self.passive_groups: Dict[str, Set[str]] = {
            g: {norm(i) for i in items}
            for g, items in self.rules.get("unique_passive_groups", {}).items()
        }

    def _load(self, rel_path: str) -> Dict[str, Any]:
        with (self.data_dir / rel_path).open("r", encoding="utf-8") as f:
            return json.load(f)

    def _load_optional(self, rel_path: str) -> Dict[str, Any]:
        p = self.data_dir / rel_path
        if not p.exists():
            return {}
        with p.open("r", encoding="utf-8") as f:
            return json.load(f)

    def _rebuild_champion_lookup(self) -> None:
        self._champ_lookup.clear()
        for name, cdata in self.champions.items():
            self._champ_lookup[norm(name)] = name
            for alias in cdata.get("aliases", []):
                if alias:
                    self._champ_lookup[norm(alias)] = name

    def register_champion_dynamic(self, champ_entry: Dict[str, Any]) -> str:
        """Inyecta un campeón nuevo en caliente (ej. Aphelios o Sejuani) sin tocar el resto del catálogo."""
        cname = champ_entry["name"]
        self.champions[cname] = champ_entry
        if champ_entry.get("resource") == "manaless":
            self.manaless_norm.add(norm(cname))
        if "crit" in champ_entry.get("scales_with", []):
            self.crit_champs_norm.add(norm(cname))
        self._rebuild_champion_lookup()
        return cname

    def resolve_champion(self, name: str) -> Optional[str]:
        return self._champ_lookup.get(norm(name))

    def get_item_branch(self, branch_id: str) -> List[Dict[str, Any]]:
        if branch_id not in self._item_branches_cache:
            rel = self.taxonomy["item_branches"].get(branch_id)
            if not rel:
                return []
            doc = self._load(rel)
            self._item_branches_cache[branch_id] = doc.get("upgraded_items", [])
        return self._item_branches_cache[branch_id]

    def get_otp_builds_for_lane(self, lane: str) -> Dict[str, Any]:
        key = lane.lower()
        if key not in self._otp_lane_cache:
            self._otp_lane_cache[key] = self._load(f"champions/otp_builds/{key}.json").get("champions", {})
        return self._otp_lane_cache[key]

    def _item_passive_groups(self, item_name: str, item_meta: Optional[Dict[str, Any]] = None) -> Set[str]:
        n = norm(item_name)
        groups = {g for g, members in self.passive_groups.items() if n in members}
        if item_meta:
            declared = str(item_meta.get("unique_passive_group") or "").strip()
            if declared:
                groups.add(declared)
        return groups

    @staticmethod
    def _is_item_new(item_meta: Optional[Dict[str, Any]]) -> bool:
        if not item_meta:
            return False
        if item_meta.get("is_new"):
            return True
        ps = item_meta.get("patch_status")
        return bool(isinstance(ps, dict) and ps.get("is_new"))

    def _analyze_enemy_context(
        self,
        enemies: List[str],
        lane_rival: Optional[str] = None,
    ) -> Dict[str, Any]:
        """Detecta las amenazas reales de la composición enemiga."""
        tanks = 0
        healers = 0
        shielders = 0
        hard_cc = 0
        med_cc = 0
        ap_threats = 0
        ad_threats = 0
        ap_total = 0
        ad_total = 0
        crit_users = 0
        bursters = 0
        pokers = 0
        mobile = 0
        stealth_users = 0
        split_pushers = 0

        for e in enemies:
            c = self.champions.get(e)
            if not c:
                continue
            v = c["vec"]
            tags = set(c.get("tags", []))
            if v[TANK] >= 2:
                tanks += 1
            if v[SUSTAIN_HEAL] >= 3 or "heavy_heal" in tags:
                healers += 1
            if v[SHIELD_HEAVY] >= 3 or "heavy_shield" in tags:
                shielders += 1
            if v[CC] >= 3:
                hard_cc += 1
            if v[CC] >= 2:
                med_cc += 1
            if v[AP] >= 2:
                ap_threats += 1
            if v[AD] >= 2:
                ad_threats += 1
            ap_total += v[AP]
            ad_total += v[AD]
            if norm(e) in self.crit_champs_norm:
                crit_users += 1
            if v[BURST] >= 3:
                bursters += 1
            if v[POKE_RANGE] >= 3:
                pokers += 1
            if v[MOBILITY] >= 3:
                mobile += 1
            if "stealth_invis" in tags:
                stealth_users += 1
            if "split_push_threat" in tags:
                split_pushers += 1

        rival_poke = False
        if lane_rival and lane_rival in self.champions:
            rival_poke = self.champions[lane_rival]["vec"][POKE_RANGE] >= 3

        flags: List[str] = []
        if tanks >= 2:
            flags.append("heavy_tank")
        if healers >= 1:
            flags.append("heavy_heal")
        if shielders >= 2:
            flags.append("heavy_shield")
        if hard_cc >= 2 or med_cc >= 3:
            flags.append("heavy_cc")
        if ap_threats >= 3 or (len(enemies) >= 3 and ap_total >= ad_total + 4):
            flags.append("heavy_ap")
        if ad_threats >= 3 or (len(enemies) >= 3 and ad_total >= ap_total + 4):
            flags.append("heavy_ad")
        if crit_users >= 2:
            flags.append("heavy_crit")
        if bursters >= 2:
            flags.append("heavy_burst")
        if rival_poke or pokers >= 2:
            flags.append("heavy_poke")
        if mobile >= 2:
            flags.append("heavy_mobility")
        if stealth_users >= 1:
            flags.append("heavy_stealth")
        if split_pushers >= 1:
            flags.append("heavy_splitpush")

        return {
            "flags": flags,
            "counts": {
                "tanks": tanks,
                "healers": healers,
                "shielders": shielders,
                "cc_sources": med_cc,
                "ap_threats": ap_threats,
                "ad_threats": ad_threats,
                "crit_users": crit_users,
                "bursters": bursters,
                "pokers": pokers,
                "mobile": mobile,
            },
        }

    def _select_spells(
        self,
        champ_data: Dict[str, Any],
        role: str,
        flags: Set[str],
    ) -> Tuple[List[str], str]:
        spells_cfg = champ_data.get("spells_by_role", {}).get(role) or next(
            iter(champ_data.get("spells_by_role", {}).values()),
            {"primary": ["Destello", "Prender"], "situational": {}},
        )
        primary = list(spells_cfg.get("primary", ["Destello", "Prender"]))
        sit = spells_cfg.get("situational", {})

        if role == "Jungle":
            return primary, "Castigo obligatorio en Jungla + Destello para asegurar objetivos y jugadas."

        if "heavy_cc" in flags and "vs_cc" in sit:
            return list(sit["vs_cc"]), "Cambio a Purificar por la alta cantidad de control de adversario (CC) enemigo."
        if "heavy_burst" in flags and "vs_assassin" in sit:
            return list(sit["vs_assassin"]), "Cambio a Extenuación para anular la ráfaga de asesinos/burst enemigos."
        if "heavy_burst" in flags and "vs_burst" in sit:
            return list(sit["vs_burst"]), "Cambio a Barrera para absorber el burst enemigo en intercambios clave."
        if "heavy_heal" in flags and "kill_pressure" in sit and "Prender" in sit["kill_pressure"]:
            return list(sit["kill_pressure"]), "Prender priorizado para cortar curaciones tempranas en línea y peleas."

        return primary, f"Combinación óptima estándar para {role}."

    def _select_boots(
        self,
        champ_data: Dict[str, Any],
        flags: Set[str],
    ) -> Dict[str, Any]:
        """Elige la mejor Bota Nivel 3 oficial de Wild Rift 7.3+ según composición enemiga y rama."""
        branches = set(champ_data["branches"])
        is_manaless = champ_data["resource"] == "manaless"
        tier3_boots = self.boots_doc.get("tier3_boots", [])

        best_boot = None
        best_score = -999.0
        best_reason = ""

        for boot in tier3_boots:
            bname = boot["name"]
            bn = norm(bname)
            btags = set(boot.get("tags", []))
            bbranches = set(boot.get("good_for_branches", []))

            # Reglas duras anti-error
            if "heavy_ap" in flags and bn in self.never_vs_ap_norm:
                continue
            if "heavy_ad" in flags and bn in self.never_vs_ad_norm:
                continue
            if is_manaless and "mana" in btags:
                continue

            score = 0.0
            reasons: List[str] = []

            if branches & bbranches:
                score += 2.0
            if "heavy_ap" in flags and "anti_ap" in btags:
                score += 6.0
                reasons.append("bloquea el alto daño mágico enemigo con escudo mágico")
            elif "heavy_ad" in flags and "anti_ad" in btags:
                score += 6.0
                reasons.append("mitiga el fuerte daño físico enemigo con armadura y escudo físico")
            elif "heavy_crit" in flags and "anti_ad" in btags:
                score += 4.5
                reasons.append("reduce el impacto de los tiradores/críticos enemigos")
            elif "heavy_burst" in flags and ("anti_ap" in btags or "anti_ad" in btags):
                score += 2.5
                reasons.append("da supervivencia extra frente a composiciones de ráfaga")

            # Preferencias ofensivas si no hay amenaza elemental dominante
            if "heavy_ap" not in flags and "heavy_ad" not in flags:
                if "marksman" in branches and "as_boots" in btags:
                    score += 3.5
                    reasons.append("maximiza velocidad de ataque y movilidad de tirador")
                elif "mage_ap" in branches and "ap_boots" in btags:
                    score += 3.5
                    reasons.append("aporta penetración mágica plana y mayor daño en habilidades")
                elif "assassin_ad" in branches and "ad_boots" in btags:
                    score += 3.5
                    reasons.append("otorga letalidad y velocidad de rotación fuera de combate")
                elif "support_utility" in branches and "haste_boots" in btags:
                    score += 3.5
                    reasons.append("reduce enfriamientos de habilidades y hechizos de invocador")
                elif "fighter_bruiser" in branches and ("sustain_boots" in btags or "anti_ad" in btags):
                    score += 2.8
                    reasons.append("equilibra aguante y daño sostenido en peleas largas")
                elif "tank_resistances" in branches and ("anti_ad" in btags or "anti_ap" in btags):
                    score += 3.0
                    reasons.append("refuerza tu resistencia de primera línea")

            if score > best_score:
                best_score = score
                best_boot = boot
                best_reason = reasons[0] if reasons else "mejor sinergia con tu arquetipo"

        if not best_boot:
            best_boot = tier3_boots[0]
            best_reason = "opción versátil de Nivel 3"

        return {
            "tier3_name": best_boot["name"],
            "evolves_from": best_boot.get("evolves_from", ""),
            "cost": best_boot.get("cost", 2200),
            "reason": best_reason.capitalize(),
        }

    def _adapt_runes(
        self,
        base_runes: str,
        champ_data: Dict[str, Any],
        flags: Set[str],
    ) -> Tuple[str, List[Dict[str, str]]]:
        """Aplica swaps situacionales de runas oficiales según las amenazas enemigas."""
        parts = [p.strip() for p in base_runes.split("|") if p.strip()]
        if len(parts) < 3:
            return base_runes, []

        keystone = parts[0]
        primary_block = parts[1]
        secondary_block = parts[2]
        adaptations: List[Dict[str, str]] = []
        branches = set(champ_data["branches"])

        def replace_in_block(block: str, old_rune: str, new_rune: str, reason: str) -> str:
            if old_rune in block and new_rune not in block:
                adaptations.append({"from": old_rune, "to": new_rune, "reason": reason})
                return block.replace(old_rune, new_rune)
            return block

        # 1. Contra tanques (heavy_tank): Golpe de gracia -> Derribado (en Precisión)
        if "heavy_tank" in flags:
            primary_block = replace_in_block(
                primary_block,
                "Golpe de gracia",
                "Derribado",
                "Hay 2+ tanques enemigos: Derribado amplifica tu daño contra objetivos de mucha vida.",
            )
            if "assassin_ad" in branches and keystone == "Electrocutar":
                adaptations.append({
                    "from": "Electrocutar",
                    "to": "Conquistador",
                    "reason": "Contra varios tanques, Conquistador rinde mucho mejor en peleas extendidas que el burst corto de Electrocutar.",
                })
                keystone = "Conquistador"

        # 2. Contra mucho poke (heavy_poke): Revestimiento de huesos -> Fuerzas renovadas
        if "heavy_poke" in flags:
            primary_block = replace_in_block(
                primary_block,
                "Revestimiento de huesos",
                "Fuerzas renovadas",
                "Rival con alto hostigamiento a distancia: Fuerzas renovadas te regenera vida constante en línea.",
            )
            secondary_block = replace_in_block(
                secondary_block,
                "Revestimiento de huesos",
                "Fuerzas renovadas",
                "Rival con alto hostigamiento a distancia: Fuerzas renovadas te regenera vida constante en línea.",
            )

        # 3. Contra mucho CC (heavy_cc): Sobrecrecimiento / Revitalizar / Orbe anulador -> Perseverancia (Valor)
        if "heavy_cc" in flags:
            for target in ("Sobrecrecimiento", "Revitalizar", "Orbe anulador"):
                if target in secondary_block and "Valor:" in secondary_block:
                    secondary_block = replace_in_block(
                        secondary_block,
                        target,
                        "Perseverancia",
                        "Composición rival con alto CC: Perseverancia te da tenacidad permanente y resistencias al ser inmovilizado.",
                    )
                    break
            else:
                if "Valor:" in primary_block:
                    for target in ("Sobrecrecimiento", "Revitalizar"):
                        if target in primary_block:
                            primary_block = replace_in_block(
                                primary_block,
                                target,
                                "Perseverancia",
                                "Composición rival con alto CC: Perseverancia aporta tenacidad y defensas extra.",
                            )
                            break

        # 4. Contra mucho burst (heavy_burst) si no hay poke dominante: asegurar defensa
        if "heavy_burst" in flags and "heavy_poke" not in flags:
            secondary_block = replace_in_block(
                secondary_block,
                "Fuerzas renovadas",
                "Revestimiento de huesos",
                "Rival con daño explosivo: Revestimiento de huesos mitiga el combo inicial.",
            )

        adapted = f"{keystone} | {primary_block} | {secondary_block}"
        return adapted, adaptations

    def _assemble_full_build(
        self,
        champ_name: str,
        champ_data: Dict[str, Any],
        role: str,
        flags: Set[str],
        override_branch_items: Optional[Dict[str, List[Dict[str, Any]]]] = None,
    ) -> Tuple[List[Dict[str, Any]], List[str]]:
        """
        Ensambla una build completa de 5 objetos:
          - 3 objetos core (filtrados por reglas anti-error)
          - 2 objetos situacionales elegidos dinámicamente SOLO desde las ramas del campeón
            (descubriendo automáticamente cualquier objeto nuevo que aparezca en el JSON).
        """
        branches = list(champ_data["branches"])
        champ_scales = set(champ_data["scales_with"])
        is_manaless = champ_data["resource"] == "manaless"

        # Cargar build OTP base del rol
        otp_lane = self.get_otp_builds_for_lane(role)
        champ_otp = otp_lane.get(champ_name)
        if champ_otp and champ_otp.get("builds"):
            base_core = list(champ_otp["builds"][0]["core_items"])
        else:
            base_core = list(champ_data.get("default_items", []))

        # Recolectar candidatos ÚNICAMENTE de las ramas relevantes del campeón
        candidate_pool: Dict[str, Dict[str, Any]] = {}
        queried_branches: List[str] = []
        for b in branches:
            queried_branches.append(b)
            items_in_branch = (
                override_branch_items[b]
                if override_branch_items and b in override_branch_items
                else self.get_item_branch(b)
            )
            for it in items_in_branch:
                candidate_pool[norm(it["name"])] = it

        # Si el campeón es frontline/bruiser y necesita defensa elemental fuerte, sumar tank_resistances
        if ("heavy_ap" in flags or "heavy_ad" in flags or "heavy_crit" in flags) and (
            "fighter_bruiser" in branches or "tank_resistances" in branches
        ) and "tank_resistances" not in queried_branches:
            queried_branches.append("tank_resistances")
            t_items = (
                override_branch_items["tank_resistances"]
                if override_branch_items and "tank_resistances" in override_branch_items
                else self.get_item_branch("tank_resistances")
            )
            for it in t_items:
                candidate_pool.setdefault(norm(it["name"]), it)

        selected: List[Dict[str, Any]] = []
        selected_norms: Set[str] = set()
        used_passive_groups: Set[str] = set()

        def can_add(item_name: str, item_meta: Optional[Dict[str, Any]] = None) -> bool:
            n = norm(item_name)
            if n in selected_norms:
                return False
            if is_manaless and (n in self.mana_items_norm or (item_meta and "manaless" in item_meta.get("forbidden_if", []))):
                return False
            if "heavy_ap" in flags and "heavy_ad" not in flags and n in self.never_vs_ap_norm:
                return False
            if "heavy_ad" in flags and "heavy_ap" not in flags and n in self.never_vs_ad_norm:
                return False
            groups = self._item_passive_groups(item_name, item_meta)
            if groups & used_passive_groups:
                return False
            return True

        def add_item(item_name: str, slot_role: str, reason: str, discovered: bool = False) -> None:
            n = norm(item_name)
            selected_norms.add(n)
            meta = candidate_pool.get(n)
            used_passive_groups.update(self._item_passive_groups(item_name, meta))
            selected.append({
                "slot": len(selected) + 1,
                "name": item_name,
                "role_in_build": slot_role,
                "reason": reason,
                "is_new_discovery": discovered or self._is_item_new(meta),
                "tags": meta.get("tags", []) if meta else [],
            })

        # Catálogo global vivo para descartar automáticamente ítems eliminados por Riot
        active_catalog_norms: Set[str] = set()
        for b_id in self.taxonomy.get("item_branches", {}):
            if b_id == "boots_tier3":
                continue
            b_items = (
                override_branch_items[b_id]
                if override_branch_items and b_id in override_branch_items
                else self.get_item_branch(b_id)
            )
            for it in b_items:
                active_catalog_norms.add(norm(it["name"]))

        # 1. Colocar los 3 core (respetando reglas anti-error y catálogo vivo)
        for core_name in base_core:
            if len(selected) >= 3:
                break
            c_norm = norm(core_name)
            if active_catalog_norms and c_norm not in active_catalog_norms:
                continue
            meta = candidate_pool.get(c_norm)
            if can_add(core_name, meta):
                add_item(core_name, "core", f"Objeto núcleo de {champ_name} en {role}.")

        # 2. Puntuar TODOS los ítems de las ramas del campeón usando triggers data-driven de core/taxonomy.json
        tag_weights = self.trigger_weights

        # Evitar repetir la misma necesidad situacional dos veces (ej. dos anti-heal)
        fulfilled_needs: Set[str] = set()
        for s in selected:
            stags = set(s.get("tags", []))
            for need, (need_tags, _, _) in tag_weights.items():
                if stags & need_tags:
                    fulfilled_needs.add(need)

        while len(selected) < 5:
            best_item = None
            best_score = -999.0
            best_reason = ""
            best_need = None

            for n, it in candidate_pool.items():
                if not can_add(it["name"], it):
                    continue
                it_tags = set(it.get("tags", []))
                it_scales = set(it.get("scales_with", []))
                is_new_it = self._is_item_new(it)

                # Afinidad de escalado con el campeón (clave para K'Sante / ítems nuevos)
                scale_overlap = len(champ_scales & it_scales)
                score = scale_overlap * 1.4
                matched_reasons: List[str] = []
                matched_need: Optional[str] = None

                # Bonus si es un objeto nuevo de parche con alta afinidad al campeón
                if is_new_it and scale_overlap >= 2:
                    score += 3.5
                    matched_reasons.append(f"nuevo objeto del parche con fuerte sinergia en {', '.join(sorted(champ_scales & it_scales))}")

                # Puntuación por necesidades situacionales de la partida
                for flag in flags:
                    if flag in tag_weights and flag not in fulfilled_needs:
                        need_tags, weight, desc = tag_weights[flag]
                        if it_tags & need_tags:
                            score += weight
                            matched_reasons.append(desc)
                            if matched_need is None:
                                matched_need = flag

                # Sinergia natural cuando no hay necesidades urgentes pendientes
                if not matched_reasons:
                    if "anti_burst" in it_tags:
                        score += 2.0
                        matched_reasons.append("aporta seguro defensivo en peleas de equipo tardías")
                    elif "anti_tank" in it_tags:
                        score += 1.8
                        matched_reasons.append("asegura escalado de daño en juego tardío")
                    elif "sustain" in it_tags:
                        score += 1.5
                        matched_reasons.append("aumenta tu permanencia en peleas prolongadas")
                    else:
                        matched_reasons.append("complementa tus estadísticas principales de rama")

                if score > best_score:
                    best_score = score
                    best_item = it
                    best_reason = "; ".join(matched_reasons[:2]).capitalize() + "."
                    best_need = matched_need

            if not best_item:
                break
            if best_need:
                fulfilled_needs.add(best_need)
            add_item(
                best_item["name"],
                "situational",
                best_reason,
                discovered=self._is_item_new(best_item),
            )

        return selected, queried_branches

    def analyze_matchup(
        self,
        champion: str,
        role: str,
        allies: List[str],
        enemies: List[str],
        lane_rival: Optional[str] = None,
        override_branch_items: Optional[Dict[str, List[Dict[str, Any]]]] = None,
    ) -> Dict[str, Any]:
        """Punto de entrada unificado para Libro, Laboratorio, Index y Chatbot."""
        t0 = time.perf_counter()

        champ_name = self.resolve_champion(champion)
        if not champ_name:
            raise ValueError(f"Campeón no reconocido en el catálogo oficial: {champion}")

        champ_data = self.champions[champ_name]
        norm_role = role if role in champ_data["roles"] else champ_data["roles"][0]
        clean_allies = [self.resolve_champion(a) for a in allies]
        clean_allies = [a for a in clean_allies if a and a != champ_name]
        clean_enemies = [self.resolve_champion(e) for e in enemies]
        clean_enemies = [e for e in clean_enemies if e and e != champ_name]
        resolved_rival = self.resolve_champion(lane_rival) if lane_rival else None

        # 1. Analizar amenazas enemigas
        enemy_ctx = self._analyze_enemy_context(clean_enemies, lane_rival=resolved_rival)
        flags = set(enemy_ctx["flags"])

        # 2. Hechizos de invocador dinámicos
        spells, spells_reason = self._select_spells(champ_data, norm_role, flags)

        # 3. Botas Nivel 3 dinámicas
        boots = self._select_boots(champ_data, flags)

        # 4. Runas con swaps situacionales (soporta campeones nuevos sin build OTP previa)
        otp_lane = self.get_otp_builds_for_lane(norm_role)
        base_runes = (
            otp_lane[champ_name]["builds"][0]["runes"]
            if champ_name in otp_lane and otp_lane[champ_name].get("builds")
            else champ_data.get("default_runes", "")
        )
        if not base_runes:
            base_runes = self._infer_default_runes_for_new_champion(champ_data)
        runes, rune_adaptations = self._adapt_runes(base_runes, champ_data, flags)

        # 5. Build completa de 5 ítems navegando SOLO las ramas del campeón
        full_build, queried_branches = self._assemble_full_build(
            champ_name=champ_name,
            champ_data=champ_data,
            role=norm_role,
            flags=flags,
            override_branch_items=override_branch_items,
        )

        latency_ms = round((time.perf_counter() - t0) * 1000.0, 3)

        world_meta_summary = {
            "game_pace": self.world_patch_meta.get("game_pace", "mid_snowball"),
            "objective_priority": self.world_patch_meta.get("objective_priority_order", [])[:3],
            "macro_tip": (self.world_patch_meta.get("macro_rules") or [""])[0],
        }

        # Contexto ultra-compacto listo para inyectar a la IA Local V4 (1-2 s)
        slm_v4_context = {
            "patch": self.manifest["patch"],
            "champion": champ_name,
            "role": norm_role,
            "lane_rival": resolved_rival or (clean_enemies[0] if clean_enemies else ""),
            "allies": clean_allies,
            "enemies": clean_enemies,
            "threats": sorted(flags),
            "spells": spells,
            "boots": boots["tier3_name"],
            "runes": runes,
            "rune_swaps": [f"{a['from']}->{a['to']}" for a in rune_adaptations],
            "items": [it["name"] for it in full_build],
            "key_adaptations": [
                f"{it['name']}: {it['reason']}"
                for it in full_build
                if it["role_in_build"] == "situational" or it["is_new_discovery"]
            ],
            "world_meta": world_meta_summary,
        }

        return {
            "patch": self.manifest["patch"],
            "champion": champ_name,
            "role": norm_role,
            "latency_ms": latency_ms,
            "reasoning_trace": {
                "branches_queried": queried_branches,
                "champion_scales_with": champ_data["scales_with"],
                "resource": champ_data["resource"],
                "detected_threats": sorted(flags),
                "enemy_counts": enemy_ctx["counts"],
            },
            "spells": {"selected": spells, "reason": spells_reason},
            "boots": boots,
            "runes": {"page": runes, "adaptations": rune_adaptations},
            "full_build": full_build,
            "world_meta": world_meta_summary,
            "slm_v4_prompt_context": slm_v4_context,
        }

    def _infer_default_runes_for_new_champion(self, champ_data: Dict[str, Any]) -> str:
        """Genera una página oficial de runas desde catalog/runes/ si un campeón nuevo aún no tiene build OTP."""
        branches = set(champ_data.get("branches", []))
        best_ks = "Conquistador"
        for ks in self.keystones_doc.get("keystones", []):
            if branches & set(ks.get("good_for_branches", [])):
                best_ks = ks["name"]
                break
        if "marksman" in branches:
            return f"{best_ks} | Precisión: Brutal, Golpe de gracia, Leyenda: Presteza | Valor: Revestimiento de huesos"
        if "tank_resistances" in branches:
            return f"{best_ks} | Valor: Coraje del coloso, Revestimiento de huesos, Sobrecrecimiento | Precisión: Triunfo"
        if "mage_ap" in branches:
            return f"{best_ks} | Dominación: Golpe bajo, Tirano, Colección de globos oculares | Inspiración: Trascendencia"
        if "support_utility" in branches:
            return f"{best_ks} | Valor: Fuente de vida, Revestimiento de huesos, Revitalizar | Inspiración: Trascendencia"
        return f"{best_ks} | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos"


if __name__ == "__main__":
    engine = DraftReasoningEngineV4()
    sample = engine.analyze_matchup(
        champion="Zed",
        role="Mid",
        allies=["Lee Sin", "Jinx", "Lulu", "Gnar"],
        enemies=["Ornn", "Amumu", "Galio", "Ezreal", "Braum"],
        lane_rival="Galio",
    )
    print(json.dumps(sample, ensure_ascii=False, indent=2))
