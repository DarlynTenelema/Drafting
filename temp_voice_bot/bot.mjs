import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';
import WebSocket from 'ws';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

// ---------------------------------------------------------------------------
// 1. Cargar variables desde temp_voice_bot/.env (si existe) sin dependencias extra
// ---------------------------------------------------------------------------
function loadEnvFile(filePath) {
  if (!fs.existsSync(filePath)) return;
  const lines = fs.readFileSync(filePath, 'utf8').split(/\r?\n/);
  for (const raw of lines) {
    const line = raw.trim();
    if (!line || line.startsWith('#')) continue;
    const eq = line.indexOf('=');
    if (eq <= 0) continue;
    const key = line.slice(0, eq).trim();
    const val = line.slice(eq + 1).trim().replace(/^["']|["']$/g, '');
    if (!(key in process.env) || process.env[key] === '') {
      process.env[key] = val;
    }
  }
}

loadEnvFile(path.join(__dirname, '.env'));

const API_BASE_URL = (process.env.API_BASE_URL || 'http://localhost:8080').replace(/\/+$/, '');
const BOT_USER_ID = (process.env.BOT_USER_ID || '11111111-1111-4111-8111-111111111101').trim();
const JWT_SECRET = (process.env.JWT_SECRET || '').trim();
const BOT_EMAIL = (process.env.BOT_EMAIL || '').trim();
const BOT_PASSWORD = (process.env.BOT_PASSWORD || '').trim();
let BOT_JWT = (process.env.BOT_JWT || '').trim();

const ROSTER_PLAYERS = (
  process.env.ROSTER_PLAYERS ||
  'XxtheyearxX,MadnessTartaros,Adrianotwog,Paladyn,Sett Zed y Zeris'
)
  .split(',')
  .map((s) => s.trim())
  .filter(Boolean);

const BOT_ACTION = (process.env.BOT_ACTION || 'accept').toLowerCase() === 'reject' ? 'reject' : 'accept';
const SYNC_DELAY_MS = Number(process.env.SYNC_DELAY_MS || 2000);
const AUTO_ACCEPT = (process.env.AUTO_ACCEPT || 'true').toLowerCase() !== 'false';
let enableTestTone = (process.env.ENABLE_TEST_TONE || 'true').toLowerCase() !== 'false';
let echoMode = (process.env.ECHO_MODE || 'false').toLowerCase() === 'true';

// Estado en ejecución
let activeRoomId = '';
let pendingHostUserId = '';
let ws = null;
let lkRoom = null;
let lkAudioSource = null;
let toneTimer = null;
const echoQueue = [];

// ---------------------------------------------------------------------------
// 2. Utilidades JWT y HTTP
// ---------------------------------------------------------------------------
function base64Url(buf) {
  return Buffer.from(buf).toString('base64').replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
}

function mintMockJwt(userId, secret) {
  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  // jti vacío ("") coincide con user.SessionToken == "" de los usuarios mock de 007_seed_mock_voice_players.sql
  const payload = base64Url(
    JSON.stringify({
      sub: userId,
      jti: '',
      iat: now,
      exp: now + 7200,
      iss: 'drafting-api',
    })
  );
  const sig = crypto.createHmac('sha256', secret).update(`${header}.${payload}`).digest();
  return `${header}.${payload}.${base64Url(sig)}`;
}

async function resolveBotToken() {
  if (BOT_JWT) return BOT_JWT;
  if (BOT_EMAIL && BOT_PASSWORD) {
    console.log(`[AUTH] Iniciando sesión como ${BOT_EMAIL}...`);
    const res = await fetch(`${API_BASE_URL}/api/v1/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: BOT_EMAIL, password: BOT_PASSWORD }),
    });
    const text = await res.text();
    if (!res.ok) throw new Error(`Login falló (${res.status}): ${text}`);
    const data = JSON.parse(text);
    const tok = data.token || data.access_token || data.session_token;
    if (!tok) throw new Error(`No se encontró token en la respuesta de login: ${text}`);
    return tok;
  }
  if (JWT_SECRET && BOT_USER_ID) {
    console.log(`[AUTH] Generando JWT HS256 temporal para usuario mock ${BOT_USER_ID}...`);
    return mintMockJwt(BOT_USER_ID, JWT_SECRET);
  }
  throw new Error(
    'Falta configuración de autenticación. Define BOT_JWT, o (JWT_SECRET + BOT_USER_ID), o (BOT_EMAIL + BOT_PASSWORD) en temp_voice_bot/.env'
  );
}

async function apiPost(endpoint, body) {
  const res = await fetch(`${API_BASE_URL}${endpoint}`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${BOT_JWT}`,
    },
    body: JSON.stringify(body),
  });
  const text = await res.text();
  let json = null;
  try {
    json = JSON.parse(text);
  } catch {
    json = { raw: text };
  }
  return { ok: res.ok, status: res.status, data: json };
}

async function apiGet(endpoint) {
  const res = await fetch(`${API_BASE_URL}${endpoint}`, {
    method: 'GET',
    headers: { Authorization: `Bearer ${BOT_JWT}` },
  });
  const text = await res.text();
  let json = null;
  try {
    json = JSON.parse(text);
  } catch {
    json = { raw: text };
  }
  return { ok: res.ok, status: res.status, data: json };
}

// ---------------------------------------------------------------------------
// 3. Conexión real a LiveKit (WebRTC Audio Bidireccional)
// ---------------------------------------------------------------------------
async function connectLiveKitAudio(lkUrl, lkToken, roomId) {
  if (!lkUrl || !lkToken) {
    console.warn('[LIVEKIT] El servidor no devolvió livekit_url / livekit_token (revisa LIVEKIT_* en el backend).');
    return;
  }
  if (lkRoom) {
    console.log('[LIVEKIT] Ya conectado a la sala de audio.');
    return;
  }

  let rtc;
  try {
    rtc = await import('@livekit/rtc-node');
  } catch (err) {
    console.error('[LIVEKIT] No se pudo cargar @livekit/rtc-node. Ejecuta `npm install` dentro de temp_voice_bot/.', err.message);
    return;
  }

  const { Room, RoomEvent, AudioSource, LocalAudioTrack, TrackPublishOptions, TrackSource, AudioFrame, AudioStream } = rtc;

  console.log(`[LIVEKIT] Conectando a sala WebRTC real (${lkUrl})...`);
  const room = new Room();

  room.on(RoomEvent.ParticipantConnected, (p) => {
    console.log(`[LIVEKIT] Participante conectado: ${p.name || p.identity} (${p.identity})`);
  });

  room.on(RoomEvent.TrackSubscribed, async (track, _pub, participant) => {
    if (track.kind !== 1 /* KIND_AUDIO */ && track.kind !== 'audio') return;
    console.log(`[LIVEKIT] 🎧 Suscrito al micrófono de ${participant.name || participant.identity}. ¡Habla en tu teléfono!`);

    const stream = new AudioStream(track, 48000, 1);
    let lastLog = 0;

    for await (const frame of stream) {
      const samples = frame.data; // Int16Array
      if (!samples || samples.length === 0) continue;

      // Modo Eco: encola tu propia voz y la reproduce ~1.2s después
      if (echoMode) {
        echoQueue.push(new Int16Array(samples));
      }

      // Medidor RMS cada 500ms para confirmar visualmente que tu micrófono llega al bot
      const now = Date.now();
      if (now - lastLog >= 500) {
        lastLog = now;
        let sumSq = 0;
        for (let i = 0; i < samples.length; i++) {
          const n = samples[i] / 32768;
          sumSq += n * n;
        }
        const rms = Math.sqrt(sumSq / samples.length);
        const db = rms > 0.00001 ? Math.round(20 * Math.log10(rms)) : -90;
        const bars = Math.max(0, Math.min(10, Math.round((db + 60) / 5)));
        const meter = '█'.repeat(bars) + '░'.repeat(10 - bars);
        if (db > -50) {
          console.log(`[UPLINK OK] 🎤 Recibiendo voz de ${participant.name || participant.identity} [${meter}] ${db} dB`);
        }
      }
    }
  });

  room.on(RoomEvent.Disconnected, () => {
    console.log('[LIVEKIT] Desconectado de la sala de audio.');
    stopAudioPublisher();
    lkRoom = null;
  });

  await room.connect(lkUrl, lkToken, { autoSubscribe: true, dynacast: false });
  lkRoom = room;
  console.log(`[LIVEKIT] ✅ Conectado a la sala ${room.name} (roomId=${roomId})`);

  // Publicar pista de audio sintética (48 kHz, mono, frames de 10 ms = 480 muestras)
  const sampleRate = 48000;
  const channels = 1;
  const samplesPerFrame = 480; // 10 ms
  const source = new AudioSource(sampleRate, channels);
  lkAudioSource = source;

  const track = LocalAudioTrack.createAudioTrack('bot-test-mic', source);
  const opts = new TrackPublishOptions();
  opts.source = TrackSource.SOURCE_MICROPHONE;
  await room.localParticipant.publishTrack(track, opts);
  console.log('[LIVEKIT] 🔊 Pista de audio del bot publicada. Deberías escuchar un tono suave cada 2s en tu teléfono.');

  let frameIndex = 0;
  let phase = 0;

  toneTimer = setInterval(async () => {
    if (!lkAudioSource) return;
    try {
      const pcm = new Int16Array(samplesPerFrame);

      // Si modo eco está activo y tenemos ~1.2s (120 frames) acumulados, reproducimos tu propia voz
      if (echoMode && echoQueue.length > 120) {
        const delayed = echoQueue.shift();
        if (delayed && delayed.length === samplesPerFrame) {
          pcm.set(delayed);
        }
      } else if (enableTestTone) {
        // Dos tonos suaves (440 Hz y 554 Hz) durante 250 ms cada 2 segundos
        const cyclePos = frameIndex % 200; // 200 * 10ms = 2.0s
        if (cyclePos < 25) {
          const freq = Math.floor(frameIndex / 200) % 2 === 0 ? 440 : 554.37;
          const step = (2 * Math.PI * freq) / sampleRate;
          for (let i = 0; i < samplesPerFrame; i++) {
            pcm[i] = Math.round(Math.sin(phase) * 6000);
            phase += step;
          }
        }
      }

      frameIndex++;
      const frame = new AudioFrame(pcm, sampleRate, channels, samplesPerFrame);
      await lkAudioSource.captureFrame(frame);
    } catch {
      // Ignorar errores al cerrar
    }
  }, 10);
}

function stopAudioPublisher() {
  if (toneTimer) {
    clearInterval(toneTimer);
    toneTimer = null;
  }
  echoQueue.length = 0;
  lkAudioSource = null;
}

// ---------------------------------------------------------------------------
// 4. Flujo de Señalización (/ws/voice + REST)
// ---------------------------------------------------------------------------
async function syncDraftAsBot() {
  console.log(`[SYNC] Enviando captura simulada del bot (${ROSTER_PLAYERS.length} jugadores)...`);
  const res = await apiPost('/api/v1/voice/sync-draft', { players: ROSTER_PLAYERS });
  if (!res.ok) {
    console.error(`[SYNC] ❌ Falló POST /api/v1/voice/sync-draft (${res.status}):`, res.data);
    return;
  }
  console.log('[SYNC] ✅ Respuesta sync-draft:', {
    synced: res.data.synced,
    waiting: res.data.waiting,
    match_ratio: res.data.match_ratio,
    room_id: res.data.room_id,
    peers: (res.data.participants || res.data.candidates_notified || []).map((p) => p.wr_nickname),
  });
  if (res.data.room_id) activeRoomId = res.data.room_id;
  if (res.data.synced && Array.isArray(res.data.participants) && res.data.participants.length > 0) {
    pendingHostUserId = res.data.participants[0].user_id;
    console.log(`[SYNC] Tarjeta al 100% lista en tu teléfono. Pulsa "Conectar" en tu app (o pulsa [a] aquí).`);
  }
}

async function sendPairDecision(roomId, targetUserId, action) {
  if (!roomId || !targetUserId) {
    console.warn('[PAIR] Falta roomId o targetUserId.');
    return;
  }
  console.log(`[PAIR] Enviando decisión "${action}" sobre ${targetUserId} en sala ${roomId}...`);
  const res = await apiPost(`/api/v1/voice/rooms/${roomId}/pair-decision`, {
    target_user_id: targetUserId,
    action,
  });
  if (!res.ok) {
    console.error(`[PAIR] ❌ Error (${res.status}):`, res.data);
    return;
  }
  console.log('[PAIR] ✅ Respuesta:', {
    status: res.data.status,
    mutual_accepted: res.data.mutual_accepted,
    rejected: res.data.rejected,
  });
  if (res.data.mutual_accepted) {
    await connectLiveKitAudio(res.data.livekit_url, res.data.livekit_token, res.data.room_id || roomId);
  }
}

function connectWebSocket() {
  const wsUrl = API_BASE_URL.replace(/^https:\/\//, 'wss://').replace(/^http:\/\//, 'ws://') + '/ws/voice';
  console.log(`[WS] Conectando a ${wsUrl} (con header Authorization)...`);

  ws = new WebSocket(wsUrl, {
    headers: { Authorization: `Bearer ${BOT_JWT}` },
  });

  ws.on('open', () => {
    console.log('[WS] ✅ Conectado y online. Esperando que captures el draft en tu teléfono...');
  });

  ws.on('message', async (raw) => {
    let msg;
    try {
      msg = JSON.parse(raw.toString('utf8'));
    } catch {
      return;
    }
    const { type, payload = {} } = msg;
    console.log(`\n[WS EVENT] ${type}`, JSON.stringify(payload));

    if (type === 'voice_draft_ping') {
      activeRoomId = payload.room_id || activeRoomId;
      pendingHostUserId = payload.host_user_id || pendingHostUserId;
      console.log(`[BOT] Recibido ping de ${payload.host_nickname}. Esperando ${SYNC_DELAY_MS}ms para sincronizar...`);
      setTimeout(() => syncDraftAsBot(), SYNC_DELAY_MS);
    } else if (type === 'voice_pair_waiting') {
      activeRoomId = payload.room_id || activeRoomId;
      pendingHostUserId = payload.peer_user_id || pendingHostUserId;
      console.log(`[BOT] ${payload.wr_nickname} pulsó "Conectar" en tu teléfono!`);
      if (AUTO_ACCEPT) {
        await sendPairDecision(activeRoomId, pendingHostUserId, BOT_ACTION);
      } else {
        console.log('[BOT] Pulsa [a] para aceptar o [r] para rechazar.');
      }
    } else if (type === 'voice_pair_connected') {
      activeRoomId = payload.room_id || activeRoomId;
      console.log(`[BOT] 🎉 Consentimiento mutuo completado con ${payload.wr_nickname}!`);
      await connectLiveKitAudio(payload.livekit_url, payload.livekit_token, activeRoomId);
    } else if (type === 'voice_pair_rejected') {
      console.log(`[BOT] 🚫 Par rechazado por ${payload.wr_nickname}.`);
    } else if (type === 'voice_room_closed') {
      console.log('[BOT] Sala cerrada por el servidor.');
      stopAudioPublisher();
      if (lkRoom) {
        await lkRoom.disconnect().catch(() => {});
        lkRoom = null;
      }
    }
  });

  ws.on('close', (code, reason) => {
    console.log(`[WS] Conexión cerrada (code=${code}, reason=${reason.toString()})`);
  });

  ws.on('error', (err) => {
    console.error('[WS] Error:', err.message);
  });
}

// ---------------------------------------------------------------------------
// 5. Controles interactivos por teclado + Arranque
// ---------------------------------------------------------------------------
function setupConsoleControls() {
  console.log('\nControles en consola:');
  console.log('  [s] Enviar sync-draft manualmente ahora');
  console.log('  [a] Aceptar llamada del par pendiente');
  console.log('  [r] Rechazar llamada del par pendiente');
  console.log('  [e] Activar/Desactivar modo ECO (escuchar tu propia voz con retraso)');
  console.log('  [t] Activar/Desactivar tono de prueba del bot');
  console.log('  [q] Salir de la sala limpiamente y cerrar el bot\n');

  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  rl.on('line', async (line) => {
    const cmd = line.trim().toLowerCase();
    if (cmd === 's') {
      await syncDraftAsBot();
    } else if (cmd === 'a') {
      await sendPairDecision(activeRoomId, pendingHostUserId, 'accept');
    } else if (cmd === 'r') {
      await sendPairDecision(activeRoomId, pendingHostUserId, 'reject');
    } else if (cmd === 'e') {
      echoMode = !echoMode;
      console.log(`[AUDIO] Modo ECO: ${echoMode ? 'ACTIVADO (escucharás tu voz ~1.2s después)' : 'DESACTIVADO'}`);
    } else if (cmd === 't') {
      enableTestTone = !enableTestTone;
      console.log(`[AUDIO] Tono de prueba: ${enableTestTone ? 'ACTIVADO' : 'DESACTIVADO'}`);
    } else if (cmd === 'q') {
      await shutdown();
    }
  });
}

async function shutdown() {
  console.log('\n[BOT] Cerrando...');
  stopAudioPublisher();
  if (lkRoom) {
    await lkRoom.disconnect().catch(() => {});
    lkRoom = null;
  }
  if (activeRoomId) {
    await apiPost(`/api/v1/voice/rooms/${activeRoomId}/leave`, { reason: 'normal' }).catch(() => {});
    console.log(`[BOT] Salida registrada en sala ${activeRoomId}.`);
  }
  if (ws) ws.close();
  process.exit(0);
}

process.on('SIGINT', shutdown);

async function main() {
  console.log('=== Drafting Temporary Voice Test Bot ===');
  console.log(`Backend: ${API_BASE_URL}`);
  console.log(`Roster:  ${ROSTER_PLAYERS.join(' | ')}`);

  BOT_JWT = await resolveBotToken();

  const profile = await apiGet('/api/v1/voice/profile');
  if (!profile.ok) {
    throw new Error(`No se pudo verificar el perfil del bot (HTTP ${profile.status}): ${JSON.stringify(profile.data)}`);
  }
  console.log(
    `[AUTH] ✅ Bot autenticado como "${profile.data.wr_nickname || profile.data.user_id}" ` +
      `(color=${profile.data.voice_card_color}, puntos=${profile.data.voice_points}, livekit_configured=${profile.data.livekit_configured})`
  );

  connectWebSocket();
  setupConsoleControls();
}

main().catch((err) => {
  console.error('❌ Error fatal:', err.message);
  process.exit(1);
});
