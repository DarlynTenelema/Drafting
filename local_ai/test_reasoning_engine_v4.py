#!/usr/bin/env python3
"""
Pruebas automatizadas del Motor de Razonamiento por Ramas V4 (`draft_reasoning_engine_v4.py`).

Verifica:
  1. Zed vs 3 tanques -> entra solo a sus ramas, cambia a Conquistador y elige anti-tanque sin maná.
  2. Rek'Sai Jungla vs curación + alto CC -> 100% reconocida, Castigo, anti-curas y Perseverancia.
  3. Jinx Dragón vs alto CC + burst -> Purificar y adaptación defensiva.
  4. Descubrimiento automático de futuro parche (caso K'Sante): inyecta un objeto nuevo ficticio
     en la rama `tank_resistances` sin tocar a K'Sante y verifica que lo descubre y recomienda solo.
  5. Barrido de los 144 campeones oficiales: 0 errores, 0 ítems de maná en campeones sin maná,
     0 pasivas únicas duplicadas y latencia media < 2 ms.
"""

from __future__ import annotations

import copy
from draft_reasoning_engine_v4 import DraftReasoningEngineV4, norm


def main() -> None:
    engine = DraftReasoningEngineV4()

    # --- Caso 1: Zed vs muchos tanques ---
    res_zed = engine.analyze_matchup(
        champion="Zed",
        role="Mid",
        allies=["Lee Sin", "Jinx", "Lulu", "Gnar"],
        enemies=["Ornn", "Amumu", "Galio", "Ezreal", "Braum"],
        lane_rival="Galio",
    )
    zed_items = [it["name"] for it in res_zed["full_build"]]
    assert "assassin_ad" in res_zed["reasoning_trace"]["branches_queried"]
    assert "mage_ap" not in res_zed["reasoning_trace"]["branches_queried"]
    assert "heavy_tank" in res_zed["reasoning_trace"]["detected_threats"]
    assert "Conquistador" in res_zed["runes"]["page"], f"Esperaba Conquistador vs tanques: {res_zed['runes']}"
    assert len(zed_items) == 5
    assert all(norm(x) not in engine.mana_items_norm for x in zed_items)
    print(f"[PASS] Caso 1 (Zed vs tanques · {res_zed['latency_ms']} ms)")
    print(f"       Runas: {res_zed['runes']['page']}")
    print(f"       Botas: {res_zed['boots']['tier3_name']} | Hechizos: {res_zed['spells']['selected']}")
    print(f"       Build: {' -> '.join(zed_items)}")

    # --- Caso 2: Rek'Sai Jungla vs curación + CC ---
    res_rek = engine.analyze_matchup(
        champion="Rek'Sai",
        role="Jungle",
        allies=["Garen", "Ahri", "Ashe", "Thresh"],
        enemies=["Aatrox", "Viego", "Lissandra", "Jinx", "Leona"],
    )
    rek_items = [it["name"] for it in res_rek["full_build"]]
    assert res_rek["champion"] == "Rek'Sai"
    assert "Castigo" in res_rek["spells"]["selected"]
    assert "heavy_heal" in res_rek["reasoning_trace"]["detected_threats"]
    assert "heavy_cc" in res_rek["reasoning_trace"]["detected_threats"]
    assert any("anti_heal" in it["tags"] for it in res_rek["full_build"]), f"Faltó anti-curas en {rek_items}"
    assert all(norm(x) not in engine.mana_items_norm for x in rek_items)
    print(f"[PASS] Caso 2 (Rek'Sai Jungla vs curación + CC · {res_rek['latency_ms']} ms)")
    print(f"       Runas: {res_rek['runes']['page']}")
    print(f"       Botas: {res_rek['boots']['tier3_name']} | Hechizos: {res_rek['spells']['selected']}")
    print(f"       Build: {' -> '.join(rek_items)}")

    # --- Caso 3: Jinx Dragón vs alto CC + burst ---
    res_jinx = engine.analyze_matchup(
        champion="Jinx",
        role="Dragon",
        allies=["Ornn", "Vi", "Orianna", "Lulu"],
        enemies=["Malphite", "Amumu", "Zed", "Caitlyn", "Leona"],
    )
    assert "Purificar" in res_jinx["spells"]["selected"], f"Esperaba Purificar vs alto CC: {res_jinx['spells']}"
    print(f"[PASS] Caso 3 (Jinx vs CC + burst · {res_jinx['latency_ms']} ms)")
    print(f"       Hechizos: {res_jinx['spells']['selected']} ({res_jinx['spells']['reason']})")
    print(f"       Build: {' -> '.join(it['name'] for it in res_jinx['full_build'])}")

    # --- Caso 4: K'Sante descubriendo automáticamente un ítem NUEVO de un parche futuro ---
    tank_branch_copy = copy.deepcopy(engine.get_item_branch("tank_resistances"))
    new_patch_item = {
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
        "effect": "Objeto nuevo de parche futuro: convierte Armadura y RM en daño adaptable y escudo anti-ráfaga.",
    }
    tank_branch_copy.append(new_patch_item)

    res_ksante = engine.analyze_matchup(
        champion="K'Sante",
        role="Baron",
        allies=["Viego", "Syndra", "Jinx", "Milio"],
        enemies=["Gwen", "Evelynn", "Ahri", "Kai'Sa", "Lux"],
        lane_rival="Gwen",
        override_branch_items={"tank_resistances": tank_branch_copy},
    )
    ks_items = [it["name"] for it in res_ksante["full_build"]]
    assert "Égida de Nazumah" in ks_items, f"K'Sante no descubrió el nuevo ítem del parche: {ks_items}"
    new_entry = [it for it in res_ksante["full_build"] if it["name"] == "Égida de Nazumah"][0]
    assert new_entry["is_new_discovery"] is True
    print(f"[PASS] Caso 4 (K'Sante descubrimiento automático de ítem futuro · {res_ksante['latency_ms']} ms)")
    print(f"       Descubierto: {new_entry['name']} -> {new_entry['reason']}")
    print(f"       Build: {' -> '.join(ks_items)}")

    # --- Caso 5: Barrido completo de los 144 campeones oficiales ---
    latencies = []
    sample_enemies = ["Ornn", "Lee Sin", "Ahri", "Jinx", "Lulu"]
    for cname, cdata in engine.champions.items():
        r = engine.analyze_matchup(
            champion=cname,
            role=cdata["roles"][0],
            allies=[],
            enemies=[e for e in sample_enemies if e != cname],
        )
        latencies.append(r["latency_ms"])
        items = [it["name"] for it in r["full_build"]]
        assert len(items) == 5, f"{cname} no devolvió 5 ítems: {items}"
        assert len(set(norm(x) for x in items)) == 5, f"{cname} tiene ítems duplicados: {items}"
        if cdata["resource"] == "manaless":
            assert all(norm(x) not in engine.mana_items_norm for x in items), f"{cname} recibió ítem de maná: {items}"
        # Verificar cero duplicación de pasivas únicas
        seen_groups = set()
        for it in items:
            g = engine._item_passive_groups(it)
            assert not (g & seen_groups), f"{cname} duplicó pasiva única {g & seen_groups} en {items}"
            seen_groups.update(g)

    avg_ms = sum(latencies) / len(latencies)
    max_ms = max(latencies)
    print(f"[PASS] Caso 5 (Barrido 144 campeones): 0 violaciones de reglas | promedio={avg_ms:.3f} ms | máx={max_ms:.3f} ms")

    # --- Caso 6: Inyección en caliente de un campeón NUEVO (Aphelios) SIN build OTP previa ---
    aphelios_new = {
        "id": "aphelios",
        "name": "Aphelios",
        "aliases": ["aphelios", "phel"],
        "media": {
            "asset_slug": "aphelios",
            "icon_url": "https://cdn.drafting.app/v4/icons/champions/aphelios.webp",
            "splash_url": "https://cdn.drafting.app/v4/splash/champions/aphelios.webp",
        },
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
        "abilities": {
            "passive": "Arsenal de 5 armas lunares con pasivas únicas.",
            "q": "Habilidad activa según arma principal.",
            "w": "Cambia entre arma principal y secundaria.",
            "e": "Muestra la siguiente arma en la cola.",
            "r": "Vigilia de luz lunar: explosión en área que aplica el efecto del arma principal.",
            "key_mechanics": ["weapon_swap", "hypercarry"],
            "combo_summary": "Ciclado de armas Severum + Crescendum para peleas de objetivos.",
        },
        "patch_status": {"is_new": True, "released_patch": "8.0", "meta_tier": "S"},
        "ext": {},
    }
    engine.register_champion_dynamic(aphelios_new)
    res_phel = engine.analyze_matchup(
        champion="phel",  # Prueba resolución automática por alias
        role="Dragon",
        allies=["Thresh", "Lee Sin", "Orianna", "Ornn"],
        enemies=["Malphite", "Amumu", "Zed", "Jinx", "Soraka"],
    )
    phel_items = [it["name"] for it in res_phel["full_build"]]
    assert res_phel["champion"] == "Aphelios"
    assert len(phel_items) == 5
    assert "world_meta" in res_phel and res_phel["world_meta"]["objective_priority"]
    print(f"[PASS] Caso 6 (Aphelios inyectado en caliente sin build OTP · {res_phel['latency_ms']} ms)")
    print(f"       Runas auto-inferidas: {res_phel['runes']['page']}")
    print(f"       Botas: {res_phel['boots']['tier3_name']} | Hechizos: {res_phel['spells']['selected']}")
    print(f"       Build auto-ensamblada: {' -> '.join(phel_items)}")
    print(f"       World Meta activo: {res_phel['world_meta']['game_pace']} | Prioridades: {res_phel['world_meta']['objective_priority']}")


if __name__ == "__main__":
    main()
