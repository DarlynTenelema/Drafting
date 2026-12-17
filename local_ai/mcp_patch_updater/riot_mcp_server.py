"""
Servidor MCP (Model Context Protocol) ESTRICTAMENTE DE SOLO LECTURA para parches oficiales de Wild Rift.

Principios de seguridad aplicados:
1. Allowlist estricta de dominios oficiales de Riot Games (bloquea SSRF y cualquier sitio de terceros).
2. Solo lectura (GET): cero herramientas de escritura, shell, base de datos ni acceso a credenciales.
3. Límite de tamaño en respuestas HTTP (máx. 4 MB) y timeouts cortos (15 s).
4. Validación de magic bytes en imágenes descargadas.

Uso:
    python local_ai/mcp_patch_updater/riot_mcp_server.py
"""

from __future__ import annotations

import base64
import re
from urllib.parse import urljoin, urlparse

import httpx
from bs4 import BeautifulSoup

try:
    from mcp.server.fastmcp import FastMCP
except ImportError:  # Permite importar utilidades aunque el SDK mcp aún no esté instalado
    FastMCP = None  # type: ignore

ALLOWED_RIOT_HOSTS = {
    "wildrift.leagueoflegends.com",
    "www.leagueoflegends.com",
    "leagueoflegends.com",
    "cmsassets.rgpub.io",
    "images.contentstack.io",
    "ddragon.leagueoflegends.com",
}

PATCH_INDEX_URL = "https://wildrift.leagueoflegends.com/es-mx/news/game-updates/"
MAX_TEXT_BYTES = 2 * 1024 * 1024
MAX_IMAGE_BYTES = 4 * 1024 * 1024
HTTP_TIMEOUT = 15.0
USER_AGENT = "DraftingPatchReader/1.0 (+https://drafting.app; read-only official patch notes)"


def assert_official_riot_url(url: str) -> str:
    """Bloquea cualquier URL que no sea HTTPS en un dominio oficial de Riot Games."""
    parsed = urlparse(url.strip())
    if parsed.scheme != "https":
        raise ValueError(f"Solo se permiten URLs HTTPS oficiales. Recibido: {url}")
    host = (parsed.hostname or "").lower()
    if host not in ALLOWED_RIOT_HOSTS:
        raise ValueError(f"Dominio no permitido por allowlist de seguridad: {host}")
    return url.strip()


def _http_get_bytes(url: str, max_bytes: int) -> tuple[bytes, str]:
    safe_url = assert_official_riot_url(url)
    with httpx.Client(timeout=HTTP_TIMEOUT, follow_redirects=True, headers={"User-Agent": USER_AGENT}) as client:
        resp = client.get(safe_url)
        # Revalidar el host final tras redirecciones (anti-SSRF)
        assert_official_riot_url(str(resp.url))
        resp.raise_for_status()
        content = resp.content
        if len(content) > max_bytes:
            raise ValueError(f"Respuesta excede el límite seguro de {max_bytes} bytes")
        return content, resp.headers.get("content-type", "")


def list_official_wr_patch_notes_impl(limit: int = 5) -> list[dict[str, str]]:
    """Lista las últimas notas de parche oficiales de Wild Rift (solo lectura)."""
    limit = max(1, min(int(limit), 12))
    raw, _ = _http_get_bytes(PATCH_INDEX_URL, MAX_TEXT_BYTES)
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
    raw, _ = _http_get_bytes(url, MAX_TEXT_BYTES)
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
    raw, content_type = _http_get_bytes(image_url, MAX_IMAGE_BYTES)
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


if FastMCP is not None:
    mcp = FastMCP("wild-rift-official-patch-reader")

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


if __name__ == "__main__":
    if FastMCP is None:
        raise SystemExit("Instala el SDK primero: pip install -r local_ai/mcp_patch_updater/requirements.txt")
    mcp.run()
