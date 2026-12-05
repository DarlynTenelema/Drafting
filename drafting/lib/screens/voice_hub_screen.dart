import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/config/app_config.dart';
import '../core/models/voice_models.dart';
import '../core/services/api_client.dart';
import '../core/services/native_service.dart';
import '../core/services/session_service.dart';
import '../core/services/voice_service.dart';
import '../shared/utils/app_snackbar.dart';
import '../theme/app_theme.dart';

/// Hub de Chat de Voz para Wild Rift:
/// - Registro de Nickname + #TAG (y alias único opcional)
/// - Tarjeta de Reputación en vivo (Verde / Azul / Amarillo / Naranja / Rojo)
/// - Sincronización mutua por captura de draft (hasta 5 jugadores)
class VoiceHubScreen extends StatefulWidget {
  const VoiceHubScreen({super.key});

  @override
  State<VoiceHubScreen> createState() => _VoiceHubScreenState();
}

class _VoiceHubScreenState extends State<VoiceHubScreen> {
  final _nickController = TextEditingController();
  final _tagController = TextEditingController();
  final _aliasController = TextEditingController();
  final _manualRosterController = TextEditingController();

  VoiceProfile? _profile;
  VoiceDraftSyncResult? _lastSync;
  bool _loading = true;
  bool _saving = false;
  bool _syncing = false;
  bool _optIn = true;
  bool _inCall = false;
  bool _isMuted = false;
  int _callParticipants = 0;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _refreshCallState();
  }

  Future<void> _refreshCallState() async {
    final state = await NativeService.getVoiceCallState();
    if (!mounted) return;
    setState(() {
      _inCall = state['isConnected'] == true;
      _isMuted = state['isMuted'] == true;
      _callParticipants = (state['participantCount'] as num?)?.toInt() ?? 0;
    });
  }

  Future<void> _connectLiveAudio(VoiceDraftSyncResult res) async {
    if (!res.livekitConfigured || res.livekitToken.isEmpty) {
      AppSnackBar.show(context, 'Configura LiveKit en Railway para activar el audio en vivo.', isError: true);
      return;
    }
    final mic = await Permission.microphone.request();
    if (!mic.isGranted) {
      if (!mounted) return;
      AppSnackBar.show(context, 'Se necesita permiso de micrófono para entrar a la llamada.', isError: true);
      return;
    }
    final token = await SessionService.getSessionToken() ?? '';
    final conn = await NativeService.connectVoiceRoom(
      livekitUrl: res.livekitUrl,
      livekitToken: res.livekitToken,
      roomId: res.roomId,
      baseUrl: AppConfig.apiBaseUrl,
      sessionToken: token,
    );
    if (!mounted) return;
    await _refreshCallState();
    if (!mounted) return;
    AppSnackBar.show(
      context,
      (conn['message'] ?? 'Estado de voz actualizado').toString(),
      isError: conn['ok'] != true,
    );
  }

  Future<void> _toggleMute() async {
    final muted = await NativeService.toggleVoiceMute();
    if (!mounted) return;
    setState(() => _isMuted = muted);
  }

  Future<void> _hangUp() async {
    await NativeService.leaveVoiceRoom(reason: 'normal');
    if (!mounted) return;
    await _refreshCallState();
    await _loadProfile();
    if (!mounted) return;
    AppSnackBar.show(context, 'Llamada finalizada');
  }

  @override
  void dispose() {
    _nickController.dispose();
    _tagController.dispose();
    _aliasController.dispose();
    _manualRosterController.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    setState(() => _loading = true);
    try {
      final profile = await VoiceService.instance.getProfile();
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _nickController.text = profile.wrNickname;
        _tagController.text = profile.wrTag;
        _aliasController.text = profile.wrAlias;
        _optIn = profile.voiceOptIn;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      AppSnackBar.show(context, e.toString(), isError: true);
    }
  }

  Future<void> _saveProfile() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await VoiceService.instance.updateProfile(
        wrNickname: _nickController.text,
        wrTag: _tagController.text,
        wrAlias: _aliasController.text,
        voiceOptIn: _optIn,
      );
      if (!mounted) return;
      AppSnackBar.show(context, 'Identidad de Wild Rift guardada para Chat de Voz');
      await _loadProfile();
    } on ApiException catch (e) {
      if (!mounted) return;
      AppSnackBar.show(context, e.message, isError: true);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.show(context, 'Error guardando perfil: $e', isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _syncManualRoster() async {
    if (_syncing) return;
    final raw = _manualRosterController.text.trim();
    final players = raw
        .split(RegExp(r'[\n,;]+'))
        .map((s) => s.trim())
        .where((s) => s.length >= 2)
        .toList();

    if (players.length < 2) {
      AppSnackBar.show(
        context,
        'Escribe o pega al menos 2 nicknames del draft separados por coma o salto de línea.',
        isError: true,
      );
      return;
    }

    setState(() => _syncing = true);
    try {
      final result = await VoiceService.instance.syncDraftPlayers(players);
      if (!mounted) return;
      setState(() => _lastSync = result);
      if (result.synced) {
        AppSnackBar.show(context, '¡Sincronizado! Te uniste al lobby de voz (${result.peers.length} jugadores).');
      } else {
        AppSnackBar.show(
          context,
          'Lobby listo. Se avisó a ${result.peers.length} candidato(s) para que capturen su draft.',
        );
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      AppSnackBar.show(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _ratePeer(VoicePeerCard peer, String sentiment) async {
    final roomId = _lastSync?.roomId ?? '';
    if (roomId.isEmpty) return;
    try {
      await VoiceService.instance.ratePeer(
        roomId: roomId,
        targetUserId: peer.userId,
        sentiment: sentiment,
        reason: sentiment == 'positive' ? 'great_comms' : 'toxic',
      );
      if (!mounted) return;
      AppSnackBar.show(
        context,
        sentiment == 'positive'
            ? 'Gracias por destacar a ${peer.wrNickname}'
            : 'Reporte registrado para ${peer.wrNickname}',
      );
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.show(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cardStyle = VoiceCardStyle.fromCode(_profile?.cardColor ?? 'blue');

    return Scaffold(
      backgroundColor: AppTheme.darkScaffold,
      appBar: AppBar(
        backgroundColor: AppTheme.darkScaffold,
        elevation: 0,
        title: Text(
          'CHAT DE VOZ • WILD RIFT',
          style: GoogleFonts.cinzel(
            color: AppTheme.hextechGold,
            fontWeight: FontWeight.w700,
            fontSize: 16,
            letterSpacing: 1.1,
          ),
        ),
        iconTheme: const IconThemeData(color: AppTheme.hextechGold),
      ),
      body: Container(
        decoration: const BoxDecoration(gradient: AppTheme.screenBackgroundGradient),
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechGold))
            : RefreshIndicator(
                color: AppTheme.hextechGold,
                onRefresh: _loadProfile,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_inCall) ...[
                      _buildActiveCallBanner(),
                      const SizedBox(height: 14),
                    ],
                    _buildReputationCard(cardStyle),
                    const SizedBox(height: 16),
                    _buildHowSyncWorksCard(),
                    const SizedBox(height: 16),
                    _buildIdentityForm(),
                    const SizedBox(height: 16),
                    _buildDraftSyncCard(),
                    if (_lastSync != null) ...[
                      const SizedBox(height: 16),
                      _buildSyncResultCard(_lastSync!),
                    ],
                    const SizedBox(height: 24),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildActiveCallBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.hextechEmerald.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.hextechEmerald, width: 1.3),
      ),
      child: Row(
        children: [
          const Icon(Icons.graphic_eq_rounded, color: AppTheme.hextechEmerald, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Llamada de Voz Activa',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                ),
                Text(
                  '$_callParticipants jugador(es) conectados • ${_isMuted ? "Silenciado" : "Micrófono activo"}',
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: _isMuted ? 'Activar micrófono' : 'Silenciar',
            onPressed: _toggleMute,
            icon: Icon(
              _isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
              color: _isMuted ? AppTheme.hextechAmber : Colors.white,
            ),
          ),
          IconButton(
            tooltip: 'Colgar llamada',
            onPressed: _hangUp,
            icon: const Icon(Icons.call_end_rounded, color: AppTheme.hextechCrimson),
          ),
        ],
      ),
    );
  }

  Widget _buildReputationCard(VoiceCardStyle style) {
    final rep = _profile?.reputation;
    final cleanPct = ((rep?.cleanRatio ?? 1.0) * 100).round();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: style.color.withValues(alpha: 0.75), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: style.color.withValues(alpha: 0.18),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: style.color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(style.icon, color: style.color, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      style.label,
                      style: GoogleFonts.inter(
                        color: style.color,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      style.description,
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: ((_profile?.voicePoints ?? 80).clamp(0, 100)) / 100.0,
              minHeight: 8,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(style.color),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _metricChip('Puntos', '${_profile?.voicePoints ?? 80}/100'),
              _metricChip('Limpias', '$cleanPct%'),
              _metricChip('Recuperación', '+2/día → 80'),
              _metricChip('Strikes IA', '${_profile?.voiceStrikes ?? 0}'),
            ],
          ),
          if (_profile?.isVoiceMuted == true) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.hextechCrimson.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Row(
                children: [
                  Icon(Icons.mic_off_rounded, color: AppTheme.hextechCrimson, size: 16),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tu chat de voz está silenciado temporalmente por moderación.',
                      style: TextStyle(color: AppTheme.hextechCrimson, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _metricChip(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(color: Colors.white54, fontSize: 10),
        ),
      ],
    );
  }

  Widget _buildHowSyncWorksCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.cardDark.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.hextechCyan.withValues(alpha: 0.3)),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sync_rounded, color: AppTheme.hextechCyan, size: 18),
              SizedBox(width: 8),
              Text(
                'Sincronización Mutua Anti-Colisiones (hasta 5 jugadores)',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ],
          ),
          SizedBox(height: 6),
          Text(
            '1. Al activar el botón grande del Inicio aparece también el botón flotante de Llamada.\n'
            '2. En el draft tocas el botón de llamada: leemos los nombres EXACTOS (mayúsculas, minúsculas, símbolos y números) + rol + campeón.\n'
            '3. Cuando tus aliados también capturan su draft (coincidencia ≥90%), aparece la tarjeta con color y campeón para elegir Rechazar o Conectar.',
            style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _buildIdentityForm() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Tu Identidad en Wild Rift',
            style: GoogleFonts.cinzel(
              color: AppTheme.hextechGold,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Respeta exactamente mayúsculas, minúsculas, números y símbolos tal como aparece en Wild Rift.',
            style: TextStyle(color: Colors.white60, fontSize: 11),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _nickController,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: AppTheme.hextechInputDecoration(
                    hintText: 'Nickname (ej. Sett o no Zed)',
                    prefixIcon: const Icon(Icons.person_outline, color: AppTheme.hextechGold, size: 18),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _tagController,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: AppTheme.hextechInputDecoration(
                    hintText: '#TAG (ej. LAN)',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _aliasController,
            style: const TextStyle(color: Colors.white, fontSize: 14),
            decoration: AppTheme.hextechInputDecoration(
              hintText: 'Alias único opcional (si quieres evitar nombres repetidos)',
              prefixIcon: const Icon(Icons.alternate_email, color: AppTheme.hextechCyan, size: 18),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: AppTheme.hextechGold,
            title: const Text(
              'Recibir avisos de voz en Draft',
              style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
            subtitle: const Text(
              'Muestra un aviso discreto arriba si un aliado en tu partida quiere hablar.',
              style: TextStyle(color: Colors.white54, fontSize: 11),
            ),
            value: _optIn,
            onChanged: (v) => setState(() => _optIn = v),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _saving ? null : _saveProfile,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechGold,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                    )
                  : const Icon(Icons.save_rounded, size: 18),
              label: const Text('Guardar Identidad de Voz', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDraftSyncCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Sincronización Rápida por Chat / Manual',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 4),
          const Text(
            'También puedes pegar aquí los nicknames del chat del lobby separados por coma:',
            style: TextStyle(color: Colors.white60, fontSize: 12),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _manualRosterController,
            maxLines: 2,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: AppTheme.hextechInputDecoration(
              hintText: 'xZPredatorZx, nachoconpapas, BD Never, Pseudo, Sett o no Zed',
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _syncing ? null : _syncManualRoster,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.hextechCyan,
                side: const BorderSide(color: AppTheme.hextechCyan),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: _syncing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.hextechCyan),
                    )
                  : const Icon(Icons.headset_mic_rounded, size: 18),
              label: const Text('Sincronizar Lobby de Voz'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncResultCard(VoiceDraftSyncResult res) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (res.synced ? AppTheme.hextechEmerald : AppTheme.hextechAmber).withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                res.synced ? Icons.check_circle_rounded : Icons.hourglass_top_rounded,
                color: res.synced ? AppTheme.hextechEmerald : AppTheme.hextechAmber,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  res.synced
                      ? 'Sala de Voz Sincronizada (${res.peers.length} jugadores)'
                      : 'Esperando captura de tus aliados (${res.peers.length} notificados)',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
            ],
          ),
          if (!res.livekitConfigured) ...[
            const SizedBox(height: 6),
            const Text(
              'Nota: falta configurar LIVEKIT_URL / API_KEY / API_SECRET en Railway para abrir el audio en vivo.',
              style: TextStyle(color: AppTheme.hextechAmber, fontSize: 11),
            ),
          ] else if (!_inCall) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _connectLiveAudio(res),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.hextechEmerald,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.call_rounded, size: 18),
                label: const Text('Conectar Audio en Vivo', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (res.peers.isEmpty)
            const Text(
              'Aún no hay aliados registrados con esos nicknames en Drafting.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            )
          else
            ...res.peers.map((peer) {
              final style = VoiceCardStyle.fromCode(peer.cardColor);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: style.color.withValues(alpha: 0.6)),
                ),
                child: Row(
                  children: [
                    Icon(style.icon, color: style.color, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            peer.wrTag.isNotEmpty ? '${peer.wrNickname}#${peer.wrTag}' : peer.wrNickname,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                          ),
                          Text(
                            '${peer.voicePoints}/100 pts • ${peer.champion.isNotEmpty ? peer.champion : "Sin campeón"}${peer.role.isNotEmpty ? " (${peer.role})" : ""}',
                            style: TextStyle(color: style.color, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    if (res.synced) ...[
                      IconButton(
                        tooltip: 'Buena comunicación',
                        icon: const Icon(Icons.thumb_up_alt_outlined, color: AppTheme.hextechEmerald, size: 18),
                        onPressed: () => _ratePeer(peer, 'positive'),
                      ),
                      IconButton(
                        tooltip: 'Reportar mal comportamiento',
                        icon: const Icon(Icons.thumb_down_alt_outlined, color: AppTheme.hextechCrimson, size: 18),
                        onPressed: () => _ratePeer(peer, 'negative'),
                      ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
