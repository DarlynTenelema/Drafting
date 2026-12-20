"""
Servidor MCP (Model Context Protocol) ESTRICTAMENTE DE SOLO LECTURA para Wild Rift:
  1. Fuentes Oficiales de Riot Games (notas de parche e íconos oficiales).
  2. Fuentes Oficiales de Tencent China (hero_list y estadísticas reales de winrate/pickrate/banrate).
  3. Fuentes Comunitarias Verificadas de Meta y OTPs (WildRiftFire, WR-Meta, LoL Wiki WR).

Principios de seguridad aplicados:
1. Allowlist estricta de dominios HTTPS verificados (bloquea SSRF y cualquier sitio fuera de lista).
2. Solo lectura (GET): cero herramientas de escritura, shell, base de datos ni acceso a credenciales.
3. Revalidación de host tras redirecciones (anti-SSRF).
4. Límite de tamaño en respuestas HTTP (2 MB texto / 4 MB imagen) y timeouts cortos (15 s).
5. Validación de magic bytes en imágenes descargadas.

Uso:
    python local_ai/mcp_patch_updater/riot_mcp_server.py
"""

from __future__ import annotations

import base64
import json
import re
from urllib.parse import quote, urljoin, urlparse

import httpx
from bs4 import BeautifulSoup

try:
    from mcp.server.fastmcp import FastMCP
except ImportError:  # Permite importar utilidades aunque el SDK mcp aún no esté instalado
    FastMCP = None  # type: ignore

# Dominios oficiales de Riot Games (notas de parche e imágenes oficiales)
ALLOWED_RIOT_HOSTS = {
    "wildrift.leagueoflegends.com",
    "www.leagueoflegends.com",
    "leagueoflegends.com",
    "cmsassets.rgpub.io",
    "images.contentstack.io",
    "ddragon.leagueoflegends.com",
}

# Dominios oficiales de Tencent CN + fuentes comunitarias verificadas de meta/OTPs de Wild Rift
ALLOWED_META_HOSTS = {
    "game.gtimg.cn",
    "lolm.qq.com",
    "mlol.qt.qq.com",
    "www.wildriftfire.com",
    "wildriftfire.com",
    "wr-meta.com",
    "www.wr-meta.com",
    "wiki.leagueoflegends.com",
}

ALLOWED_ALL_HOSTS = ALLOWED_RIOT_HOSTS | ALLOWED_META_HOSTS

PATCH_INDEX_URL = "https://wildrift.leagueoflegends.com/es-mx/news/game-updates/"
TENCENT_HERO_LIST_URL = "https://game.gtimg.cn/images/lgamem/act/lrlib/js/heroList/hero_list.js"
TENCENT_RANK_STATS_URL = "https://mlol.qt.qq.com/go/lgame_battle_info/hero_rank_list_v2"
WILDRIFTFIRE_GUIDE_BASE = "https://www.wildriftfire.com/guide/"
WRMETA_BASE = "https://wr-meta.com/"
LOL_WIKI_WR_BASE = "https://wiki.leagueoflegends.com/en-us/WR:"

MAX_TEXT_BYTES = 2 * 1024 * 1024
MAX_IMAGE_BYTES = 4 * 1024 * 1024
HTTP_TIMEOUT = 15.0
USER_AGENT = "DraftingKnowledgeReader/2.0 (+https://drafting.app; read-only Wild Rift MCP)"


def assert_allowed_url(url: str, allowed_hosts: set[str] = ALLOWED_ALL_HOSTS) -> str:
    """Bloquea cualquier URL que no sea HTTPS en la allowlist de seguridad."""
    parsed = urlparse(url.strip())
    if parsed.scheme != "https":
        raise ValueError(f"Solo se permiten URLs HTTPS. Recibido: {url}")
    host = (parsed.hostname or "").lower()
    if host not in allowed_hosts:
        raise ValueError(f"Dominio no permitido por allowlist de seguridad: {host}")
    return url.strip()


def assert_official_riot_url(url: str) -> str:
    """Bloquea cualquier URL que no sea HTTPS en un dominio oficial de Riot Games."""
    return assert_allowed_url(url, ALLOWED_RIOT_HOSTS)


def _http_get_bytes(url: str, max_bytes: int, allowed_hosts: set[str] = ALLOWED_ALL_HOSTS) -> tuple[bytes, str]:
    safe_url = assert_allowed_url(url, allowed_hosts)
    with httpx.Client(timeout=HTTP_TIMEOUT, follow_redirects=True, headers={"User-Agent": USER_AGENT}) as client:
        resp = client.get(safe_url)
        # Revalidar el host final tras redirecciones (anti-SSRF)
        assert_allowed_url(str(resp.url), allowed_hosts)
        resp.raise_for_status()
        content = resp.content
        if len(content) > max_bytes:
            raise ValueError(f"Respuesta excede el límite seguro de {max_bytes} bytes")
        return content, resp.headers.get("content-type", "")


def _clean_html_text(raw_html: bytes, max_chars: int = 45000) -> tuple[str, str]:
    soup = BeautifulSoup(raw_html.decode("utf-8", errors="replace"), "html.parser")
    for tag in soup(["script", "style", "nav", "footer", "noscript", "iframe", "svg"]):
        tag.decompose()
    title = soup.title.get_text(" ", strip=True) if soup.title else ""
    main_node = soup.find("article") or soup.find("main") or soup.body
    text = re.sub(r"\n{3,}", "\n\n", main_node.get_text("\n", strip=True)) if main_node else ""
    return title, text[:max_chars]


def _sanitize_slug(slug: str) -> str:
    s = slug.strip().lower().replace("'", "").replace(".", "").replace(" ", "-")
    s = re.sub(r"[^a-z0-9\-_]", "", s)
    if not s:
        raise ValueError("Slug de campeón inválido o vacío")
    return s


# ---------------------------------------------------------------------------
# 1. Herramientas Oficiales Riot Games (Parches e Íconos)
# ---------------------------------------------------------------------------
def list_official_wr_patch_notes_impl(limit: int = 5) -> list[dict[str, str]]:
    """Lista las últimas notas de parche oficiales de Wild Rift (solo lectura)."""
    limit = max(1, min(int(limit), 12))
    raw, _ = _http_get_bytes(PATCH_INDEX_URL, MAX_TEXT_BYTES, ALLOWED_RIOT_HOSTS)
    soup = BeautifulSoup(raw.decode("utf-8", errors="replace"), "html.parser")

    primary_notes: list[dict[str, str]] = []
    fallback_notes: list[dict[str, str]] = []
    seen: set[str] = set()
    for a in soup.find_all("a", href=True):
        href = str(a["href"]).strip()
        full_url = urljoin(PATCH_INDEX_URL, href)
        low_url = full_url.lower()
        if "/news/game-updates/" not in low_url:
            continue
        if full_url in seen:
            continue
        try:
            assert_official_riot_url(full_url)
        except ValueError:
            continue
        seen.add(full_url)
        title = re.sub(r"\s+", " ", a.get_text(" ", strip=True))
        entry = {"title": title or full_url.rsplit("/", 2)[-2], "url": full_url}
        if any(k in low_url for k in ("patch-notes", "notas-de-la-version", "notas-del-parche")):
            primary_notes.append(entry)
        elif any(k in low_url for k in ("patch", "parche", "version")):
            fallback_notes.append(entry)
    return (primary_notes + fallback_notes)[:limit]


def fetch_wr_patch_note_impl(url: str) -> dict:
    """Extrae texto limpio e imágenes oficiales de una nota de parche de Riot Games."""
    raw, _ = _http_get_bytes(url, MAX_TEXT_BYTES, ALLOWED_RIOT_HOSTS)
    soup = BeautifulSoup(raw.decode("utf-8", errors="replace"), "html.parser")

    for tag in soup(["script", "style", "nav", "footer", "noscript"]):
        tag.decompose()

    title = soup.title.get_text(" ", strip=True) if soup.title else ""
    main_node = soup.find("article") or soup.find("main") or soup.body
    text = re.sub(r"\n{3,}", "\n\n", main_node.get_text("\n", strip=True)) if main_node else ""

    images: list[dict[str, str]] = []
    seen_img: set[str] = set()
    if main_node:
        for img in main_node.find_all("img"):
            src = (img.get("src") or img.get("data-src") or "").strip()
            if not src:
                continue
            full_img = urljoin(url, src)
            if full_img in seen_img:
                continue
            try:
                assert_official_riot_url(full_img)
            except ValueError:
                continue
            seen_img.add(full_img)
            images.append({
                "url": full_img,
                "alt": (img.get("alt") or "").strip(),
            })
            if len(images) >= 80:
                break

    return {
        "url": url,
        "title": title,
        "text": text[:60000],
        "images": images,
    }


def fetch_riot_image_base64_impl(image_url: str) -> dict[str, str]:
    """Descarga una imagen oficial de Riot en base64 validando magic bytes (WebP/PNG/JPEG)."""
    raw, content_type = _http_get_bytes(image_url, MAX_IMAGE_BYTES, ALLOWED_RIOT_HOSTS)
    is_webp = len(raw) >= 12 and raw[:4] == b"RIFF" and raw[8:12] == b"WEBP"
    is_png = len(raw) >= 8 and raw[:4] == b"\x89PNG"
    is_jpg = len(raw) >= 3 and raw[:3] == b"\xff\xd8\xff"
    if not (is_webp or is_png or is_jpg):
        raise ValueError("La URL no devolvió una imagen WebP, PNG o JPEG válida")
    return {
        "url": image_url,
        "content_type": content_type,
        "size_bytes": str(len(raw)),
        "base64": base64.b64encode(raw).decode("ascii"),
    }


# ---------------------------------------------------------------------------
# 2. Herramientas Oficiales Tencent China (Roster oficial + Winrate/Pickrate)
# ---------------------------------------------------------------------------
def fetch_tencent_wr_hero_list_impl() -> dict:
    """Obtiene la lista oficial de campeones de Wild Rift desde Tencent (game.gtimg.cn)."""
    raw, _ = _http_get_bytes(TENCENT_HERO_LIST_URL, MAX_TEXT_BYTES, ALLOWED_META_HOSTS)
    payload = json.loads(raw.decode("utf-8", errors="replace"))
    heroes = payload.get("heroList", {})
    summary = []
    for hid, h in heroes.items():
        summary.append({
            "heroId": str(hid),
            "name": h.get("name", ""),
            "title": h.get("title", ""),
            "alias": h.get("alias", ""),
            "roles": h.get("roles", []),
            "avatar": h.get("avatar", ""),
        })
    return {
        "source": TENCENT_HERO_LIST_URL,
        "version": payload.get("version", ""),
        "total_heroes": len(summary),
        "heroes": summary,
    }


def fetch_tencent_wr_rank_stats_impl() -> dict:
    """Obtiene estadísticas reales de winrate, pickrate y banrate del servidor chino oficial."""
    raw, _ = _http_get_bytes(TENCENT_RANK_STATS_URL, MAX_TEXT_BYTES, ALLOWED_META_HOSTS)
    payload = json.loads(raw.decode("utf-8", errors="replace"))
    return {
        "source": TENCENT_RANK_STATS_URL,
        "result": payload.get("result"),
        "data_keys": list((payload.get("data") or {}).keys()) if isinstance(payload.get("data"), dict) else [],
        "data": payload.get("data", {}),
    }


# ---------------------------------------------------------------------------
# 3. Herramientas Comunitarias de Meta y OTPs (WildRiftFire, WR-Meta, Wiki WR)
# ---------------------------------------------------------------------------
def fetch_wildriftfire_guide_impl(champion_slug: str) -> dict:
    """Extrae la guía Challenger/OTP de un campeón en WildRiftFire (ítems, runas, hechizos, counters)."""
    slug = _sanitize_slug(champion_slug)
    url = f"{WILDRIFTFIRE_GUIDE_BASE}{slug}"
    raw, _ = _http_get_bytes(url, MAX_TEXT_BYTES, ALLOWED_META_HOSTS)
    title, text = _clean_html_text(raw, max_chars=40000)
    return {
        "source": "wildriftfire",
        "url": url,
        "champion_slug": slug,
        "title": title,
        "text": text,
    }


def fetch_wrmeta_champion_impl(champion_slug: str) -> dict:
    """Extrae builds meta, runas y matchups de WR-Meta para un campeón."""
    slug = _sanitize_slug(champion_slug)
    url = f"{WRMETA_BASE}{slug}-build-runes-wild-rift/"
    raw, _ = _http_get_bytes(url, MAX_TEXT_BYTES, ALLOWED_META_HOSTS)
    title, text = _clean_html_text(raw, max_chars=35000)
    return {
        "source": "wr-meta",
        "url": url,
        "champion_slug": slug,
        "title": title,
        "text": text,
    }


def fetch_wr_wiki_page_impl(page_title: str) -> dict:
    """Extrae números oficiales y mecánicas exclusivas de Wild Rift desde wiki.leagueoflegends.com/en-us/WR:."""
    clean_title = page_title.strip().replace(" ", "_")
    if not clean_title or ".." in clean_title or "/" in clean_title:
        raise ValueError(f"Título de página Wiki inválido: {page_title}")
    url = f"{LOL_WIKI_WR_BASE}{quote(clean_title, safe='_():\'')}"
    raw, _ = _http_get_bytes(url, MAX_TEXT_BYTES, ALLOWED_META_HOSTS)
    title, text = _clean_html_text(raw, max_chars=40000)
    return {
        "source": "lol_wiki_wr",
        "url": url,
        "page_title": clean_title,
        "title": title,
        "text": text,
    }


# ---------------------------------------------------------------------------
# Registro de herramientas en FastMCP
# ---------------------------------------------------------------------------
if FastMCP is not None:
    mcp = FastMCP("wild-rift-official-and-meta-reader")

    @mcp.tool()
    def list_official_wr_patch_notes(limit: int = 5) -> list[dict[str, str]]:
        """Lista las últimas notas de parche oficiales de Wild Rift (solo lectura)."""
        return list_official_wr_patch_notes_impl(limit=limit)

    @mcp.tool()
    def fetch_wr_patch_note(url: str) -> dict:
        """Descarga texto e imágenes de una nota de parche oficial de Wild Rift (solo dominios Riot)."""
        return fetch_wr_patch_note_impl(url)

    @mcp.tool()
    def fetch_riot_image_base64(image_url: str) -> dict[str, str]:
        """Descarga una imagen oficial de Riot Games validada para recorte de íconos."""
        return fetch_riot_image_base64_impl(image_url)

    @mcp.tool()
    def fetch_tencent_wr_hero_list() -> dict:
        """Lista oficial de campeones y retratos de Wild Rift desde Tencent China (game.gtimg.cn)."""
        return fetch_tencent_wr_hero_list_impl()

    @mcp.tool()
    def fetch_tencent_wr_rank_stats() -> dict:
        """Estadísticas oficiales de winrate, pickrate y banrate por rango en Wild Rift (Tencent CN)."""
        return fetch_tencent_wr_rank_stats_impl()

    @mcp.tool()
    def fetch_wildriftfire_guide(champion_slug: str) -> dict:
        """Extrae guía de builds, runas, botas, hechizos y matchups de un campeón en WildRiftFire."""
        return fetch_wildriftfire_guide_impl(champion_slug=champion_slug)

    @mcp.tool()
    def fetch_wrmeta_champion(champion_slug: str) -> dict:
        """Extrae builds meta, runas y counters de un campeón en WR-Meta."""
        return fetch_wrmeta_champion_impl(champion_slug=champion_slug)

    @mcp.tool()
    def fetch_wr_wiki_page(page_title: str) -> dict:
        """Extrae estadísticas y pasivas exactas de un campeón, objeto o runa de Wild Rift en LoL Wiki."""
        return fetch_wr_wiki_page_impl(page_title=page_title)


if __name__ == "__main__":
    if FastMCP is None:
        raise SystemExit("Instala el SDK primero: pip install -r local_ai/mcp_patch_updater/requirements.txt")
    mcp.run()
