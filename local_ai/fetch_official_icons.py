"""
Descarga íconos oficiales 100% HD de Riot Games Data Dragon (limpios, sin precio de oro
ni bordes recortados) para:
  1) Runas de Wild Rift (a color HD, fondo transparente)
  2) Objetos y Botas de Wild Rift (matching por nombre oficial es_MX, es_ES y alias WR -> LoL)
  3) Campeones nuevos (ej. Rek'Sai)

Sincroniza automáticamente los íconos actualizados tanto en Flutter (`drafting/assets/icons/`)
para Libro de Conocimiento y Laboratorio, como en Android (`drafting/android/app/src/main/assets/icons/`)
para la Burbuja flotante.

Solo usa dominios oficiales de Riot Games (ddragon.leagueoflegends.com).
"""

from __future__ import annotations

import io
import json
import re
import shutil
import unicodedata
from pathlib import Path

import httpx
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
WR_RUNES_PATH = ROOT / "backend" / "json" / "wr_runes.json"
MANIFEST_PATH = ROOT / "drafting" / "assets" / "icons" / "icon_manifest.json"
RUNES_OUT_DIR = ROOT / "drafting" / "assets" / "icons" / "runes"
ITEMS_OUT_DIR = ROOT / "drafting" / "assets" / "icons" / "items"
ANDROID_ICONS_DIR = ROOT / "drafting" / "android" / "app" / "src" / "main" / "assets" / "icons"
CHAMPS_OUT_DIR = ROOT / "drafting" / "assets" / "champions"

DDRAGON_VERSIONS = "https://ddragon.leagueoflegends.com/api/versions.json"

# Alias entre nombres en inglés de Wild Rift y nombres oficiales de Riot Data Dragon (Runas)
EN_RUNE_ALIASES = {
    "empowerment": "press the attack",
    "giant slayer": "cut down",
    "hexflash": "hextech flashtraption",
    "eyeball collector / hubris": "eyeball collector",
    "courage of the colossus": "aftershock",
    "nullifying orb": "nullifying orb",
    "axiom arcanist": "axiom arcanist",
}

# Alias entre nombres en español de Wild Rift (icon_manifest.json) y nombres oficiales en Data Dragon (es_MX / es_ES / en_US)
ITEM_NAME_ALIASES = {
    "mecanoespada punki": "chempunk chainsword",
    "experimento de hexarmadura": "experimental hexplate",
    "firmamento desgarrado": "sundered sky",
    "hidra titanica": "titanic hydra",
    "cimitarra mercurial": "mercurial scimitar",
    "rencor de serylda": "serylda s grudge",
    "rompecascos": "hullbreaker",
    "hoja del rey arruinado": "blade of the ruined king",
    "lanza de shojin": "spear of shojin",
    "sangria del soberano": "overlord s bloodmail",
    "sanguinaria": "bloodthirster",
    "calibrador de sterak": "sterak s gage",
    "baile de la muerte": "death s dance",
    "desgarrador divino": "divine sunderer",
    "fuerza de trinidad": "trinity force",
    "brillo": "sheen",
    "colmillo de serpiente": "serpent s fang",
    "recaudadora": "the collector",
    "filo fantasmal de youmuu": "youmuu s ghostblade",
    "filoscuro de draktharr": "duskblade of draktharr",
    "filo de la noche": "edge of night",
    "pico": "pickaxe",
    "llamada del verdugo": "executioner s calling",
    "fajin de mercurio": "quicksilver sash",
    "daga dentada": "serrated dirk",
    "ultimas palabras": "last whisper",
    "huracan de runaan": "runaan s hurricane",
    "filoveloz de navori": "navori flickerblade",
    "punal de statikk": "statikk shiv",
    "canon de fuego rapido": "rapid firecannon",
    "bailarin espectral": "phantom dancer",
    "final del ingenio": "wit s end",
    "hoja de furia de guinsoo": "guinsoo s rageblade",
    "arcoescudo inmortal": "immortal shieldbow",
    "flechas de los yun tal": "yun tal wildarrows",
    "recordatorio letal": "mortal reminder",
    "segador de esencia": "essence reaver",
    "el final": "terminus",
    "viento huracanado": "galeforce",
    "navaja de asalto": "stormrazor",
    "angel de la guarda": "guardian angel",
    "recuerdos de lord dominik": "lord dominik s regards",
    "fragmento de kircheis": "kircheis shard",
    "filo infinito": "infinity edge",
    "morellonomicon": "morellonomicon",
    "mandato imperial": "imperial mandate",
    "cintomisil hextech": "hextech rocketbelt",
    "redencion": "redemption",
    "vara de las edades": "rod of ages",
    "cetro de cristal de rylai": "rylai s crystal scepter",
    "sobrecarga tormentosa": "stormsurge",
    "eco de luden": "luden s companion",
    "diente de nashor": "nashor s tooth",
    "antorcha de fuego negro": "blackfire torch",
    "perdicion del liche": "lich bane",
    "maldicion sanguinolenta": "bloodletter s curse",
    "florescencia sepulcral": "cryptbloom",
    "baston del arcangel": "archangel s staff",
    "baston del vacio": "void staff",
    "tormento de liandry": "liandry s torment",
    "impulso cosmico": "cosmic drive",
    "creagrietas": "riftmaker",
    "sombrero mortal de rabadon": "rabadon s deathcap",
    "idolo prohibido": "forbidden idol",
    "reloj de arena de zhonya": "zhonya s hourglass",
    "vara explosiva": "blasting wand",
    "mascara abisal": "abyssal mask",
    "medallon de los solari de hierro": "locket of the iron solari",
    "convergencia de zeke": "zeke s convergence",
    "promesa de caballero": "knight s vow",
    "corazon de hielo": "frozen heart",
    "llegada del invierno": "winter s approach",
    "fulgor vano": "hollow radiance",
    "coraza del muerto": "dead man s plate",
    "corazon de acero": "heartsteel",
    "malla de espinas": "thornmail",
    "presagio de randuin": "randuin s omen",
    "fuerza de la naturaleza": "force of nature",
    "rookern kaenico": "kaenic rookern",
    "armadura de warmog": "warmog s armor",
    "protector petreo de gargola": "gargoyle stoneplate",
    "velo del hada de la muerte": "banshee s veil",
    "guantelete de hielo": "iceborn gauntlet",
    "egida de fuego solar": "sunfire aegis",
    "desesperanza eterna": "unending despair",
    "chaleco de cadenas": "chain vest",
    "ecos de helia": "echoes of helia",
    "baston de aguas fluidas": "staff of flowing water",
    "incensario ardiente": "ardent censer",
    "cancion de batalla de shurelya": "shurelya s battlesong",
    "virtud radiante": "radiant virtue",
    "velo del amanecer": "dawncore",
    "botas jonias de la lucidez": "ionian boots of lucidity",
    "grebas de berserker": "berserker s greaves",
    "botas de mercurio": "mercury s treads",
    "grebas de metal": "plated steelcaps",
    "botas de mana": "sorcerer s shoes",
    "botas de velocidad": "boots",
    "cetro vampirico": "vampiric scepter",
    "bacteriofago": "phage",
    "hacha hogarena": "hearthbound axe",
    "sorbemaleficios": "hexdrinker",
    "martillo de guerra de caulfield": "caulfield s warhammer",
    "arco curvo": "recurve bow",
    "carcaj del mediodia": "noonquiver",
    "espadon": "b f sword",
    "fervor": "zeal",
    "cenizas predestinadas": "fated ashes",
    "orbe del olvido": "oblivion orb",
    "espejo de cristal de bandle": "bandleglass mirror",
    "codice diabolico": "fiendish codex",
    "brisa de eter": "aether wisp",
    "gema avivadora": "kindlegem",
    "catalizador de eones": "catalyst of aeons",
    "capitulo perdido": "lost chapter",
    "vara innecesariamente grande": "needlessly large rod",
    "alternador hextech": "hextech alternator",
    "disfraz encantado": "haunting guise",
    "brazalete de la buscadora": "seeker s armguard",
    "robaalmas de mejai": "mejai s soulstealer",
    "barrera frondosa": "verdant barrier",
    "armadura lunar alada": "winged moonplate",
    "chaleco de zarzas": "bramble vest",
    "malla del guardian": "warden s mail",
    "capa negatron": "negatron cloak",
    "cinturon de gigante": "giant s belt",
    "sudario glacial": "glacial buckler",
    "rescoldo de bami": "bami s cinder",
    "habito del espectro": "spectre s cowl",
    "puno de jaurim": "jaurim s fist",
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


def sync_to_android(src_dir: Path, dst_dir: Path) -> int:
    copied = 0
    dst_dir.mkdir(parents=True, exist_ok=True)
    for f in src_dir.glob("*.webp"):
        shutil.copy2(f, dst_dir / f.name)
        copied += 1
    return copied


def main() -> None:
    wr_runes = json.loads(WR_RUNES_PATH.read_text(encoding="utf-8"))
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))

    with httpx.Client(timeout=20.0, follow_redirects=True) as client:
        ver = client.get(DDRAGON_VERSIONS).json()[0]
        print(f"Riot Data Dragon versión: {ver}")

        # ------------------------------------------------------------------
        # 1. RUNAS HD A COLOR
        # ------------------------------------------------------------------
        runes_dd = client.get(f"https://ddragon.leagueoflegends.com/cdn/{ver}/data/en_US/runesReforged.json").json()
        dd_rune_by_en: dict[str, str] = {}
        for tree in runes_dd:
            for slot in tree.get("slots", []):
                for r in slot.get("runes", []):
                    dd_rune_by_en[norm(r["name"])] = r["icon"]

        all_wr_runes: list[tuple[str, str]] = []
        for k in wr_runes.get("keystones", []):
            all_wr_runes.append((k["name"], k.get("en", "")))
        for tree_slots in wr_runes.get("trees", {}).values():
            for slot_list in tree_slots.values():
                for r in slot_list:
                    all_wr_runes.append((r["name"], r.get("en", "")))

        upgraded_runes = 0
        for es_name, en_name in all_wr_runes:
            en_key = norm(en_name)
            lookup_key = norm(EN_RUNE_ALIASES.get(en_key, en_key))
            dd_rel = dd_rune_by_en.get(lookup_key)
            if not dd_rel:
                continue
            resp = client.get(f"https://ddragon.leagueoflegends.com/cdn/img/{dd_rel}")
            if resp.status_code != 200:
                continue
            out_path = RUNES_OUT_DIR / f"{to_filename_slug(es_name)}.webp"
            save_webp_128(resp.content, out_path)
            upgraded_runes += 1

        print(f"OK Runas: {upgraded_runes}/{len(all_wr_runes)} actualizadas a HD oficial.")

        # ------------------------------------------------------------------
        # 2. OBJETOS Y BOTAS HD (sin precio de oro ni bordes recortados)
        # ------------------------------------------------------------------
        dd_item_img_by_name: dict[str, str] = {}
        for locale in ("en_US", "es_MX", "es_ES"):
            data = client.get(f"https://ddragon.leagueoflegends.com/cdn/{ver}/data/{locale}/item.json").json().get("data", {})
            for item_id, info in data.items():
                name_k = norm(info.get("name", ""))
                img_file = info.get("image", {}).get("full", "")
                if not name_k or not img_file:
                    continue
                # Priorizar ítems de Grieta del Invocador (mapa 11) sobre Arena/ARAM
                maps = info.get("maps", {})
                is_sr = bool(maps.get("11", False))
                if name_k not in dd_item_img_by_name or is_sr:
                    dd_item_img_by_name[name_k] = img_file

        items_manifest: dict[str, str] = manifest.get("items", {})
        upgraded_items = 0
        kept_local_items: list[str] = []
        img_cache: dict[str, bytes] = {}

        for item_key, rel_asset in items_manifest.items():
            lookup_name = ITEM_NAME_ALIASES.get(item_key, item_key)
            dd_img = dd_item_img_by_name.get(norm(lookup_name)) or dd_item_img_by_name.get(norm(item_key))
            if not dd_img:
                kept_local_items.append(item_key)
                continue

            if dd_img not in img_cache:
                resp = client.get(f"https://ddragon.leagueoflegends.com/cdn/{ver}/img/item/{dd_img}")
                if resp.status_code != 200:
                    kept_local_items.append(item_key)
                    continue
                img_cache[dd_img] = resp.content

            out_path = ROOT / "drafting" / "assets" / rel_asset
            save_webp_128(img_cache[dd_img], out_path)
            upgraded_items += 1

        print(f"OK Objetos: {upgraded_items}/{len(items_manifest)} actualizados a HD oficial de Riot (sin precio de oro).")
        if kept_local_items:
            print(f"Objetos exclusivos de Wild Rift que conservan su ícono local ({len(kept_local_items)}): {kept_local_items}")

        # ------------------------------------------------------------------
        # 3. SINCRONIZAR ÍCONOS HD CON ANDROID NATIVO (Burbuja flotante)
        # ------------------------------------------------------------------
        n_items_sync = sync_to_android(ITEMS_OUT_DIR, ANDROID_ICONS_DIR / "items")
        n_runes_sync = sync_to_android(RUNES_OUT_DIR, ANDROID_ICONS_DIR / "runes")
        shutil.copy2(MANIFEST_PATH, ANDROID_ICONS_DIR / "icon_manifest.json")
        print(f"OK Sync Android: {n_items_sync} objetos y {n_runes_sync} runas sincronizados con la burbuja flotante.")


if __name__ == "__main__":
    main()
