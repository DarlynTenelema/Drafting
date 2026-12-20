#!/usr/bin/env python3
"""
Pipeline V4 de Enriquecimiento en la Nube (`website/data/v4/`):
  MCP (WildRiftFire + WR-Meta + LoL Wiki WR) + Gemini 2.5 Flash (Structured JSON)
  + Validador Estricto contra Catálogos Oficiales (`website/data/v4/catalog/` y `core/rules.json`)
  + Actualización automática de hashes SHA-256 en `website/data/v4/manifest.json`.

Garantías anti-alucinación:
  - 0 runas antiguas/obsoletas (valida cada runa clave y menor contra `catalog/runes/`).
  - 0 objetos inexistentes o de LoL PC (valida cada ítem contra `catalog/items/*.json`).
  - 0 objetos de maná o Banda de maná en campeones sin maná (`core/rules.json`).
  - 0 hechizos fuera de `catalog/spells.json`.
  - Modo seguro `--dry-run` por defecto (guarda reporte en `staging/v4_update_report.md`).
  - Solo escribe en `website/data/v4/` cuando pasas `--apply`.

Uso:
    python local_ai/mcp_patch_updater/v4_cloud_updater.py --champions "Rek'Sai,Zed,K'Sante" --dry-run
    python local_ai/mcp_patch_updater/v4_cloud_updater.py --champions "Rek'Sai,Zed,K'Sante" --apply
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import unicodedata
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Set, Tuple

from patch_pipeline import build_gemini_client
from riot_mcp_server import (
    fetch_wildriftfire_guide_impl,
    fetch_wr_wiki_page_impl,
    fetch_wrmeta_champion_impl,
)

ROOT = Path(__file__).resolve().parent.parent.parent
V4_DIR = ROOT / "website" / "data" / "v4"
STAGING_DIR = Path(__file__).resolve().parent / "staging"
GEMINI_MODEL = "gemini-2.5-flash"


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    s = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return re.sub(r"[^a-z0-9]+", "", s)


class V4OfficialValidator:
    """Validador estricto 100% determinista sobre los catálogos oficiales de `website/data/v4/`."""

    def __init__(self, v4_dir: Path = V4_DIR) -> None:
        self.v4_dir = v4_dir
        self.rules = self._load("core/rules.json")
        self.taxonomy = self._load("core/taxonomy.json")
        self.champions = self._load("champions/index.json")["champions"]
        self.keystones = self._load("catalog/runes/keystones.json")["keystones"]
        self.minor_trees = self._load("catalog/runes/minor_trees.json")["trees"]
        self.spells = self._load("catalog/spells.json")["summoner_spells"]

        self.manaless_norm: Set[str] = {norm(c) for c in self.rules.get("manaless_champions", [])}
        self.mana_items_norm: Set[str] = {norm(i) for i in self.rules.get("mana_items", [])}
        self.valid_keystones: Dict[str, str] = {norm(k["name"]): k["name"] for k in self.keystones}
        self.valid_minors: Dict[str, str] = {}
        for slots in self.minor_trees.values():
            for rlist in slots.values():
                for r in rlist:
                    self.valid_minors[norm(r["name"])] = r["name"]
        self.valid_spells: Dict[str, str] = {norm(s["name"]): s["name"] for s in self.spells}

        self.valid_items: Dict[str, str] = {}
        for branch_id, rel in self.taxonomy["item_branches"].items():
            if branch_id == "boots_tier3":
                continue
            doc = self._load(rel)
            for it in doc.get("upgraded_items", []):
                self.valid_items[norm(it["name"])] = it["name"]

    def _load(self, rel: str) -> Dict[str, Any]:
        return json.loads((self.v4_dir / rel).read_text(encoding="utf-8"))

    def validate_build_option(self, champion: str, role: str, opt: Dict[str, Any]) -> Tuple[Dict[str, Any] | None, List[str]]:
        """Valida y normaliza una opción de build OTP propuesta por Gemini + MCP."""
        errors: List[str] = []
        is_manaless = norm(champion) in self.manaless_norm

        label = str(opt.get("label") or "OTP Meta").strip()
        raw_runes = str(opt.get("runes") or "").strip()
        raw_items = [str(x).strip() for x in (opt.get("core_items") or opt.get("items") or []) if str(x).strip()]
        raw_spells = [str(x).strip() for x in (opt.get("spells") or []) if str(x).strip()]

        # 1. Validar runas (Keystone | Rama: r1, r2, r3 | Secundaria: s1)
        parts = [p.strip() for p in raw_runes.split("|") if p.strip()]
        if len(parts) < 3:
            errors.append(f"Formato de runas incompleto: '{raw_runes}'")
        else:
            ks_norm = norm(parts[0])
            if ks_norm not in self.valid_keystones:
                errors.append(f"Runa clave no oficial: '{parts[0]}'")
            for block in parts[1:]:
                rhs = block.split(":", 1)[1] if ":" in block else block
                for r in [x.strip() for x in rhs.split(",") if x.strip()]:
                    rn = norm(r)
                    if rn not in self.valid_minors:
                        errors.append(f"Runa menor obsoleta o inválida: '{r}'")
                    if is_manaless and rn == "bandademana":
                        errors.append(f"Banda de maná prohibida en campeón sin maná ({champion})")

        # 2. Validar 3 objetos núcleo oficiales
        clean_items: List[str] = []
        for it in raw_items[:3]:
            itn = norm(it)
            if itn not in self.valid_items:
                errors.append(f"Objeto no oficial/eliminado: '{it}'")
            elif is_manaless and itn in self.mana_items_norm:
                errors.append(f"Objeto de maná prohibido en {champion}: '{it}'")
            else:
                clean_items.append(self.valid_items[itn])
        if len(clean_items) < 3:
            errors.append(f"Se requieren 3 objetos core válidos (recibidos: {len(clean_items)})")

        # 3. Validar hechizos (2)
        clean_spells: List[str] = []
        for sp in raw_spells[:2]:
            spn = norm(sp)
            if spn not in self.valid_spells:
                errors.append(f"Hechizo no oficial: '{sp}'")
            else:
                clean_spells.append(self.valid_spells[spn])
        if role == "Jungle" and clean_spells and "Castigo" not in clean_spells:
            errors.append("En Jungla el hechizo Castigo es obligatorio")

        if errors:
            return None, errors

        out = {
            "label": label,
            "spells": clean_spells or (["Destello", "Castigo"] if role == "Jungle" else ["Destello", "Prender"]),
            "runes": raw_runes,
            "core_items": clean_items,
            "source": str(opt.get("source") or "mcp_meta_otp"),
        }
        return out, []


def fetch_champion_meta_sources(champion: str) -> Dict[str, Any]:
    """Consulta de solo lectura a WildRiftFire, WR-Meta y LoL Wiki WR vía funciones MCP."""
    slug = re.sub(r"[^a-z0-9\-]", "", champion.lower().replace("'", "").replace(".", "").replace(" ", "-"))
    collected: Dict[str, Any] = {"champion": champion, "sources": {}}

    for key, fn, arg in [
        ("wildriftfire", fetch_wildriftfire_guide_impl, slug),
        ("wr_meta", fetch_wrmeta_champion_impl, slug),
        ("lol_wiki_wr", fetch_wr_wiki_page_impl, champion),
    ]:
        try:
            res = fn(arg)
            collected["sources"][key] = {
                "url": res["url"],
                "title": res.get("title", ""),
                "text": (res.get("text") or "")[:14000],
            }
        except Exception as exc:
            collected["sources"][key] = {"error": str(exc)}

    return collected


def synthesize_otp_builds_with_gemini(
    champion: str,
    roles: List[str],
    meta_sources: Dict[str, Any],
    validator: V4OfficialValidator,
) -> Dict[str, Any]:
    """Sintetiza builds OTP en español oficial usando Gemini 2.5 Flash + listas blancas exactas."""
    from google.genai import types

    client = build_gemini_client()
    official_items = sorted(validator.valid_items.values())
    official_keystones = sorted(validator.valid_keystones.values())
    official_minors = sorted(validator.valid_minors.values())
    official_spells = sorted(validator.valid_spells.values())

    prompt = f"""
Eres un analista Challenger experto en League of Legends: Wild Rift.
A partir de los datos extraídos de fuentes meta/OTP (WildRiftFire, WR-Meta, LoL Wiki WR),
genera las mejores variantes de build OTP para {champion} en sus roles oficiales: {roles}.

REGLAS ESTRICTAS (SE VALIDARÁN AUTOMÁTICAMENTE):
1. Usa EXCLUSIVAMENTE nombres exactos en español de estas listas oficiales:
   - Runas Clave: {", ".join(official_keystones)}
   - Runas Menores: {", ".join(official_minors)}
   - Hechizos: {", ".join(official_spells)}
   - Objetos: {", ".join(official_items)}
2. Formato OBLIGATORIO de runas:
   "RunaClave | RamaPrincipal: Runa1, Runa2, Runa3 | RamaSecundaria: RunaSecundaria"
3. Prohibido recomendar objetos de maná o "Banda de maná" si {champion} no usa maná.
4. En Jungla siempre incluye "Castigo" en spells.

FUENTES EXTRAÍDAS POR MCP:
{json.dumps(meta_sources, ensure_ascii=False)[:32000]}

Devuelve EXCLUSIVAMENTE JSON con esta estructura:
{{
  "champion": "{champion}",
  "role_builds": {{
    "RolOficial": [
      {{
        "label": "Nombre corto del estilo OTP (ej. Jungla Bruiser OTP)",
        "spells": ["Destello", "Castigo"],
        "runes": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos",
        "core_items": ["Objeto 1", "Objeto 2", "Objeto 3"],
        "source": "wildriftfire+wrmeta"
      }}
    ]
  }}
}}
""".strip()

    resp = client.models.generate_content(
        model=GEMINI_MODEL,
        contents=prompt,
        config=types.GenerateContentConfig(
            response_mime_type="application/json",
            temperature=0.1,
        ),
    )
    return json.loads(resp.text)


def update_manifest_hashes(v4_dir: Path = V4_DIR) -> None:
    """Recalcula SHA-256 y bytes en `website/data/v4/manifest.json` tras aplicar cambios."""
    manifest_path = v4_dir / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    total_bytes = 0
    for rel_path, meta in manifest["files"].items():
        raw = (v4_dir / rel_path).read_bytes()
        meta["sha256"] = hashlib.sha256(raw).hexdigest()
        meta["bytes"] = len(raw)
        total_bytes += len(raw)
    manifest["total_bytes"] = total_bytes
    manifest["generated_at"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description="Enriquecedor V4 en la nube con MCP + Validador estricto")
    parser.add_argument("--champions", required=True, help='Lista separada por comas (ej. "Rek\'Sai,Zed,K\'Sante")')
    parser.add_argument("--apply", action="store_true", help="Aplica cambios validados en website/data/v4/ y actualiza manifest.json")
    args = parser.parse_args()

    try:
        from dotenv import load_dotenv
        load_dotenv(ROOT / ".env")
        load_dotenv(ROOT / "backend" / "golang" / ".env")
    except Exception:
        pass

    validator = V4OfficialValidator(V4_DIR)
    champ_lookup = {norm(k): k for k in validator.champions}
    requested = [c.strip() for c in args.champions.split(",") if c.strip()]

    report_lines = ["# Reporte de Enriquecimiento V4 (MCP + Validador Estricto)", ""]
    touched_lanes: Dict[str, Dict[str, Any]] = {}

    for raw_c in requested:
        cname = champ_lookup.get(norm(raw_c))
        if not cname:
            report_lines.append(f"- [OMITIDO] `{raw_c}` no existe en `champions/index.json`.")
            continue
        roles = validator.champions[cname]["roles"]
        print(f"Consultando MCP para {cname} ({', '.join(roles)})...")
        sources = fetch_champion_meta_sources(cname)
        ai_res = synthesize_otp_builds_with_gemini(cname, roles, sources, validator)

        for role, opts in (ai_res.get("role_builds") or {}).items():
            if role not in roles or not isinstance(opts, list):
                continue
            valid_opts = []
            for opt in opts:
                clean, errs = validator.validate_build_option(cname, role, opt)
                if clean:
                    valid_opts.append(clean)
                else:
                    report_lines.append(f"- [BLOQUEADO] {cname} ({role}): {'; '.join(errs)}")
            if valid_opts:
                lane_key = role.lower()
                if lane_key not in touched_lanes:
                    lane_path = V4_DIR / "champions" / "otp_builds" / f"{lane_key}.json"
                    touched_lanes[lane_key] = json.loads(lane_path.read_text(encoding="utf-8"))
                touched_lanes[lane_key]["champions"][cname]["builds"] = valid_opts
                report_lines.append(f"- [OK] {cname} ({role}): {len(valid_opts)} builds OTP validadas.")

    STAGING_DIR.mkdir(parents=True, exist_ok=True)
    report_path = STAGING_DIR / "v4_update_report.md"
    report_path.write_text("\n".join(report_lines) + "\n", encoding="utf-8")
    print(f"Reporte guardado en: {report_path}")

    if args.apply and touched_lanes:
        for lane_key, lane_doc in touched_lanes.items():
            lane_path = V4_DIR / "champions" / "otp_builds" / f"{lane_key}.json"
            lane_path.write_text(json.dumps(lane_doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        update_manifest_hashes(V4_DIR)
        print(f"Cambios aplicados a {len(touched_lanes)} ramas de otp_builds y manifest.json actualizado.")
    else:
        print("Modo --dry-run activo (usa --apply para escribir en website/data/v4/).")


if __name__ == "__main__":
    main()
