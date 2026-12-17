"""
Descarga íconos oficiales 100% a color de Riot Games Data Dragon (HD, fondo transparente)
para reemplazar las runas en escala de grises y descargar el ícono de Rek'Sai.

Solo usa dominios oficiales de Riot Games (ddragon.leagueoflegends.com).
"""

from __future__ import annotations

import io
import json
import re
import unicodedata
from pathlib import Path

import httpx
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
WR_RUNES_PATH = ROOT / "backend" / "json" / "wr_runes.json"
RUNES_OUT_DIR = ROOT / "drafting" / "assets" / "icons" / "runes"
CHAMPS_OUT_DIR = ROOT / "drafting" / "assets" / "champions"

DDRAGON_VERSIONS = "https://ddragon.leagueoflegends.com/api/versions.json"

# Alias entre nombres en inglés de Wild Rift y nombres oficiales de Riot Data Dragon
EN_ALIASES = {
    "empowerment": "press the attack",
    "giant slayer": "cut down",
    "hexflash": "hextech flashtraption",
    "eyeball collector / hubris": "eyeball collector",
    "courage of the colossus": "aftershock",
    "nullifying orb": "nullifying orb",
    "axiom arcanist": "axiom arcanist",
}


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    s = "".join(ch for ch in nfkd if not unicodedata.combining(ch))
    return re.sub(r"[^a-z0-9 ]+", " ", s).strip()


def to_filename_slug(es_name: str) -> str:
    s = norm(es_name)
    return re.sub(r"\s+", "_", s)


def save_webp_128(raw_bytes: bytes, dest: Path) -> None:
    img = Image.open(io.BytesIO(raw_bytes)).convert("RGBA")
    img = img.resize((128, 128), Image.Resampling.LANCZOS)
    dest.parent.mkdir(parents=True, exist_ok=True)
    img.save(dest, format="WEBP", quality=92, method=6)


def main() -> None:
    wr_runes = json.loads(WR_RUNES_PATH.read_text(encoding="utf-8"))

    with httpx.Client(timeout=20.0, follow_redirects=True) as client:
        ver = client.get(DDRAGON_VERSIONS).json()[0]
        print(f"Riot Data Dragon versión: {ver}")

        # 1. Descargar índice oficial de runas a color
        runes_dd = client.get(f"https://ddragon.leagueoflegends.com/cdn/{ver}/data/en_US/runesReforged.json").json()
        dd_icon_by_en: dict[str, str] = {}
        for tree in runes_dd:
            for slot in tree.get("slots", []):
                for r in slot.get("runes", []):
                    dd_icon_by_en[norm(r["name"])] = r["icon"]

        # Recolectar todas las runas de Wild Rift (keystones + 4 árboles)
        all_wr_runes: list[tuple[str, str]] = []
        for k in wr_runes.get("keystones", []):
            all_wr_runes.append((k["name"], k.get("en", "")))
        for tree_slots in wr_runes.get("trees", {}).values():
            for slot_list in tree_slots.values():
                for r in slot_list:
                    all_wr_runes.append((r["name"], r.get("en", "")))

        upgraded = 0
        kept_local = []
        for es_name, en_name in all_wr_runes:
            en_key = norm(en_name)
            lookup_key = norm(EN_ALIASES.get(en_key, en_key))
            dd_rel = dd_icon_by_en.get(lookup_key)
            if not dd_rel:
                kept_local.append(f"{es_name} ({en_name})")
                continue

            url = f"https://ddragon.leagueoflegends.com/cdn/img/{dd_rel}"
            resp = client.get(url)
            if resp.status_code != 200:
                kept_local.append(f"{es_name} (HTTP {resp.status_code})")
                continue

            slug = to_filename_slug(es_name)
            out_path = RUNES_OUT_DIR / f"{slug}.webp"
            save_webp_128(resp.content, out_path)
            upgraded += 1

        print(f"OK: {upgraded}/{len(all_wr_runes)} runas actualizadas a color HD oficial de Riot.")
        if kept_local:
            print("Runas exclusivas de Wild Rift que conservaron su ícono local:", kept_local)

        # 2. Descargar ícono oficial de Rek'Sai
        reksai_url = f"https://ddragon.leagueoflegends.com/cdn/{ver}/img/champion/RekSai.png"
        rk_resp = client.get(reksai_url)
        if rk_resp.status_code == 200:
            save_webp_128(rk_resp.content, CHAMPS_OUT_DIR / "reksai.webp")
            print(f"OK: Ícono oficial de Rek'Sai guardado en {CHAMPS_OUT_DIR / 'reksai.webp'}")
        else:
            print(f"[WARN] No se pudo descargar Rek'Sai: HTTP {rk_resp.status_code}")


if __name__ == "__main__":
    main()
