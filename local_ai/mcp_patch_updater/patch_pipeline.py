"""
Pipeline mensual seguro: MCP (Riot Games oficial) + Gemini 2.5 Flash + Validación determinista + Publicación OTA.

Hace exactamente las 3 tareas solicitadas:
1. Investiga mes a mes las notas de parche oficiales de Wild Rift (vía servidor MCP de solo lectura).
2. Detecta nuevos objetos, runas o campeones, descarga la imagen oficial y la recorta a 128x128 WebP
   (usando Gemini 2.5 Flash para detectar el cuadro si viene dentro de un banner).
3. Usa Gemini 2.5 Flash (Structured Output JSON) con texto + imágenes del parche para proponer
   actualizaciones a wr_vectors.json, pasa los candados de seguridad (cero maná en campeones sin maná,
   esquema válido) y, solo si pasas --publish, publica el paquete OTA a tu backend Go.

Uso seguro (primero siempre en modo vista previa --dry-run):
    python local_ai/mcp_patch_updater/patch_pipeline.py --dry-run

Cuando revises local_ai/mcp_patch_updater/staging/patch_report.md y estés conforme:
    python local_ai/mcp_patch_updater/patch_pipeline.py --publish
"""

from __future__ import annotations

import argparse
import base64
import io
import json
import os
import re
import unicodedata
from pathlib import Path

import httpx
from PIL import Image

from riot_mcp_server import (
    fetch_riot_image_base64_impl,
    fetch_wr_patch_note_impl,
    list_official_wr_patch_notes_impl,
)

ROOT = Path(__file__).resolve().parent.parent.parent
VECTORS_PATH = ROOT / "drafting" / "assets" / "data" / "wr_vectors.json"
STAGING_DIR = Path(__file__).resolve().parent / "staging"
STAGING_ICONS_DIR = STAGING_DIR / "icons"

GEMINI_MODEL = "gemini-2.5-flash"

MANALESS_CHAMPS = {
    "Aatrox", "Akali", "Ambessa", "Dr. Mundo", "Garen", "Gnar", "Katarina",
    "Kennen", "Lee Sin", "Mordekaiser", "Renekton", "Rengar", "Riven",
    "Rumble", "Sett", "Shen", "Shyvana", "Tryndamere", "Viego",
    "Vladimir", "Yasuo", "Yone", "Zed",
}

MANA_ITEMS_NORM = {
    "eco de luden", "vara de las edades", "baston del arcangel",
    "antorcha de fuego negro", "malignidad", "manamune",
    "corazon de hielo", "llegada del invierno",
}


def norm(text: str) -> str:
    nfkd = unicodedata.normalize("NFKD", text.lower().strip())
    return "".join(ch for ch in nfkd if not unicodedata.combining(ch))


def slugify(name: str) -> str:
    s = norm(name)
    s = re.sub(r"[^a-z0-9]+", "_", s).strip("_")
    return s[:80] or "icon"


def crop_to_webp_128(raw_bytes: bytes, bbox: list[int] | None = None) -> bytes:
    """Recorta (opcionalmente con bbox [ymin, xmin, ymax, xmax] normalizado 0..1000) a 128x128 WebP."""
    img = Image.open(io.BytesIO(raw_bytes)).convert("RGBA")
    w, h = img.size
    if bbox and len(bbox) == 4:
        ymin, xmin, ymax, xmax = bbox
        x1 = max(0, min(w - 1, int(xmin * w / 1000)))
        y1 = max(0, min(h - 1, int(ymin * h / 1000)))
        x2 = max(x1 + 1, min(w, int(xmax * w / 1000)))
        y2 = max(y1 + 1, min(h, int(ymax * h / 1000)))
        img = img.crop((x1, y1, x2, y2))
    else:
        # Recorte centrado cuadrado si no es cuadrado
        side = min(w, h)
        left = (w - side) // 2
        top = (h - side) // 2
        img = img.crop((left, top, left + side, top + side))

    img = img.resize((128, 128), Image.Resampling.LANCZOS)
    out = io.BytesIO()
    img.save(out, format="WEBP", quality=88, method=6)
    return out.getvalue()


def build_gemini_client():
    """Inicializa el cliente de Gemini 2.5 Flash usando GEMINI_API_KEY o, por defecto,
    el Service Account de Google Cloud (GOOGLE_PLAY_SERVICE_ACCOUNT_JSON -> Vertex AI),
    igual que backend/golang/internal/gemini/client.go.
    """
    from google import genai

    api_key = (os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY") or "").strip()
    if api_key:
        return genai.Client(api_key=api_key)

    sa_raw = (os.getenv("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON") or "").strip()
    if sa_raw:
        # Limpiar posibles comillas exteriores de .env
        if (sa_raw.startswith("'") and sa_raw.endswith("'")) or (sa_raw.startswith('"') and sa_raw.endswith('"')):
            sa_raw = sa_raw[1:-1]
        # Si viene escapado con \" desde .env, desescapar
        try:
            sa_info = json.loads(sa_raw)
        except json.JSONDecodeError:
            sa_info = json.loads(sa_raw.replace('\\"', '"').replace("\\\\n", "\\n"))

        project_id = str(sa_info.get("project_id") or "").strip()
        if not project_id:
            raise RuntimeError("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON no contiene project_id.")

        from google.oauth2 import service_account

        creds = service_account.Credentials.from_service_account_info(
            sa_info,
            scopes=["https://www.googleapis.com/auth/cloud-platform"],
        )
        location = os.getenv("VERTEX_LOCATION", "us-central1").strip() or "us-central1"
        print(f"Usando Google Cloud Vertex AI (proyecto: {project_id}, región: {location})...")
        return genai.Client(
            vertexai=True,
            project=project_id,
            location=location,
            credentials=creds,
        )

    raise RuntimeError(
        "Falta GEMINI_API_KEY o GOOGLE_PLAY_SERVICE_ACCOUNT_JSON en tu .env. Nunca guardes credenciales en el código."
    )


def analyze_patch_with_gemini(patch_note: dict, current_vectors: dict) -> dict:
    """Llama a Gemini 2.5 Flash (Structured JSON) con el texto + lista de imágenes del parche oficial."""
    from google.genai import types

    client = build_gemini_client()
    known_champs = sorted(current_vectors.get("champions", {}).keys())

    prompt = f"""
Eres un analista técnico experto en League of Legends: Wild Rift.
Analiza estas NOTAS OFICIALES DE PARCHE de Riot Games y devuelve EXCLUSIVAMENTE un JSON válido
con los cambios concretos para actualizar nuestra app (Libro de conocimiento y Laboratorio de Draft).

REGLAS ESTRICTAS:
1. Solo reporta cambios que aparezcan explícitamente en el parche oficial.
2. Nunca asignes objetos de maná ni la runa "Banda de maná" a campeones sin maná ({", ".join(sorted(MANALESS_CHAMPS))}).
3. Para cada nuevo objeto, nueva runa o nuevo campeón que detectes, indica la mejor URL de imagen
   tomada EXACTAMENTE de la lista `IMAGES` provista abajo (no inventes URLs).
4. En `power_curve` usa siempre [temprano, medio, tardio] con valores 1 (Rojo/Débil), 2 (Amarillo/Medio), 3 (Verde/Fuerte).

CAMPEONES YA EXISTENTES ({len(known_champs)}):
{", ".join(known_champs)}

TÍTULO DEL PARCHE:
{patch_note["title"]}

IMÁGENES DISPONIBLES EN EL PARCHE:
{json.dumps(patch_note["images"][:50], ensure_ascii=False)}

TEXTO OFICIAL DEL PARCHE:
{patch_note["text"][:35000]}

Devuelve JSON con esta estructura exacta:
{{
  "patch_version": "ej. 6.2a",
  "summary_es": "Resumen breve en español de los cambios clave del parche",
  "new_icons": [
    {{
      "category": "items | runes | champions",
      "name": "Nombre oficial en español",
      "image_url": "URL exacta de la lista IMAGES",
      "bbox": null
    }}
  ],
  "new_champions": [
    {{
      "name": "Nombre del campeón nuevo",
      "roles": ["Jungle"],
      "vec": [3,0,0,2,2,1,2,2,1,2,0,3,1,1,0,0],
      "power_curve": [3, 2, 1],
      "runes": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos",
      "items": ["Eclipse", "Cuchilla negra", "Calibrador de Sterak"],
      "image_url": "URL exacta de la lista IMAGES"
    }}
  ],
  "champion_updates": [
    {{
      "name": "Nombre exacto del campeón",
      "power_curve": [2, 3, 2],
      "role_builds": {{
        "Baron": [
          {{"label": "Estándar", "runes": "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos", "items": ["Objeto 1", "Objeto 2", "Objeto 3"]}}
        ]
      }}
    }}
  ]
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


def apply_and_validate_updates(current_vectors: dict, ai_delta: dict) -> tuple[dict, list[str]]:
    """Aplica el delta de Gemini sobre wr_vectors.json aplicando candados estrictos anti-errores."""
    updated = json.loads(json.dumps(current_vectors))
    logs: list[str] = []

    patch_ver = str(ai_delta.get("patch_version") or "").strip()
    if patch_ver:
        updated["version"] = f"{patch_ver}-ota"

    champs = updated["champions"]
    champ_lookup = {norm(k): k for k in champs}
    lanes = updated.setdefault("lanes", {})

    # Procesar campeones nuevos propuestos por el parche oficial
    for new_c in ai_delta.get("new_champions", []) or []:
        cname = str(new_c.get("name") or "").strip()
        if not cname or norm(cname) in champ_lookup:
            continue
        roles = [r for r in (new_c.get("roles") or []) if r in ("Baron", "Jungle", "Mid", "Dragon", "Support")]
        vec = new_c.get("vec")
        pc = new_c.get("power_curve")
        runes = str(new_c.get("runes") or "").strip()
        items = [str(x).strip() for x in (new_c.get("items") or []) if str(x).strip()]
        if not roles or not isinstance(vec, list) or len(vec) != 16 or not runes or len(items) < 3:
            logs.append(f"[OMITIDO NUEVO] '{cname}' incompleto; revisar manualmente.")
            continue
        clean_pc = pc if (isinstance(pc, list) and len(pc) == 3 and all(v in (1, 2, 3) for v in pc)) else [2, 2, 2]
        champs[cname] = {
            "roles": roles,
            "vec": [max(0, min(3, int(v))) for v in vec],
            "tags": [],
            "runes": runes,
            "items": items[:3],
            "power_curve": clean_pc,
            "role_builds": {
                r: [{"label": "Estándar", "runes": runes, "items": items[:3]}] for r in roles
            },
        }
        for r in roles:
            lane_list = lanes.setdefault(r, [])
            if cname not in lane_list:
                lane_list.append(cname)
                lane_list.sort()
        champ_lookup[norm(cname)] = cname
        updated["total_champions"] = len(champs)
        logs.append(f"[NUEVO CAMPEÓN AGREGADO] {cname} ({', '.join(roles)})")

    for upd in ai_delta.get("champion_updates", []) or []:
        raw_name = str(upd.get("name") or "").strip()
        name = champ_lookup.get(norm(raw_name))
        if not name:
            logs.append(f"[NUEVO / NO EN CATÁLOGO] '{raw_name}' no está todavía en los {len(champs)} campeones base (revisar para agregar).")
            continue

        c = champs[name]
        pc = upd.get("power_curve")
        if isinstance(pc, list) and len(pc) == 3 and all(v in (1, 2, 3) for v in pc):
            c["power_curve"] = pc
            logs.append(f"[OK] {name}: curva de poder actualizada a {pc}")

        rb = upd.get("role_builds")
        if isinstance(rb, dict):
            for role, opts in rb.items():
                if role not in c.get("roles", []) or not isinstance(opts, list) or not opts:
                    continue
                clean_opts = []
                for opt in opts:
                    runes = str(opt.get("runes") or "").strip()
                    items = [str(x).strip() for x in (opt.get("items") or []) if str(x).strip()]
                    if not runes or len(items) < 3:
                        continue
                    # Candado de seguridad: prohibir maná en campeones sin maná
                    if name in MANALESS_CHAMPS:
                        if "banda de mana" in norm(runes) or any(norm(it) in MANA_ITEMS_NORM for it in items):
                            logs.append(f"[BLOQUEADO] {name} ({role}): Gemini propuso maná en campeón sin maná.")
                            continue
                    clean_opts.append({
                        "label": str(opt.get("label") or "Estándar").strip(),
                        "runes": runes,
                        "items": items[:3],
                    })
                if clean_opts:
                    c.setdefault("role_builds", {})[role] = clean_opts
                    logs.append(f"[OK] {name} ({role}): {len(clean_opts)} opciones de build/runas actualizadas.")

    return updated, logs


def process_new_icons(ai_delta: dict) -> tuple[dict, list[tuple[str, str, Path]]]:
    """Descarga y recorta a 128x128 WebP cada ícono nuevo detectado."""
    manifest: dict[str, dict[str, str]] = {"items": {}, "runes": {}, "champions": {}}
    saved: list[tuple[str, str, Path]] = []

    for entry in ai_delta.get("new_icons", []) or []:
        cat = str(entry.get("category") or "").strip().lower()
        name = str(entry.get("name") or "").strip()
        img_url = str(entry.get("image_url") or "").strip()
        bbox = entry.get("bbox")
        if cat not in manifest or not name or not img_url:
            continue
        try:
            img_info = fetch_riot_image_base64_impl(img_url)
            raw_bytes = base64.b64decode(img_info["base64"])
            webp_bytes = crop_to_webp_128(raw_bytes, bbox=bbox if isinstance(bbox, list) else None)
            slug = slugify(name)
            out_dir = STAGING_ICONS_DIR / cat
            out_dir.mkdir(parents=True, exist_ok=True)
            out_file = out_dir / f"{slug}.webp"
            out_file.write_bytes(webp_bytes)
            manifest[cat][norm(name)] = f"/wr-data/icons/{cat}/{slug}"
            saved.append((cat, slug, out_file))
        except Exception as exc:
            print(f"[WARN] No se pudo procesar ícono '{name}' ({img_url}): {exc}")

    return manifest, saved


def publish_to_backend(vectors_payload: dict, manifest: dict, saved_icons: list[tuple[str, str, Path]]) -> None:
    """Publica íconos y bundle OTA al backend Go usando WR_PATCH_PUBLISH_SECRET."""
    api_base = os.getenv("DRAFTING_API_URL", "https://drafting-production-0963.up.railway.app").rstrip("/")
    secret = os.getenv("WR_PATCH_PUBLISH_SECRET", "").strip()
    if not secret:
        raise RuntimeError("Falta WR_PATCH_PUBLISH_SECRET en el entorno para publicar.")

    headers = {"X-Patch-Secret": secret, "Content-Type": "application/json"}
    with httpx.Client(timeout=20.0) as client:
        for cat, slug, path in saved_icons:
            b64 = base64.b64encode(path.read_bytes()).decode("ascii")
            r = client.post(
                f"{api_base}/wr-data/icons",
                headers=headers,
                json={"category": cat, "slug": slug, "data_base64": b64},
            )
            r.raise_for_status()
            print(f"[OTA ICON OK] {cat}/{slug} -> {r.json().get('url')}")

        pub_res = client.post(
            f"{api_base}/wr-data/publish",
            headers=headers,
            json={
                "patch_version": vectors_payload.get("version", ""),
                "vectors": vectors_payload,
                "icon_manifest": manifest,
            },
        )
        pub_res.raise_for_status()
        print(f"[OTA BUNDLE PUBLICADO] {pub_res.json()}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Actualizador mensual seguro con MCP + Gemini 2.5 Flash")
    parser.add_argument("--patch-url", help="URL oficial específica de nota de parche (opcional)")
    parser.add_argument("--dry-run", action="store_true", default=True, help="Solo genera vista previa local (defecto)")
    parser.add_argument("--publish", action="store_true", help="Publica los cambios validados al backend Go (OTA)")
    args = parser.parse_args()

    try:
        from dotenv import load_dotenv
        load_dotenv(ROOT / ".env")
        load_dotenv(ROOT / "backend" / "golang" / ".env")
    except Exception:
        pass

    STAGING_DIR.mkdir(parents=True, exist_ok=True)
    current_vectors = json.loads(VECTORS_PATH.read_text(encoding="utf-8"))

    if args.patch_url:
        patch_url = args.patch_url
    else:
        notes = list_official_wr_patch_notes_impl(limit=3)
        if not notes:
            raise SystemExit("No se encontraron notas de parche en el índice oficial de Riot.")
        print(f"Último parche detectado: {notes[0]['title']} ({notes[0]['url']})")
        patch_url = notes[0]["url"]

    patch_note = fetch_wr_patch_note_impl(patch_url)
    ai_delta = analyze_patch_with_gemini(patch_note, current_vectors)
    updated_vectors, logs = apply_and_validate_updates(current_vectors, ai_delta)
    manifest, saved_icons = process_new_icons(ai_delta)

    (STAGING_DIR / "wr_vectors_staged.json").write_text(
        json.dumps(updated_vectors, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    (STAGING_DIR / "icon_manifest_staged.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )

    report = [
        f"# Reporte de Parche Oficial ({ai_delta.get('patch_version', 'N/A')})",
        f"Fuente: {patch_url}",
        "",
        "## Resumen",
        str(ai_delta.get("summary_es") or ""),
        "",
        f"## Íconos nuevos recortados ({len(saved_icons)})",
        *[f"- `{cat}/{slug}` -> `{p}`" for cat, slug, p in saved_icons],
        "",
        "## Cambios validados",
        *[f"- {line}" for line in logs],
    ]
    report_path = STAGING_DIR / "patch_report.md"
    report_path.write_text("\n".join(report), encoding="utf-8")
    print(f"Vista previa generada en: {report_path}")

    if args.publish:
        publish_to_backend(updated_vectors, manifest, saved_icons)
    else:
        print("Modo --dry-run activo: revisa staging/patch_report.md y ejecuta con --publish para subir OTA.")


if __name__ == "__main__":
    main()
