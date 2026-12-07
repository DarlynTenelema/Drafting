# Bot Temporal de Pruebas para Chat de Voz (Drafting)

> **IMPORTANTE — FÁCIL DE ELIMINAR:**  
> Todo el código de este bot vive **exclusivamente dentro de esta carpeta `temp_voice_bot/`**.  
> Cuando termines de probar y confirmar que el sistema funciona de ambos lados, simplemente **borra la carpeta `temp_voice_bot/`** y no quedará ningún archivo ni dependencia residual en el proyecto.

---

## ¿Qué valida este bot?

Actúa como un **Jugador B real** (por ejemplo `XxtheyearxX` de `backend/golang/migrations/007_seed_mock_voice_players.sql`) y prueba el circuito completo de ambos lados:

1. **WebSocket `/ws/voice`** (presencia online + header `Authorization: Bearer ...`).
2. **Recepción de `voice_draft_ping`** cuando tú capturas el draft en tu teléfono.
3. **Sincronización mutua** (`POST /api/v1/voice/sync-draft`) para que en tu teléfono la tarjeta pase de 50% a 100% con `(Rechazar)` / `(Conectar)`.
4. **Consentimiento mutuo bidireccional** (`POST /api/v1/voice/rooms/{room_id}/pair-decision`).
5. **Audio WebRTC real en LiveKit (ida y vuelta)**:
   - **Bot → Tu teléfono**: emite dos tonos suaves cada 2 segundos para confirmar que tú lo escuchas y que se ilumina el indicador de quién habla.
   - **Tu teléfono → Bot**: mide en tiempo real los decibelios (dB) de tu micrófono en la consola, y tiene **Modo Eco (`e`)** para devolverte tu propia voz con ~1.2 s de retraso.

---

## Cómo usarlo (2 minutos)

1. Instala las 2 dependencias temporales **solo dentro de esta carpeta**:
   ```powershell
   cd temp_voice_bot
   npm install
   ```

2. Crea tu archivo `.env` a partir de la plantilla:
   ```powershell
   Copy-Item .env.example .env
   ```
   Edita `temp_voice_bot/.env` y configura:
   - `API_BASE_URL`: la URL de tu backend (por ejemplo tu URL de Railway `https://...` o `http://localhost:8080`).
   - **Una** opción de autenticación:
     - **Más rápida (si ya corriste `007_seed_mock_voice_players.sql`)**: pon `JWT_SECRET` (el mismo del backend) y `BOT_USER_ID=11111111-1111-4111-8111-111111111101` (`XxtheyearxX`).
     - **O sin `JWT_SECRET`**: pon `BOT_EMAIL` y `BOT_PASSWORD` de una cuenta de prueba registrada en tu app.
   - `ROSTER_PLAYERS`: los 5 nicknames exactos que salen en la pantalla de prueba que vas a capturar.

3. Arranca el bot:
   ```powershell
   npm start
   ```

4. Ahora en tu teléfono:
   - Abre la burbuja de Drafting y toca el botón de llamada para capturar el draft.
   - Verás en la consola del PC llegar `voice_draft_ping` → el bot espera 2s → envía su `sync-draft`.
   - En tu teléfono aparecerá la tarjeta de `XxtheyearxX` al **100%** con `Rechazar` / `Conectar`.
   - Pulsa **`Conectar`**: el bot aceptará automáticamente, ambos entrarán a **LiveKit**, escucharás el tono suave del bot y al hablar verás `[UPLINK OK] 🎤 Recibiendo voz...` en la consola del PC (o escribe `e` + Enter para escuchar tu propia voz en eco).

5. Cuando termines de probar, escribe `q` + Enter para colgar limpiamente (`POST /leave`) y cuando ya no necesites el bot, elimina la carpeta completa:
   ```powershell
   Remove-Item -Recurse -Force temp_voice_bot
   ```
