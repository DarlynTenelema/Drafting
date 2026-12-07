import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  // Laboratorio de pruebas Debug/Mock con captura real 1:1 (paso a paso)
  Uint8List? _mockCropBytes;
  String _mockCropInfo = '';
  bool _testingGeminiCrop = false;
  int _mockStep = 0; // 0: inicio, 1: recorte, 2: match 90% + notificaciones, 3: tarjetas aceptar/rechazar, 4: llamada activa
  final Map<String, String> _mockPeerDecisions = {}; // userId -> 'accepted' | 'rejected'
  bool _mockCallActive = false;
  bool _mockCallMuted = false;
  bool _mockHideCards = false;
  String _mockActiveSpeaker = '';
  List<VoicePeerCard> _mockPeers = const [];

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

  Future<Uint8List> _buildMockRosterCrop1to1() async {
    final raw = await rootBundle.load('assets/images/mock_draft_voice.jpg');
    final codec = await ui.instantiateImageCodec(raw.buffer.asUint8List());
    final frame = await codec.getNextFrame();
    final src = frame.image;

    final x0 = (src.width * 0.11).round();
    final x1 = (src.width * 0.31).round();
    final y0 = (src.height * 0.11).round();
    final y1 = (src.height * 0.81).round();
    final cropW = (x1 - x0).clamp(1, src.width);
    final cropH = (y1 - y0).clamp(1, src.height);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      src,
      Rect.fromLTWH(x0.toDouble(), y0.toDouble(), cropW.toDouble(), cropH.toDouble()),
      Rect.fromLTWH(0, 0, cropW.toDouble(), cropH.toDouble()),
      Paint(),
    );
    final cropped = await recorder.endRecording().toImage(cropW, cropH);
    final byteData = await cropped.toByteData(format: ui.ImageByteFormat.png);
    src.dispose();
    cropped.dispose();

    final pngBytes = byteData!.buffer.asUint8List();
    if (mounted) {
      setState(() {
        _mockCropBytes = pngBytes;
        _mockCropInfo = '${cropW}×${cropH}px PNG 1:1 (${(pngBytes.length / 1024).toStringAsFixed(1)} KB • 1 tile)';
      });
    }
    return pngBytes;
  }

  Future<void> _runGeminiCropTest() async {
    if (_testingGeminiCrop) return;
    setState(() => _testingGeminiCrop = true);
    try {
      final pngBytes = _mockCropBytes ?? await _buildMockRosterCrop1to1();
      final res = await VoiceService.instance.syncDraftCrop(
        base64Encode(pngBytes),
        imageMime: 'image/png',
      );
      if (!mounted) return;
      setState(() => _lastSync = res);
      final names = res.detectedPlayers.join(', ');
      AppSnackBar.show(
        context,
        names.isNotEmpty
            ? 'Gemini 2.5 Flash leyó: $names'
            : 'Recorte enviado (${res.peers.length} aliados)',
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      AppSnackBar.show(context, e.message, isError: true);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.show(context, 'Error en prueba de recorte: $e', isError: true);
    } finally {
      if (mounted) setState(() => _testingGeminiCrop = false);
    }
  }

  Future<void> _startMockStepByStep() async {
    await _buildMockRosterCrop1to1();
    if (!mounted) return;
    setState(() {
      _mockStep = 1;
      _mockCallActive = false;
      _mockCallMuted = false;
      _mockHideCards = false;
      _mockActiveSpeaker = '';
      _mockPeerDecisions.clear();
      _mockPeers = const [
        VoicePeerCard(
          userId: 'mock-1',
          wrNickname: 'XxtheyearxX',
          wrTag: 'LAN',
          cardColor: 'green',
          voicePoints: 92,
          champion: 'Lee Sin',
          role: 'Jungle',
          profilePic: '',
          isOnline: true,
        ),
        VoicePeerCard(
          userId: 'mock-2',
          wrNickname: 'MadnessTartaros',
          wrTag: 'LAN',
          cardColor: 'blue',
          voicePoints: 80,
          champion: 'Galio',
          role: 'Mid',
          profilePic: '',
          isOnline: true,
        ),
        VoicePeerCard(
          userId: 'mock-3',
          wrNickname: 'Adrianotwog',
          wrTag: 'LAN',
          cardColor: 'yellow',
          voicePoints: 54,
          champion: 'Senna',
          role: 'Support',
          profilePic: '',
          isOnline: true,
        ),
        VoicePeerCard(
          userId: 'mock-4',
          wrNickname: 'Paladyn',
          wrTag: 'LAN',
          cardColor: 'red',
          voicePoints: 15,
          champion: "Kai'Sa",
          role: 'Dragon',
          profilePic: '',
          isOnline: true,
        ),
      ];
    });
    AppSnackBar.show(context, 'Paso 1: Recorte 1:1 listo (sin pérdida de nitidez)');
  }

  void _advanceMockToMatchStep() {
    setState(() => _mockStep = 2);
    AppSnackBar.show(context, 'Paso 2: Notificaciones enviadas y coincidencia 100% (≥90%) verificada');
  }

  void _advanceMockToCardsStep() {
    setState(() => _mockStep = 3);
    AppSnackBar.show(context, 'Paso 3: Decide manualmente Aceptar o Rechazar cada tarjeta');
  }

  void _startMockCall() {
    final accepted = _mockPeers.where((p) => _mockPeerDecisions[p.userId] == 'accepted').toList();
    if (accepted.isEmpty) {
      AppSnackBar.show(context, 'Acepta al menos a 1 jugador para probar la llamada Mock.', isError: true);
      return;
    }
    setState(() {
      _mockStep = 4;
      _mockCallActive = true;
      _mockCallMuted = false;
      _mockHideCards = false;
      _mockActiveSpeaker = accepted.first.wrNickname;
    });
    AppSnackBar.show(context, 'Paso 4: Conectado en llamada Mock con ${accepted.length} aliado(s)');
  }

  void _hangUpMockCall() {
    setState(() {
      _mockCallActive = false;
      _mockHideCards = false;
      _mockActiveSpeaker = '';
      _mockStep = 3;
    });
    AppSnackBar.show(context, 'Llamada Mock finalizada');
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
                    if (kDebugMode || AppConfig.apiBaseUrl.contains('staging')) ...[
                      const SizedBox(height: 16),
                      _buildMockTestLabCard(),
                    ],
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
          if (res.detectedPlayers.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Detectados por Gemini 2.5 Flash: ${res.detectedPlayers.join(" • ")}',
              style: const TextStyle(color: AppTheme.hextechGold, fontSize: 11, fontWeight: FontWeight.w600),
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

  Widget _buildMockTestLabCard() {
    final acceptedPeers = _mockPeers.where((p) => _mockPeerDecisions[p.userId] == 'accepted').toList();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.science_rounded, color: AppTheme.hextechGold, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Simulador Paso a Paso (Mock + Recorte 1:1)',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Prueba cada paso del flujo completo en tu teléfono sin necesidad de 5 cuentas reales.',
            style: TextStyle(color: Colors.white70, fontSize: 11),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _startMockStepByStep,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.hextechGold,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    _mockStep == 0 ? 'Iniciar Prueba Mock' : 'Reiniciar Mock',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _testingGeminiCrop ? null : _runGeminiCropTest,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: AppTheme.primary),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: _testingGeminiCrop
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.cloud_upload_rounded, size: 16),
                  label: const Text('Probar API Real', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                ),
              ),
            ],
          ),

          // PASO 1: Recorte 1:1
          if (_mockStep >= 1 && _mockCropBytes != null) ...[
            const SizedBox(height: 12),
            const Text(
              'PASO 1 • Recorte 1:1 (x:11%..31%, y:11%..81%)',
              style: TextStyle(color: AppTheme.hextechGold, fontSize: 11, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(_mockCropBytes!, height: 180, fit: BoxFit.contain),
              ),
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(
                _mockCropInfo,
                style: const TextStyle(color: AppTheme.hextechEmerald, fontSize: 11),
              ),
            ),
            if (_mockStep == 1) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _advanceMockToMatchStep,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('Siguiente → Leer Nombres y Notificar (Paso 2)', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ],

          // PASO 2: Lectura + Notificación + Coincidencia >= 90%
          if (_mockStep >= 2) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.primary.withValues(alpha: 0.4)),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'PASO 2 • Nombres Exactos + Match 100% (≥90%)',
                    style: TextStyle(color: AppTheme.primary, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 4),
                  Text(
                    '• Detectados: XxtheyearxX, MadnessTartaros, Adrianotwog, Paladyn, Sett Zed y Zeris\n'
                    '• Notificación enviada a 4 jugadores encontrados en BD.\n'
                    '• Captura mutua verificada: 5/5 nombres exactos (ignora cambios de campeón/rol).',
                    style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.35),
                  ),
                ],
              ),
            ),
            if (_mockStep == 2) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _advanceMockToCardsStep,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('Siguiente → Ver Tarjetas por Conducta (Paso 3)', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ],

          // PASO 3: Tarjetas con colores y botones manuales Aceptar / Rechazar
          if (_mockStep >= 3 && !_mockHideCards) ...[
            const SizedBox(height: 12),
            const Text(
              'PASO 3 • Elige manualmente a quién Aceptar o Rechazar (sin baneos)',
              style: TextStyle(color: AppTheme.hextechGold, fontSize: 11, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            ..._mockPeers.map((peer) {
              final style = VoiceCardStyle.fromCode(peer.cardColor);
              final decision = _mockPeerDecisions[peer.userId];
              final isAccepted = decision == 'accepted';
              final isRejected = decision == 'rejected';
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: style.color.withValues(alpha: isRejected ? 0.04 : 0.10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isRejected ? Colors.white24 : style.color,
                    width: isAccepted ? 1.8 : 1.1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(style.icon, color: style.color, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${peer.wrNickname} (${peer.champion})',
                                style: TextStyle(
                                  color: isRejected ? Colors.white38 : Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  decoration: isRejected ? TextDecoration.lineThrough : null,
                                ),
                              ),
                              Text(
                                '${peer.voicePoints}/100 pts • ${style.label}',
                                style: TextStyle(color: style.color, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              setState(() {
                                _mockPeerDecisions[peer.userId] = 'rejected';
                                if (_mockActiveSpeaker == peer.wrNickname) {
                                  final rem = _mockPeers
                                      .where((p) => _mockPeerDecisions[p.userId] == 'accepted')
                                      .toList();
                                  _mockActiveSpeaker = rem.isNotEmpty ? rem.first.wrNickname : '';
                                }
                              });
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: isRejected ? Colors.white : AppTheme.hextechCrimson,
                              backgroundColor: isRejected ? AppTheme.hextechCrimson.withValues(alpha: 0.35) : null,
                              side: const BorderSide(color: AppTheme.hextechCrimson),
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.close_rounded, size: 15),
                            label: Text(isRejected ? 'Rechazado' : 'Rechazar', style: const TextStyle(fontSize: 11)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () {
                              setState(() => _mockPeerDecisions[peer.userId] = 'accepted');
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isAccepted ? AppTheme.hextechEmerald : AppTheme.primary,
                              foregroundColor: isAccepted ? Colors.black : Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.check_rounded, size: 15),
                            label: Text(
                              isAccepted ? 'Aceptado' : 'Aceptar',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
            if (!_mockCallActive) ...[
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _startMockCall,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.hextechEmerald,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.call_rounded, size: 18),
                  label: Text(
                    'Conectar Llamada Mock (${acceptedPeers.length} aceptados)',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ),
              ),
            ],
          ],

          // PASO 4: Llamada Mock Activa + Modo Ocultar Tarjetas (Badge de esquina)
          if (_mockStep == 4 && _mockCallActive) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.hextechEmerald.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.hextechEmerald, width: 1.4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.graphic_eq_rounded, color: AppTheme.hextechEmerald, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'PASO 4 • En llamada (${acceptedPeers.length} conectados)',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _mockHideCards = !_mockHideCards),
                        child: Text(
                          _mockHideCards ? 'Mostrar tarjetas' : 'Ocultar (X)',
                          style: const TextStyle(color: AppTheme.hextechGold, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTheme.hextechEmerald),
                    ),
                    child: Text(
                      '🎙️ Hablando ahora: ${_mockActiveSpeaker.isNotEmpty ? _mockActiveSpeaker : "Silencio"}',
                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (acceptedPeers.length > 1)
                        OutlinedButton(
                          onPressed: () {
                            final idx = acceptedPeers.indexWhere((p) => p.wrNickname == _mockActiveSpeaker);
                            final next = acceptedPeers[(idx + 1) % acceptedPeers.length];
                            setState(() => _mockActiveSpeaker = next.wrNickname);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white38),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          ),
                          child: const Text('Cambiar hablante', style: TextStyle(fontSize: 11)),
                        ),
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _mockCallMuted = !_mockCallMuted),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _mockCallMuted ? AppTheme.hextechAmber : Colors.white,
                          side: BorderSide(color: _mockCallMuted ? AppTheme.hextechAmber : Colors.white38),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        ),
                        icon: Icon(_mockCallMuted ? Icons.mic_off_rounded : Icons.mic_rounded, size: 14),
                        label: Text(_mockCallMuted ? 'Silenciado' : 'Silenciar Mic', style: const TextStyle(fontSize: 11)),
                      ),
                      ElevatedButton.icon(
                        onPressed: _hangUpMockCall,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.hextechCrimson,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        ),
                        icon: const Icon(Icons.call_end_rounded, size: 14),
                        label: const Text('Colgar', style: TextStyle(fontSize: 11)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
