import 'dart:async';
import '../shared/widgets/hextech_ui.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants/storage_keys.dart';
import '../core/services/api_client.dart';
import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../core/services/wr_icon_service.dart';
import '../features/coach/coach_champion_context.dart';
import '../shared/widgets/champion_avatar.dart';
import '../theme/app_theme.dart';
import '../shared/utils/app_snackbar.dart';
import 'coach_profile_screen.dart';

part '../features/coach/coach_models.dart';

class CoachChatScreen extends StatefulWidget {
  final String userName;
  final CoachChampionContext? initialChampionContext;

  const CoachChatScreen({
    super.key,
    this.userName = 'Invocador',
    this.initialChampionContext,
  });

  @override
  State<CoachChatScreen> createState() => CoachChatScreenState();
}

class CoachChatScreenState extends State<CoachChatScreen> {
  static const int _maxAttachments = 5;
  static const int _maxSavedConversations = 40;
  // Modo solo texto activo temporalmente: oculta botones de "Entrenar" y envío de fotos.
  final bool _enableMediaAndTraining = false;

  final GlobalKey<ScaffoldState> _chatScaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _inputCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final List<_CoachMessage> _messages = [];
  final List<_CoachConversation> _conversations = [];

  String? _activeConversationId;
  CoachChampionContext? _activeChampionContext;
  bool _historyLoaded = false;
  CoachChampionContext? _queuedChampionContext;

  Timer? _typewriterTimer;
  StreamSubscription<Map<dynamic, dynamic>>? _ttsEventSub;

  bool _isSending = false;
  bool _isParsingImages = false;
  String? _activeRequestId;

  String? _speakingMsgId;
  int _ttsSession = 0;
  bool _autoSpeak = false;

  final List<_AttachedScreenshot> _pendingAttachments = [];
  String? _lastAnalyzedScreenshotJson;
  String _playerProfileMemory = '';

  @override
  void initState() {
    super.initState();
    _queuedChampionContext = widget.initialChampionContext;
    WrIconService.instance.ensureLoaded();
    _loadSavedHistory();
    _loadPlayerProfileMemory();
    _loadVoicePrefs();
    _listenTtsEvents();
  }

  /// Abre una nueva conversación dedicada al campeón enviado desde el Libro de conocimientos,
  /// preservando todas las conversaciones previas en el menú lateral.
  Future<void> startChampionConversation(CoachChampionContext ctx) async {
    if (!_historyLoaded) {
      _queuedChampionContext = ctx;
      return;
    }
    await _createAndSelectChampionConversation(ctx);
  }

  Future<void> _loadVoicePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final auto = prefs.getBool(StorageKeys.coachAutoSpeakV1) ?? false;
      if (mounted) setState(() => _autoSpeak = auto);
    } catch (_) {}
  }

  Future<void> _toggleAutoSpeak() async {
    HapticFeedback.selectionClick();
    final next = !_autoSpeak;
    setState(() => _autoSpeak = next);
    if (!next && _speakingMsgId != null) {
      await _stopSpeaking();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(StorageKeys.coachAutoSpeakV1, next);
    } catch (_) {}
    if (!mounted) return;
    AppSnackBar.showCustom(
      context,
      duration: const Duration(seconds: 2),
      message: next
          ? _tr(
              'Voz automática activada: Aureon leerá sus respuestas 🔊',
              'Auto-read enabled: Aureon will read replies aloud 🔊',
              'Voz automática ativada: Aureon lerá as respostas 🔊',
              'Lecture auto activée : Aureon lira ses réponses 🔊',
            )
          : _tr(
              'Voz automática desactivada',
              'Auto-read disabled',
              'Voz automática desativada',
              'Lecture auto désactivée',
            ),
    );
  }

  void _listenTtsEvents() {
    _ttsEventSub = NativeService.onEvent.listen((event) {
      if (!mounted) return;
      final status = event['status']?.toString() ?? '';
      final uttId = event['utteranceId']?.toString() ?? '';
      if (!uttId.startsWith('aureon_tts_${_ttsSession}_')) return;

      if (status == 'GUIDE_TTS_DONE' || status == 'GUIDE_TTS_ERROR') {
        if (_speakingMsgId != null) {
          setState(() => _speakingMsgId = null);
        }
      }
    });
  }

  String _sanitizeForSpeech(String raw) {
    return raw
        .replaceAll(RegExp(r'^#{1,4}\s*', multiLine: true), '')
        .replaceAll('**', '')
        .replaceAll('*', '')
        .replaceAll('`', '')
        .replaceAll(RegExp(r'^\s*[-•]\s*', multiLine: true), '')
        .replaceAll(RegExp(r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]', unicode: true), '')
        .replaceAll(RegExp(r'\n{2,}'), '. ')
        .replaceAll('\n', '. ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  Future<void> _stopSpeaking() async {
    _ttsSession++;
    await NativeService.stopLocalSpeech();
    if (mounted && _speakingMsgId != null) {
      setState(() => _speakingMsgId = null);
    }
  }

  Future<void> _toggleSpeakMessage(_CoachMessage msg) async {
    HapticFeedback.selectionClick();
    if (_speakingMsgId == msg.id) {
      await _stopSpeaking();
      return;
    }
    await _speakTextForMessage(msg.id, msg.text);
  }

  Future<void> _speakTextForMessage(String msgId, String rawText) async {
    final clean = _sanitizeForSpeech(rawText);
    if (clean.isEmpty) return;

    _ttsSession++;
    final session = _ttsSession;
    if (mounted) {
      setState(() => _speakingMsgId = msgId);
    }

    final ok = await NativeService.speakLocalText(
      text: clean,
      language: _langCode,
      speechRate: 1.05,
      utteranceId: 'aureon_tts_${session}_$msgId',
    );
    if (!ok && mounted) {
      setState(() => _speakingMsgId = null);
      AppSnackBar.showError(
        context,
        _tr(
          'No se pudo iniciar la voz local en este dispositivo.',
          'Could not start local voice on this device.',
          'Não foi possível iniciar a voz local neste dispositivo.',
          'Impossible de démarrer la voix locale sur cet appareil.',
        ),
      );
    }
  }

  Future<void> _loadPlayerProfileMemory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mem = prefs.getString(CoachProfileScreen.prefsMemoryKey) ?? '';
      if (mounted) {
        setState(() => _playerProfileMemory = mem.trim());
      }
    } catch (_) {}
  }

  Future<void> _openProfileStatsScreen() async {
    HapticFeedback.selectionClick();
    await _stopSpeaking();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CoachProfileScreen()),
    );
    await _loadPlayerProfileMemory();
  }

  @override
  void dispose() {
    _ttsEventSub?.cancel();
    NativeService.stopLocalSpeech();
    _typewriterTimer?.cancel();
    _inputCtrl.dispose();
    _inputFocus.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  String get _langCode {
    final raw = LanguageService.instance.currentLanguage.toLowerCase();
    return raw.length >= 2 ? raw.substring(0, 2) : 'es';
  }

  String _tr(String es, String en, String pt, String fr) {
    switch (_langCode) {
      case 'en':
        return en;
      case 'pt':
        return pt;
      case 'fr':
        return fr;
      default:
        return es;
    }
  }

  String _buildAutoTitle(List<_CoachMessage> msgs, CoachChampionContext? champCtx) {
    if (champCtx != null && champCtx.championName.trim().isNotEmpty) {
      return champCtx.conversationTitle;
    }
    for (final m in msgs) {
      if (m.isUser && m.text.trim().isNotEmpty) {
        final clean = m.text.trim().replaceAll(RegExp(r'\s+'), ' ');
        return clean.length > 42 ? '${clean.substring(0, 42)}…' : clean;
      }
    }
    return _tr('Conversación con Aureon', 'Chat with Aureon', 'Conversa com Aureon', 'Discussion avec Aureon');
  }

  Future<void> _persistConversationsList() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      if (_conversations.length > _maxSavedConversations) {
        _conversations.removeRange(_maxSavedConversations, _conversations.length);
      }
      await prefs.setString(
        StorageKeys.coachConversationsV3,
        jsonEncode(_conversations.map((c) => c.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> _loadSavedHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawV3 = prefs.getString(StorageKeys.coachConversationsV3);
      final loaded = <_CoachConversation>[];

      if (rawV3 != null && rawV3.isNotEmpty) {
        final list = jsonDecode(rawV3);
        if (list is List) {
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              loaded.add(_CoachConversation.fromJson(item));
            }
          }
        }
      } else {
        // Migración automática desde el historial único v2 para no perder chats previos
        final legacyRaw = prefs.getString(StorageKeys.coachLegacyHistoryV2);
        if (legacyRaw != null && legacyRaw.isNotEmpty) {
          final legacyList = jsonDecode(legacyRaw);
          if (legacyList is List) {
            final legacyMsgs = <_CoachMessage>[];
            for (final item in legacyList) {
              if (item is Map<String, dynamic>) {
                legacyMsgs.add(_CoachMessage.fromJson(item));
              }
            }
            if (legacyMsgs.isNotEmpty) {
              final now = DateTime.now();
              loaded.add(_CoachConversation(
                id: 'migrated_${now.millisecondsSinceEpoch}',
                title: _buildAutoTitle(legacyMsgs, null),
                createdAt: now,
                updatedAt: now,
                messages: legacyMsgs,
              ));
            }
          }
        }
      }

      loaded.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

      if (!mounted) return;
      setState(() {
        _conversations
          ..clear()
          ..addAll(loaded);
        _historyLoaded = true;
      });

      if (loaded.isNotEmpty && (rawV3 == null || rawV3.isEmpty)) {
        await _persistConversationsList();
      }

      final pendingChamp = _queuedChampionContext;
      _queuedChampionContext = null;
      if (pendingChamp != null) {
        await _createAndSelectChampionConversation(pendingChamp);
      } else if (_conversations.isNotEmpty) {
        final latest = _conversations.first;
        setState(() {
          _activeConversationId = latest.id;
          _activeChampionContext = latest.championContext;
          _messages
            ..clear()
            ..addAll(latest.messages);
        });
        _scrollToBottom();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _historyLoaded = true);
      }
    }
  }

  Future<void> _saveHistory() async {
    final savable = _messages
        .where((m) => !m.isStreaming && m.text.trim().isNotEmpty)
        .toList();
    if (savable.isEmpty && _activeChampionContext == null) return;

    final now = DateTime.now();
    final convId = _activeConversationId ?? 'chat_${now.millisecondsSinceEpoch}';
    _activeConversationId = convId;

    final idx = _conversations.indexWhere((c) => c.id == convId);
    if (idx >= 0) {
      final existing = _conversations[idx];
      existing.messages
        ..clear()
        ..addAll(savable);
      existing.updatedAt = now;
      if (!existing.isChampionChat &&
          (existing.title.trim().isEmpty || existing.title == 'Conversación con Aureon')) {
        existing.title = _buildAutoTitle(savable, existing.championContext);
      }
    } else {
      _conversations.insert(
        0,
        _CoachConversation(
          id: convId,
          title: _buildAutoTitle(savable, _activeChampionContext),
          createdAt: now,
          updatedAt: now,
          messages: List<_CoachMessage>.from(savable),
          championContext: _activeChampionContext,
        ),
      );
    }

    if (mounted) {
      setState(() {});
    }
    await _persistConversationsList();
  }

  Future<void> _createAndSelectChampionConversation(CoachChampionContext ctx) async {
    HapticFeedback.lightImpact();
    _typewriterTimer?.cancel();
    await _stopSpeaking();
    await _saveHistory();

    final now = DateTime.now();
    final newConv = _CoachConversation(
      id: 'champ_${now.millisecondsSinceEpoch}',
      title: ctx.conversationTitle,
      createdAt: now,
      updatedAt: now,
      messages: [],
      championContext: ctx,
    );

    if (!mounted) return;
    setState(() {
      _isSending = false;
      _activeRequestId = null;
      _pendingAttachments.clear();
      _lastAnalyzedScreenshotJson = null;
      _conversations.insert(0, newConv);
      _activeConversationId = newConv.id;
      _activeChampionContext = ctx;
      _messages.clear();
    });
    await _persistConversationsList();
  }

  /// Abre una conversación nueva en blanco SIN borrar la conversación anterior
  /// (que queda guardada en el menú lateral).
  Future<void> _startNewConversation() async {
    HapticFeedback.lightImpact();
    _typewriterTimer?.cancel();
    await _stopSpeaking();
    await _saveHistory();
    if (!mounted) return;
    setState(() {
      _isSending = false;
      _activeRequestId = null;
      _activeConversationId = null;
      _activeChampionContext = null;
      _messages.clear();
      _pendingAttachments.clear();
      _lastAnalyzedScreenshotJson = null;
    });
  }

  Future<void> _selectConversation(_CoachConversation conv) async {
    HapticFeedback.selectionClick();
    _typewriterTimer?.cancel();
    await _stopSpeaking();
    if (_activeConversationId != conv.id) {
      await _saveHistory();
    }
    if (!mounted) return;
    setState(() {
      _isSending = false;
      _activeRequestId = null;
      _pendingAttachments.clear();
      _lastAnalyzedScreenshotJson = null;
      _activeConversationId = conv.id;
      _activeChampionContext = conv.championContext;
      _messages
        ..clear()
        ..addAll(conv.messages);
    });
    _scrollToBottom();
  }

  Future<void> _deleteConversation(_CoachConversation conv) async {
    HapticFeedback.lightImpact();
    final wasActive = _activeConversationId == conv.id;
    if (wasActive) {
      _typewriterTimer?.cancel();
      await _stopSpeaking();
    }
    if (!mounted) return;
    setState(() {
      _conversations.removeWhere((c) => c.id == conv.id);
      if (wasActive) {
        if (_conversations.isNotEmpty) {
          final next = _conversations.first;
          _activeConversationId = next.id;
          _activeChampionContext = next.championContext;
          _messages
            ..clear()
            ..addAll(next.messages);
        } else {
          _activeConversationId = null;
          _activeChampionContext = null;
          _messages.clear();
        }
      }
    });
    await _persistConversationsList();
  }

  void _animateSmoothReveal(String msgId, String fullText, {bool unlockSending = true}) {
    _typewriterTimer?.cancel();
    final clean = fullText.trim();
    if (clean.isEmpty) {
      if (mounted) {
        setState(() {
          final idx = _messages.lastIndexWhere((m) => !m.isUser && m.id == msgId);
          if (idx >= 0) _messages[idx].isStreaming = false;
          if (unlockSending) {
            _isSending = false;
            _activeRequestId = null;
          }
        });
      }
      return;
    }

    int cursor = 0;
    int tick = 0;
    // Ritmo fluido adaptado a respuestas largas de Aureon V3 (sin tirones ni demoras extra)
    final step = clean.length > 900 ? 8 : (clean.length > 420 ? 5 : (clean.length > 220 ? 3 : 2));

    _typewriterTimer = Timer.periodic(const Duration(milliseconds: 18), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      cursor = (cursor + step).clamp(0, clean.length);
      final done = cursor >= clean.length;
      final idx = _messages.lastIndexWhere((m) => !m.isUser && m.id == msgId);
      if (idx < 0) {
        timer.cancel();
        if (unlockSending) {
          setState(() {
            _isSending = false;
            _activeRequestId = null;
          });
        }
        return;
      }

      setState(() {
        _messages[idx].text = clean.substring(0, cursor);
        if (done) {
          _messages[idx].isStreaming = false;
          if (unlockSending) {
            _isSending = false;
            _activeRequestId = null;
          }
        }
      });

      tick++;
      if (done || tick % 4 == 0) {
        _scrollToBottom();
      }

      if (done) {
        timer.cancel();
        _saveHistory();
      }
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 160,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _showPhotoSourceSheet({String? prefillAfterPick}) async {
    if (_isParsingImages || _isSending) return;
    final remaining = _maxAttachments - _pendingAttachments.length;
    if (remaining <= 0) {
      AppSnackBar.showCustom(
        context,
        message: _tr(
          'Máximo $_maxAttachments imágenes por análisis.',
          'Maximum $_maxAttachments images per analysis.',
          'Máximo de $_maxAttachments imagens por análise.',
          'Maximum $_maxAttachments images par analyse.',
        ),
      );
      return;
    }

    HapticFeedback.selectionClick();
    final choice = await HextechModalSheet.show<String>(
      context: context,
      backgroundColor: AppTheme.cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                _tr(
                  'Subir capturas para Aureon (hasta $remaining más)',
                  'Upload screenshots for Aureon (up to $remaining more)',
                  'Enviar prints para o Aureon (até mais $remaining)',
                  'Envoyer des captures à Aureon (jusqu\'à $remaining)',
                ),
                style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                _tr(
                  'Puedes combinar hasta 5 pantallas: Objetos, Datos, Runas, Gráfica de Oro, Progreso o Campeones Masterizados.',
                  'Combine up to 5 screens: Items, Match Data, Runes, Gold Graph, Progress, or Mastered Champions.',
                  'Combine até 5 telas: Itens, Dados, Runas, Gráfico de Ouro, Progresso ou Campeões Masterizados.',
                  'Combine jusqu\'à 5 écrans : Objets, Stats, Runes, Graphique d\'or, Progrès ou Champions Maîtrisés.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const SizedBox(height: 16),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                tileColor: Colors.white.withValues(alpha: 0.05),
                leading: const Icon(Icons.collections_rounded, color: AppTheme.hextechCyan),
                title: Text(
                  _tr('Galería (1 a $remaining capturas)', 'Gallery (1 to $remaining screenshots)', 'Galeria (1 a $remaining prints)', 'Galerie (1 à $remaining captures)'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  _tr('Selecciona varias pantallas de tu partida a la vez', 'Pick multiple match screens at once', 'Selecione várias telas da partida de uma vez', 'Sélectionne plusieurs écrans en une fois'),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, 'gallery'),
              ),
              const SizedBox(height: 10),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                tileColor: Colors.white.withValues(alpha: 0.05),
                leading: const Icon(Icons.camera_alt_rounded, color: AppTheme.hextechPurple),
                title: Text(
                  _tr('Tomar foto con cámara', 'Take photo with camera', 'Tirar foto com a câmera', 'Prendre une photo'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                ),
                onTap: () => Navigator.pop(ctx, 'camera'),
              ),
            ],
          ),
        ),
      ),
    );

    if (choice == 'gallery') {
      await _pickMultipleFromGallery(remaining, prefillAfterPick: prefillAfterPick);
    } else if (choice == 'camera') {
      await _pickFromCamera(prefillAfterPick: prefillAfterPick);
    }
  }

  Future<void> _pickMultipleFromGallery(int maxToPick, {String? prefillAfterPick}) async {
    try {
      final List<XFile> picked = maxToPick > 1
          ? await _picker.pickMultiImage(imageQuality: 90, limit: maxToPick)
          : [
              if (await _picker.pickImage(source: ImageSource.gallery, imageQuality: 90) case final XFile f) f
            ];
      if (picked.isEmpty || !mounted) return;
      await _processPickedImages(picked.take(maxToPick).toList(), prefillAfterPick: prefillAfterPick);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(context, 'Error: $e');
    }
  }

  Future<void> _pickFromCamera({String? prefillAfterPick}) async {
    try {
      final XFile? photo = await _picker.pickImage(source: ImageSource.camera, imageQuality: 90);
      if (photo == null || !mounted) return;
      await _processPickedImages([photo], prefillAfterPick: prefillAfterPick);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(context, 'Error: $e');
    }
  }

  Future<void> _processPickedImages(List<XFile> files, {String? prefillAfterPick}) async {
    setState(() => _isParsingImages = true);
    final added = <_AttachedScreenshot>[];
    for (final file in files) {
      if (_pendingAttachments.length + added.length >= _maxAttachments) break;
      try {
        final parsed = await NativeService.parseCoachScreenshot(file.path);
        final alertsRaw = parsed['alerts'];
        final alerts = alertsRaw is List ? alertsRaw.map((e) => e.toString()).toList() : <String>[];
        added.add(_AttachedScreenshot(
          imagePath: file.path,
          screenLabel: parsed['screenLabel']?.toString() ?? 'Wild Rift',
          structuredJson: parsed['structuredJson']?.toString() ?? '{}',
          alerts: alerts,
        ));
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _pendingAttachments.addAll(added);
      _isParsingImages = false;
    });

    if (prefillAfterPick != null && prefillAfterPick.isNotEmpty && _inputCtrl.text.trim().isEmpty) {
      _inputCtrl.text = prefillAfterPick;
      _inputCtrl.selection = TextSelection.fromPosition(TextPosition(offset: _inputCtrl.text.length));
    }
    _inputFocus.requestFocus();
  }

  String? _buildCombinedScreenshotJson(List<_AttachedScreenshot> atts) {
    if (atts.isEmpty) return null;
    if (atts.length == 1) return atts.first.structuredJson;
    final parsedObjs = <dynamic>[];
    for (final a in atts) {
      try {
        parsedObjs.add(jsonDecode(a.structuredJson));
      } catch (_) {
        parsedObjs.add({'screen': a.screenLabel, 'raw': a.structuredJson});
      }
    }
    return jsonEncode({'screenshots': parsedObjs});
  }

  Future<void> _sendMessage([String? presetText]) async {
    if (_isSending || _isParsingImages) return;

    final rawText = (presetText ?? _inputCtrl.text).trim();
    final hasImages = _pendingAttachments.isNotEmpty;
    if (rawText.isEmpty && !hasImages) return;

    final userText = rawText.isNotEmpty
        ? rawText
        : _tr(
            'Analiza estas capturas de Wild Rift y dime qué hice bien y qué debo corregir.',
            'Analyze these Wild Rift screenshots and tell me what I did well and what to fix.',
            'Analise esses prints do Wild Rift e me diga o que fiz bem e o que devo corrigir.',
            'Analyse ces captures Wild Rift et dis-moi ce que j\'ai bien fait et quoi corriger.',
          );

    final attachedList = List<_AttachedScreenshot>.from(_pendingAttachments);
    final combinedJson = _buildCombinedScreenshotJson(attachedList) ?? _lastAnalyzedScreenshotJson;
    if (attachedList.isNotEmpty) {
      _lastAnalyzedScreenshotJson = combinedJson;
    }

    final allHistory = _messages
        .where((m) => m.text.trim().isNotEmpty && !m.isStreaming)
        .map((m) => {
              'role': m.isUser ? 'user' : 'assistant',
              'content': m.text,
            })
        .toList();
    final trimmedHistory =
        allHistory.length > 4 ? allHistory.sublist(allHistory.length - 4) : allHistory;

    final reqId = DateTime.now().millisecondsSinceEpoch.toString();

    HapticFeedback.lightImpact();
    await _stopSpeaking();
    if (!mounted) return;
    _inputCtrl.clear();

    setState(() {
      _isSending = true;
      _activeRequestId = reqId;
      _pendingAttachments.clear();

      _messages.add(_CoachMessage(
        id: 'u_$reqId',
        isUser: true,
        text: userText,
        attachments: attachedList,
      ));
      _messages.add(_CoachMessage(
        id: reqId,
        isUser: false,
        text: '',
        isStreaming: true,
      ));
    });
    _scrollToBottom();

    try {
      // Modo texto puro directo a Gemini 2.5 Flash (+ ficha de campeón si vino del Libro de conocimientos)
      final payload = <String, dynamic>{
        'message': userText,
        'history': trimmedHistory,
        'language': _langCode,
      };
      if (_activeChampionContext != null) {
        payload['champion_context'] = _activeChampionContext!.toPromptContext();
      }
      final res = await ApiClient.post(
        '/api/v1/coach/chat',
        authenticated: true,
        body: payload,
      );
      if (!mounted || _activeRequestId != reqId) return;

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final finalText = data['text']?.toString() ?? '';
        _animateSmoothReveal(reqId, finalText, unlockSending: true);
        if (_autoSpeak && finalText.trim().isNotEmpty) {
          _speakTextForMessage(reqId, finalText);
        }
      } else if (res.statusCode == 429) {
        String limitMsg = _tr(
          'Has alcanzado tu límite mensual de mensajes con Aureon. Se renovará el próximo mes.',
          'You have reached your monthly message limit with Aureon. It resets next month.',
          'Você atingiu seu limite mensal de mensagens com o Aureon. Ele será renovado no próximo mês.',
          'Tu as atteint ta limite mensuelle de messages avec Aureon. Elle se renouvelle le mois prochain.',
        );
        try {
          final errJson = jsonDecode(res.body);
          if (errJson is Map && errJson['message'] != null) {
            limitMsg = errJson['message'].toString();
          }
        } catch (_) {}
        final idx = _messages.lastIndexWhere((m) => !m.isUser && m.id == reqId);
        setState(() {
          if (idx >= 0) _messages.removeAt(idx);
          _isSending = false;
          _activeRequestId = null;
        });
        AppSnackBar.showError(context, limitMsg);
      } else {
        final bodyPreview = res.body.trim();
        final detail = bodyPreview.length > 140 ? '${bodyPreview.substring(0, 140)}...' : bodyPreview;
        throw Exception('HTTP ${res.statusCode}${detail.isNotEmpty ? ': $detail' : ''}');
      }
    } catch (e) {
      if (!mounted) return;
      final idx = _messages.lastIndexWhere((m) => !m.isUser && m.id == reqId);
      setState(() {
        if (idx >= 0) {
          _messages.removeAt(idx);
        }
        _isSending = false;
        _activeRequestId = null;
      });
      AppSnackBar.showError(
        context,
        _tr(
          'No se pudo conectar con Aureon ($e). Revisa tu conexión e inténtalo de nuevo.',
          'Could not reach Aureon ($e). Check your connection and try again.',
          'Não foi possível conectar ao Aureon ($e). Verifique sua conexão e tente novamente.',
          'Impossible de joindre Aureon ($e). Vérifie ta connexion et réessaie.',
        ),
      );
    }
  }

  void _showAureonGuideInChat() {
    HapticFeedback.lightImpact();
    final nowId = DateTime.now().millisecondsSinceEpoch.toString();
    final question = _tr(
      'Aprende a usar "Aureon"',
      'Learn how to use "Aureon"',
      'Aprenda a usar o "Aureon"',
      'Apprendre à utiliser "Aureon"',
    );
    final answer = _tr(
      '¡Hola! Así puedes aprovechar a Aureon al máximo:\n\n'
      '1. Pregúntame sobre cualquier campeón, matchup, build o runas de Wild Rift.\n'
      '2. Cuéntame qué rol juegas o en qué rango estás para darte consejos más concretos.\n'
      '3. Pídeme ayuda sobre macro, control de oleadas, rotaciones a objetivos o cómo evitar rachas de derrotas.\n\n'
      'Tip: cuanto más específica sea tu pregunta (por ejemplo: "¿Cómo jugar Darius contra Teemo en Barón?"), mejor será el consejo.',
      'Hi! Here is how to get the most out of Aureon:\n\n'
      '1. Ask me about any Wild Rift champion, matchup, build, or runes.\n'
      '2. Share your role or current rank for more tailored advice.\n'
      '3. Ask about macro, wave control, objective rotations, or breaking losing streaks.\n\n'
      'Tip: the more specific your question (e.g. "How do I play Darius vs Teemo in Baron lane?"), the better the advice.',
      'Oi! Veja como aproveitar o Aureon ao máximo:\n\n'
      '1. Pergunte sobre qualquer campeão, matchup, build ou runas do Wild Rift.\n'
      '2. Diga qual rota você joga ou seu elo atual para dicas mais precisas.\n'
      '3. Peça ajuda sobre macro, controle de rotas, objetivos ou como sair de sequências de derrotas.\n\n'
      'Dica: quanto mais específica for sua pergunta, melhor será o conselho.',
      'Salut ! Voici comment profiter au maximum d\'Aureon :\n\n'
      '1. Pose-moi des questions sur n\'importe quel champion, matchup, build ou runes Wild Rift.\n'
      '2. Indique ton rôle ou ton rang actuel pour des conseils plus précis.\n'
      '3. Demande de l\'aide sur la macro, la gestion de vagues, les objectifs ou pour casser une série de défaites.\n\n'
      'Astuce : plus ta question est précise, meilleur sera le conseil.',
    );

    setState(() {
      _messages.add(_CoachMessage(id: 'u_$nowId', isUser: true, text: question));
      _messages.add(_CoachMessage(id: 'a_$nowId', isUser: false, text: '', isStreaming: true));
    });
    _scrollToBottom();
    _animateSmoothReveal('a_$nowId', answer, unlockSending: false);
  }

  List<_TemplateItem> _buildTemplates() => [
        _TemplateItem(
          emoji: '✨',
          title: _tr(
            'Aprende a usar "Aureon"',
            'Learn how to use "Aureon"',
            'Aprenda a usar o "Aureon"',
            'Apprendre à utiliser "Aureon"',
          ),
          subtitle: _tr(
            'Descubre qué puedes preguntarme sobre campeones, builds, runas y macro en Wild Rift',
            'See what you can ask me about Wild Rift champions, builds, runes, and macro',
            'Veja o que você pode me perguntar sobre campeões, builds, runas e macro no Wild Rift',
            'Découvre ce que tu peux me demander sur les champions, builds, runes et la macro',
          ),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: LanguageService.instance.languageNotifier,
      builder: (context, _, _) {
        return Scaffold(
          key: _chatScaffoldKey,
          backgroundColor: AppTheme.darkScaffold,
          drawer: _buildConversationsDrawer(),
          body: Container(
            decoration: const BoxDecoration(gradient: AppTheme.screenBackgroundGradient),
            child: SafeArea(
              child: Column(
                children: [
                  _buildHeader(),
                  if (_activeChampionContext != null && _messages.isNotEmpty)
                    _buildCompactChampionBanner(_activeChampionContext!),
                  Expanded(
                    child: _messages.isEmpty
                        ? (_activeChampionContext != null
                            ? _buildChampionWelcomeState(_activeChampionContext!)
                            : _buildWelcomeState())
                        : _buildMessageList(),
                  ),
                  if (_pendingAttachments.isNotEmpty || _isParsingImages)
                    _buildPendingAttachmentsStrip(),
                  _buildInputBar(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _formatConvDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return _tr('Ahora', 'Now', 'Agora', 'À l\'instant');
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24 && dt.day == now.day) {
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}';
  }

  Widget _buildConversationsDrawer() {
    final dividerColor = Colors.white.withValues(alpha: 0.08);
    return Drawer(
      backgroundColor: AppTheme.deepDarkBg,
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.deepDarkBg,
          border: Border(
            right: BorderSide(
              color: AppTheme.hextechCyan.withValues(alpha: 0.22),
              width: 1.0,
            ),
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Header del menú lateral de conversaciones
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AppTheme.hextechPurple, AppTheme.hextechCyan],
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.auto_awesome, color: Colors.white, size: 17),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _tr('Conversaciones', 'Conversations', 'Conversas', 'Discussions'),
                            style: AppTypography.display(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '${_conversations.length} ${_tr('guardadas', 'saved', 'salvas', 'enregistrées')}',
                            style: const TextStyle(color: Colors.white54, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: _tr('Cerrar', 'Close', 'Fechar', 'Fermer'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 20),
                    ),
                  ],
                ),
              ),

              // Botón Nueva conversación
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _isSending
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            _startNewConversation();
                          },
                    icon: const Icon(Icons.add_comment_rounded, size: 18),
                    label: Text(
                      _tr('Nueva conversación', 'New conversation', 'Nova conversa', 'Nouvelle discussion'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.hextechCyan.withValues(alpha: 0.16),
                      foregroundColor: AppTheme.hextechCyan,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: AppTheme.hextechCyan.withValues(alpha: 0.45)),
                      ),
                    ),
                  ),
                ),
              ),

              Divider(color: dividerColor, height: 1),

              // Lista de conversaciones guardadas
              Expanded(
                child: _conversations.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.forum_outlined,
                                color: Colors.white.withValues(alpha: 0.22),
                                size: 40,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _tr(
                                  'Tus conversaciones con Aureon se guardarán aquí automáticamente.',
                                  'Your Aureon conversations will be saved here automatically.',
                                  'Suas conversas com o Aureon serão salvas aqui automaticamente.',
                                  'Tes discussions avec Aureon seront sauvegardées ici automatiquement.',
                                ),
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white54, fontSize: 12.5, height: 1.4),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        itemCount: _conversations.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (ctx, idx) {
                          final conv = _conversations[idx];
                          final isSelected = conv.id == _activeConversationId;
                          return InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: _isSending
                                ? null
                                : () {
                                    Navigator.of(context).pop();
                                    _selectConversation(conv);
                                  },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AppTheme.hextechCyan.withValues(alpha: 0.13)
                                    : Colors.white.withValues(alpha: 0.03),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSelected
                                      ? AppTheme.hextechCyan.withValues(alpha: 0.55)
                                      : Colors.white.withValues(alpha: 0.06),
                                ),
                              ),
                              child: Row(
                                children: [
                                  if (conv.isChampionChat)
                                    ChampionAvatar(
                                      championName: conv.championContext!.championName,
                                      size: 36,
                                      borderColor: AppTheme.hextechGold,
                                      borderWidth: 1.5,
                                    )
                                  else
                                    Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: AppTheme.hextechPurple.withValues(alpha: 0.2),
                                        border: Border.all(
                                          color: AppTheme.hextechPurple.withValues(alpha: 0.5),
                                        ),
                                      ),
                                      child: const Icon(
                                        Icons.auto_awesome,
                                        color: AppTheme.hextechCyan,
                                        size: 16,
                                      ),
                                    ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                conv.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 13,
                                                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              _formatConvDate(conv.updatedAt),
                                              style: const TextStyle(color: Colors.white38, fontSize: 10),
                                            ),
                                          ],
                                        ),
                                        if (conv.previewText.isNotEmpty) ...[
                                          const SizedBox(height: 3),
                                          Text(
                                            conv.previewText,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(color: Colors.white54, fontSize: 11.2),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                                    tooltip: _tr('Eliminar', 'Delete', 'Excluir', 'Supprimer'),
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      color: Colors.white38,
                                      size: 18,
                                    ),
                                    onPressed: () async {
                                      final confirm = await HextechDialog.confirm(
                                        context: context,
                                        title: _tr('Eliminar conversación', 'Delete conversation', 'Excluir conversa', 'Supprimer la discussion'),
                                        message: _tr(
                                          '¿Deseas eliminar "${conv.title}" del historial?',
                                          'Delete "${conv.title}" from history?',
                                          'Deseja excluir "${conv.title}" do histórico?',
                                          'Supprimer "${conv.title}" de l\'historique ?',
                                        ),
                                        cancelLabel: _tr('Cancelar', 'Cancel', 'Cancelar', 'Annuler'),
                                        confirmLabel: _tr('Eliminar', 'Delete', 'Excluir', 'Supprimer'),
                                        confirmColor: AppTheme.hextechCrimson,
                                      );
                                      if (confirm) {
                                        await _deleteConversation(conv);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final champCtx = _activeChampionContext;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: AppTheme.darkScaffold.withValues(alpha: 0.72),
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        children: [
          Tooltip(
            message: _tr('Historial de conversaciones', 'Conversation history', 'Histórico de conversas', 'Historique des discussions'),
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                _chatScaffoldKey.currentState?.openDrawer();
              },
              borderRadius: BorderRadius.circular(11),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [AppTheme.hextechPurple, AppTheme.hextechCyan],
                      ),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(Icons.auto_awesome, color: Colors.white, size: 18),
                  ),
                  Positioned(
                    right: -3,
                    bottom: -3,
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: AppTheme.darkScaffold,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppTheme.hextechCyan.withValues(alpha: 0.75),
                          width: 1,
                        ),
                      ),
                      child: const Icon(Icons.menu_rounded, color: AppTheme.hextechCyan, size: 9),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  champCtx != null ? 'Aureon · ${champCtx.championName}' : 'Aureon',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                  ),
                ),
                Row(
                  children: [
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: champCtx != null ? AppTheme.hextechGold : AppTheme.hextechEmerald,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        champCtx != null
                            ? '${champCtx.roleDisplay} • ${champCtx.buildLabel}'
                            : _tr(
                                'Gemini 2.5 Flash • Coach IA',
                                'Gemini 2.5 Flash • AI Coach',
                                'Gemini 2.5 Flash • Coach IA',
                                'Gemini 2.5 Flash • Coach IA',
                              ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: champCtx != null ? AppTheme.hextechGold : Colors.white54,
                          fontSize: 11,
                          fontWeight: champCtx != null ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_enableMediaAndTraining) ...[
            InkWell(
              onTap: _isSending ? null : _openProfileStatsScreen,
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _playerProfileMemory.isNotEmpty
                            ? AppTheme.hextechEmerald.withValues(alpha: 0.2)
                            : AppTheme.hextechGold.withValues(alpha: 0.18),
                        border: Border.all(
                          color: _playerProfileMemory.isNotEmpty
                              ? AppTheme.hextechEmerald
                              : AppTheme.hextechGold,
                          width: 1.5,
                        ),
                      ),
                      child: Icon(
                        Icons.add_rounded,
                        size: 20,
                        color: _playerProfileMemory.isNotEmpty
                            ? AppTheme.hextechEmerald
                            : AppTheme.hextechGold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Entrenar',
                      style: TextStyle(
                        color: _playerProfileMemory.isNotEmpty
                            ? AppTheme.hextechEmerald
                            : AppTheme.hextechGold,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
          IconButton(
            tooltip: _autoSpeak
                ? _tr('Desactivar voz automática', 'Disable auto-read', 'Desativar voz automática', 'Désactiver la lecture auto')
                : _tr('Activar voz automática', 'Enable auto-read', 'Ativar voz automática', 'Activer la lecture auto'),
            icon: Icon(
              _autoSpeak ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              color: _autoSpeak ? AppTheme.hextechCyan : Colors.white54,
              size: 21,
            ),
            onPressed: _toggleAutoSpeak,
          ),
          if (_messages.isNotEmpty || _activeChampionContext != null)
            IconButton(
              tooltip: _tr('Nueva conversación', 'New chat', 'Nova conversa', 'Nouvelle discussion'),
              icon: const Icon(Icons.edit_square, color: Colors.white70, size: 20),
              onPressed: _isSending ? null : _startNewConversation,
            ),
        ],
      ),
    );
  }

  /// Banner compacto visible cuando ya hay mensajes en una conversación dedicada a un campeón.
  Widget _buildCompactChampionBanner(CoachChampionContext ctx) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.cardDark.withValues(alpha: 0.9),
        border: Border(
          bottom: BorderSide(color: AppTheme.hextechGold.withValues(alpha: 0.28)),
        ),
      ),
      child: Row(
        children: [
          ChampionAvatar(
            championName: ctx.championName,
            size: 30,
            borderColor: AppTheme.hextechGold,
            borderWidth: 1.4,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${ctx.championName} · ${ctx.roleDisplay} (${ctx.buildLabel})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  ctx.items.take(4).join(' → '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.hextechGold.withValues(alpha: 0.88),
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: AppTheme.hextechGold.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.4)),
            ),
            child: Text(
              _tr('Libro', 'Book', 'Livro', 'Livre'),
              style: const TextStyle(
                color: AppTheme.hextechGold,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Pantalla inicial de una conversación dedicada a un campeón enviado desde el Libro de conocimientos.
  Widget _buildChampionWelcomeState(CoachChampionContext ctx) {
    final quickQuestions = [
      _tr(
        '¿Cómo jugar la fase de líneas y combos con ${ctx.championName}?',
        'How should I play laning phase and combos with ${ctx.championName}?',
        'Como jogar a fase de rotas e combos com ${ctx.championName}?',
        'Comment jouer la phase de lane et les combos avec ${ctx.championName} ?',
      ),
      _tr(
        '¿Cuándo debo cambiar los objetos o runas de esta build?',
        'When should I swap items or runes in this build?',
        'Quando devo trocar os itens ou runas desta build?',
        'Quand dois-je adapter les objets ou les runes de ce build ?',
      ),
      _tr(
        '¿Cómo enfrentar los matchups difíciles de ${ctx.championName} en ${ctx.roleDisplay}?',
        'How do I handle tough matchups for ${ctx.championName} in ${ctx.roleDisplay}?',
        'Como lidar com matchups difíceis de ${ctx.championName} em ${ctx.roleDisplay}?',
        'Comment gérer les matchups difficiles de ${ctx.championName} en ${ctx.roleDisplay} ?',
      ),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Ficha del campeón cargada desde el Libro de conocimientos
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.cardDark.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppTheme.hextechGold.withValues(alpha: 0.45),
                width: 1.3,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ChampionAvatar(
                      championName: ctx.championName,
                      size: 54,
                      borderColor: AppTheme.hextechGold,
                      borderWidth: 2,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ctx.championName,
                            style: AppTypography.display(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${ctx.roleDisplay} · ${ctx.buildLabel}',
                            style: const TextStyle(
                              color: AppTheme.hextechCyan,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (ctx.damageType.isNotEmpty)
                            Text(
                              ctx.damageType,
                              style: const TextStyle(color: Colors.white54, fontSize: 11),
                            ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.hextechGold.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        _tr('Contexto activo', 'Context ready', 'Contexto ativo', 'Contexte actif'),
                        style: const TextStyle(
                          color: AppTheme.hextechGold,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Runas
                if (ctx.runes.trim().isNotEmpty) ...[
                  Text(
                    _tr('RUNAS', 'RUNES', 'RUNAS', 'RUNES'),
                    style: const TextStyle(
                      color: AppTheme.hextechGold,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: WrIconService.parseRuneNames(ctx.runes).map((r) {
                      final p = WrIconService.instance.runeAssetPath(r);
                      return Tooltip(
                        message: r,
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF1B2434),
                            border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.7)),
                          ),
                          child: ClipOval(
                            child: WrIconService.buildIconWidget(
                              p,
                              fallback: const Icon(Icons.auto_awesome, color: AppTheme.hextechGold, size: 14),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                ],
                // Objetos Core
                if (ctx.items.isNotEmpty) ...[
                  Text(
                    _tr('OBJETOS CORE', 'CORE ITEMS', 'ITENS CORE', 'OBJETS CORE'),
                    style: const TextStyle(
                      color: AppTheme.hextechCyan,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: ctx.items.map((item) {
                      final p = WrIconService.instance.itemAssetPath(item);
                      return Tooltip(
                        message: item,
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1B2434),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTheme.hextechCyan.withValues(alpha: 0.55)),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(7),
                            child: WrIconService.buildIconWidget(
                              p,
                              fallback: const Icon(Icons.shield_outlined, color: AppTheme.hextechCyan, size: 15),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
                if (ctx.antiHealItem.isNotEmpty || ctx.antiShieldItem.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '🩸 ${ctx.antiHealItem}  ·  🔰 ${ctx.antiShieldItem}',
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 14),

          Text(
            _tr(
              'Ya tengo cargadas las runas, objetos y matchups de ${ctx.championName}. ¿Qué te gustaría saber o practicar con este campeón?',
              'I have ${ctx.championName}\'s runes, items, and matchups loaded. What would you like to ask about this champion?',
              'Já carreguei as runas, itens e matchups de ${ctx.championName}. O que você quer saber sobre este campeão?',
              'J\'ai chargé les runes, objets et matchups de ${ctx.championName}. Que veux-tu savoir sur ce champion ?',
            ),
            style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.45),
          ),

          const SizedBox(height: 14),

          ...quickQuestions.map((q) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: _isSending ? null : () => _sendMessage(q),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.045),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: AppTheme.hextechCyan.withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.auto_awesome, color: AppTheme.hextechCyan, size: 15),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          q,
                          style: const TextStyle(color: Colors.white, fontSize: 12.8, fontWeight: FontWeight.w500),
                        ),
                      ),
                      const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white30, size: 12),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildWelcomeState() {
    final templates = _buildTemplates();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 16),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [
                  AppTheme.hextechPurple.withValues(alpha: 0.38),
                  AppTheme.hextechCyan.withValues(alpha: 0.2),
                ],
              ),
              border: Border.all(color: AppTheme.hextechPurple.withValues(alpha: 0.6), width: 1.4),
            ),
            child: const Icon(Icons.auto_awesome, color: Colors.white, size: 32),
          ),
          const SizedBox(height: 14),
          Text(
            _tr(
              '¡Hola, ${widget.userName}! Soy Aureon',
              'Hey ${widget.userName}! I\'m Aureon',
              'Oi, ${widget.userName}! Eu sou o Aureon',
              'Salut ${widget.userName} ! Je suis Aureon',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            _tr(
              'Tu Coach de Wild Rift. Pregúntame sobre campeones, matchups, builds, runas o macro para mejorar tus partidas 💙',
              'Your Wild Rift Coach. Ask me about champions, matchups, builds, runes, or macro to level up your games 💙',
              'Seu Coach de Wild Rift. Pergunte sobre campeões, matchups, builds, runas ou macro para evoluir nas partidas 💙',
              'Ton Coach Wild Rift. Pose-moi des questions sur les champions, matchups, builds, runes ou la macro 💙',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white60, fontSize: 13.2, height: 1.45),
          ),
          const SizedBox(height: 20),
          ...templates.map((t) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _showAureonGuideInChat,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  child: Row(
                    children: [
                      Text(t.emoji, style: const TextStyle(fontSize: 19)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.title,
                              style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              t.subtitle,
                              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white30, size: 13),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildMessageList() {
    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      itemCount: _messages.length,
      itemBuilder: (context, index) {
        final msg = _messages[index];
        return msg.isUser ? _buildUserTurn(msg) : _buildAureonFreeFlowTurn(msg);
      },
    );
  }

  /// Mensaje del usuario: burbuja compacta alineada a la derecha (estilo IA moderna).
  Widget _buildUserTurn(_CoachMessage msg) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(bottom: 18),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF1A2234),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (msg.attachments.isNotEmpty) ...[
              SizedBox(
                height: 92,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  shrinkWrap: true,
                  itemCount: msg.attachments.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final att = msg.attachments[i];
                    return Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(att.imagePath),
                            width: 110,
                            height: 92,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          left: 4,
                          right: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              att.screenLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: AppTheme.hextechCyan, fontSize: 9.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
            Text(
              msg.text,
              style: const TextStyle(color: Colors.white, fontSize: 14.5, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }

  /// Respuesta de Aureon: estilo libre a ancho completo, SIN burbuja (como Gemini / ChatGPT).
  Widget _buildAureonFreeFlowTurn(_CoachMessage msg) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24, left: 2, right: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, color: AppTheme.hextechCyan, size: 15),
              const SizedBox(width: 6),
              const Text(
                'Aureon',
                style: TextStyle(
                  color: AppTheme.hextechCyan,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (msg.text.isEmpty && msg.isStreaming)
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.hextechCyan),
                ),
                const SizedBox(width: 10),
                Text(
                  _tr('Aureon está pensando...', 'Aureon is thinking...', 'Aureon está pensando...', 'Aureon réfléchit...'),
                  style: const TextStyle(color: Colors.white54, fontSize: 13.5),
                ),
              ],
            )
          else ...[
            _buildFreeFlowMarkdown(msg.text),
            if (!msg.isStreaming && msg.text.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _toggleSpeakMessage(msg),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: _speakingMsgId == msg.id
                            ? AppTheme.hextechCyan.withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: _speakingMsgId == msg.id
                              ? AppTheme.hextechCyan.withValues(alpha: 0.6)
                              : Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _speakingMsgId == msg.id
                                ? Icons.stop_circle_rounded
                                : Icons.volume_up_rounded,
                            color: _speakingMsgId == msg.id
                                ? AppTheme.hextechCyan
                                : Colors.white60,
                            size: 16,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _speakingMsgId == msg.id
                                ? _tr('Detener', 'Stop', 'Parar', 'Arrêter')
                                : _tr('Escuchar', 'Listen', 'Ouvir', 'Écouter'),
                            style: TextStyle(
                              color: _speakingMsgId == msg.id
                                  ? AppTheme.hextechCyan
                                  : Colors.white60,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: msg.text));
                      HapticFeedback.selectionClick();
                      AppSnackBar.showCustom(
                        context,
                        duration: const Duration(seconds: 1),
                        message: _tr('Copiado', 'Copied', 'Copiado', 'Copié'),
                      );
                    },
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Icon(Icons.copy_rounded, color: Colors.white38, size: 16),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// Renderiza texto libre con encabezados, viñetas, **negritas** y *cursivas*.
  Widget _buildFreeFlowMarkdown(String text) {
    final lines = text.split('\n');
    final widgets = <Widget>[];
    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      if (line.trim().isEmpty) {
        widgets.add(const SizedBox(height: 8));
        continue;
      }
      if (line.startsWith('#### ') || line.startsWith('### ') || line.startsWith('## ')) {
        final heading = line.replaceFirst(RegExp(r'^#{2,4}\s+'), '').replaceAll('*', '');
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Text(
            heading,
            style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700, height: 1.35),
          ),
        ));
      } else if (line.trimLeft().startsWith('- ') ||
          line.trimLeft().startsWith('* ') ||
          line.trimLeft().startsWith('• ')) {
        final bulletBody = line.trimLeft().substring(2);
        widgets.add(Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '• ',
                style: TextStyle(color: AppTheme.hextechCyan, fontSize: 15, fontWeight: FontWeight.w800, height: 1.55),
              ),
              Expanded(child: _buildInlineSpans(bulletBody)),
            ],
          ),
        ));
      } else {
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: _buildInlineSpans(line),
        ));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: widgets);
  }

  Widget _buildInlineSpans(String line) {
    final spans = <TextSpan>[];
    final regex = RegExp(r'\*\*(.+?)\*\*|\*([^\*\n]+?)\*');
    int lastEnd = 0;
    for (final m in regex.allMatches(line)) {
      if (m.start > lastEnd) {
        final plain = line.substring(lastEnd, m.start).replaceAll('*', '');
        if (plain.isNotEmpty) spans.add(TextSpan(text: plain));
      }
      if (m.group(1) != null) {
        spans.add(TextSpan(
          text: m.group(1)!.replaceAll('*', ''),
          style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white),
        ));
      } else if (m.group(2) != null) {
        spans.add(TextSpan(
          text: m.group(2)!.replaceAll('*', ''),
          style: const TextStyle(fontStyle: FontStyle.italic, color: Color(0xFFCBD5E1)),
        ));
      }
      lastEnd = m.end;
    }
    if (lastEnd < line.length) {
      final tail = line.substring(lastEnd).replaceAll('*', '');
      if (tail.isNotEmpty) spans.add(TextSpan(text: tail));
    }
    return RichText(
      text: TextSpan(
        style: const TextStyle(color: Color(0xFFE6ECF5), fontSize: 15, height: 1.55),
        children: spans,
      ),
    );
  }

  Widget _buildPendingAttachmentsStrip() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppTheme.cardDark.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.hextechCyan.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _isParsingImages
                    ? _tr('Leyendo capturas offline...', 'Reading screenshots offline...', 'Lendo prints offline...', 'Lecture des captures...')
                    : _tr(
                        '${_pendingAttachments.length}/$_maxAttachments capturas listas',
                        '${_pendingAttachments.length}/$_maxAttachments screenshots ready',
                        '${_pendingAttachments.length}/$_maxAttachments prints prontos',
                        '${_pendingAttachments.length}/$_maxAttachments captures prêtes',
                      ),
                style: const TextStyle(color: AppTheme.hextechCyan, fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (_pendingAttachments.length < _maxAttachments && !_isParsingImages)
                InkWell(
                  onTap: () => _showPhotoSourceSheet(),
                  child: Text(
                    _tr('+ Añadir más', '+ Add more', '+ Adicionar', '+ Ajouter'),
                    style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _pendingAttachments.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final att = _pendingAttachments[i];
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        File(att.imagePath),
                        width: 96,
                        height: 76,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      left: 3,
                      right: 3,
                      bottom: 3,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          att.screenLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 9),
                        ),
                      ),
                    ),
                    Positioned(
                      top: -6,
                      right: -6,
                      child: GestureDetector(
                        onTap: () => setState(() => _pendingAttachments.removeAt(i)),
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(
                            color: AppTheme.hextechCrimson,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.close, color: Colors.white, size: 12),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: AppTheme.darkScaffold.withValues(alpha: 0.96),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
        ),
      ),
      child: Row(
        children: [
          if (_enableMediaAndTraining)
            Stack(
              clipBehavior: Clip.none,
              children: [
                IconButton(
                  tooltip: _tr('Subir hasta 5 capturas', 'Upload up to 5 screenshots', 'Enviar até 5 prints', 'Envoyer jusqu\'à 5 captures'),
                  onPressed: (_isSending || _isParsingImages) ? null : () => _showPhotoSourceSheet(),
                  icon: Icon(
                    Icons.add_circle_outline_rounded,
                    color: _pendingAttachments.isNotEmpty ? AppTheme.hextechCyan : Colors.white70,
                    size: 26,
                  ),
                ),
                if (_pendingAttachments.isNotEmpty)
                  Positioned(
                    right: 4,
                    top: 4,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(color: AppTheme.hextechCyan, shape: BoxShape.circle),
                      child: Text(
                        '${_pendingAttachments.length}',
                        style: const TextStyle(color: Colors.black, fontSize: 9.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
              ],
            ),
          Expanded(
            child: TextField(
              controller: _inputCtrl,
              focusNode: _inputFocus,
              enabled: !_isSending,
              minLines: 1,
              maxLines: 4,
              maxLength: 600,
              buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
              style: const TextStyle(color: Colors.white, fontSize: 14.5),
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendMessage(),
              decoration: AppTheme.hextechInputDecoration(
                hintText: _tr(
                  'Pregúntale a Aureon...',
                  'Ask Aureon...',
                  'Pergunte ao Aureon...',
                  'Demande à Aureon...',
                ),
                borderRadius: 24,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [AppTheme.hextechPurple, AppTheme.hextechCyan],
              ),
              shape: BoxShape.circle,
            ),
            child: IconButton(
              onPressed: _isSending ? null : () => _sendMessage(),
              icon: _isSending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 21),
            ),
          ),
        ],
      ),
    );
  }
}
