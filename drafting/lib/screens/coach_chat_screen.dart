import 'dart:async';
import '../shared/widgets/hextech_ui.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../theme/app_theme.dart';
import '../shared/utils/app_snackbar.dart';
import 'coach_profile_screen.dart';

part '../features/coach/coach_models.dart';

class CoachChatScreen extends StatefulWidget {
  final String userName;

  const CoachChatScreen({
    super.key,
    this.userName = 'Invocador',
  });

  @override
  State<CoachChatScreen> createState() => _CoachChatScreenState();
}

class _CoachChatScreenState extends State<CoachChatScreen> {
  static const String _historyPrefsKey = 'aureon_coach_chat_history_v2';
  static const int _maxAttachments = 5;

  final TextEditingController _inputCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final List<_CoachMessage> _messages = [];

  StreamSubscription<Map<dynamic, dynamic>>? _eventSub;
  Timer? _typewriterTimer;

  bool _modelDownloaded = false;
  bool _modelDownloading = false;
  int _downloadProgress = 0;
  double _modelSizeMb = 0.0;
  String _modelName = 'Aureon';

  bool _isSending = false;
  bool _isParsingImages = false;
  String? _activeRequestId;

  final List<_AttachedScreenshot> _pendingAttachments = [];
  String? _lastAnalyzedScreenshotJson;
  String _playerProfileMemory = '';

  @override
  void initState() {
    super.initState();
    _loadSavedHistory();
    _loadPlayerProfileMemory();
    _refreshModelStatus();
    _listenNativeEvents();
    LanguageService.instance.languageNotifier.addListener(_onLanguageChanged);
  }

  void _onLanguageChanged() {
    // Espera breve para que NativeService.setNativeLanguage persista en drafting_prefs
    Future.delayed(const Duration(milliseconds: 150), () {
      if (mounted) _refreshModelStatus();
    });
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
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CoachProfileScreen()),
    );
    await _loadPlayerProfileMemory();
  }

  @override
  void dispose() {
    LanguageService.instance.languageNotifier.removeListener(_onLanguageChanged);
    _typewriterTimer?.cancel();
    _eventSub?.cancel();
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

  Future<void> _loadSavedHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_historyPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw);
      if (list is List && mounted) {
        setState(() {
          _messages.clear();
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              _messages.add(_CoachMessage.fromJson(item));
            }
          }
        });
        _scrollToBottom();
      }
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final toSave = _messages
          .where((m) => !m.isStreaming && m.text.trim().isNotEmpty)
          .toList();
      final trimmed = toSave.length > 30 ? toSave.sublist(toSave.length - 30) : toSave;
      await prefs.setString(
        _historyPrefsKey,
        jsonEncode(trimmed.map((m) => m.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> _clearConversation() async {
    HapticFeedback.lightImpact();
    setState(() {
      _messages.clear();
      _pendingAttachments.clear();
      _lastAnalyzedScreenshotJson = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_historyPrefsKey);
    } catch (_) {}
  }

  Future<void> _refreshModelStatus() async {
    final status = await NativeService.getCoachModelStatus();
    if (!mounted) return;
    setState(() {
      _modelDownloaded = status['isDownloaded'] == true;
      _modelDownloading = status['isDownloading'] == true;
      _modelSizeMb = (status['sizeMb'] is num) ? (status['sizeMb'] as num).toDouble() : 0.0;
      _modelName = status['modelName']?.toString() ?? 'Aureon';
    });
  }

  void _listenNativeEvents() {
    _eventSub = NativeService.onEvent.listen((event) {
      if (!mounted) return;
      final status = event['status']?.toString() ?? '';
      if (status == 'COACH_MODEL_DOWNLOADING') {
        setState(() {
          _modelDownloading = true;
          _downloadProgress = (event['progress'] is int) ? event['progress'] as int : _downloadProgress;
        });
      } else if (status == 'COACH_MODEL_READY') {
        setState(() {
          _modelDownloading = false;
          _modelDownloaded = true;
          _downloadProgress = 100;
        });
        _refreshModelStatus();
        AppSnackBar.showSuccess(
          context,
          _tr(
            '¡Aureon instalado y verificado! ✨',
            'Aureon installed and verified! ✨',
            'Aureon instalado e verificado! ✨',
            'Aureon installé et vérifié ! ✨',
          ),
        );
      } else if (status == 'COACH_MODEL_ERROR') {
        final msg = event['message']?.toString() ??
            _tr(
              'Error al descargar Aureon.',
              'Failed to download Aureon.',
              'Erro ao baixar o Aureon.',
              'Erreur lors du téléchargement d\'Aureon.',
            );
        setState(() {
          _modelDownloading = false;
          _downloadProgress = 0;
        });
        AppSnackBar.showError(context, msg);
      }
      // Ignoramos COACH_STREAM_TOKEN parciales para evitar texto trabado;
      // mostramos "pensando..." y animamos la respuesta fluida al estar completa.
    });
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

    if (!_modelDownloaded) {
      AppSnackBar.showCustom(
        context,
        message: _tr(
          'Instala primero el modelo local de Aureon arriba para chatear.',
          'Install Aureon\'s local model at the top first to start chatting.',
          'Instale primeiro o modelo local do Aureon lá em cima para conversar.',
          'Installe d\'abord le modèle local d\'Aureon en haut pour discuter.',
        ),
        backgroundColor: AppTheme.hextechPurple,
      );
      return;
    }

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

    final history = _messages
        .where((m) => m.text.trim().isNotEmpty && !m.isStreaming)
        .map((m) => {
              'role': m.isUser ? 'user' : 'assistant',
              'content': m.text,
            })
        .toList();

    final reqId = DateTime.now().millisecondsSinceEpoch.toString();

    HapticFeedback.lightImpact();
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

    final effectiveContext = () {
      final hasMem = _playerProfileMemory.isNotEmpty;
      final hasShot = combinedJson != null && combinedJson.trim().isNotEmpty;
      if (hasMem && hasShot) {
        return '[PERFIL_JUGADOR] $_playerProfileMemory\n$combinedJson';
      }
      if (hasMem) {
        return '[PERFIL_JUGADOR] $_playerProfileMemory';
      }
      return combinedJson;
    }();

    try {
      final res = await NativeService.sendCoachMessage(
        message: userText,
        history: history,
        screenshotJson: effectiveContext,
        language: _langCode,
        requestId: reqId,
      );
      if (!mounted || _activeRequestId != reqId) return;
      final finalText = res['text']?.toString() ?? '';
      _animateSmoothReveal(reqId, finalText, unlockSending: true);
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
          'No se pudo generar respuesta ($e). Verifica la RAM libre e inténtalo de nuevo.',
          'Could not generate response ($e). Check free RAM and try again.',
          'Não foi possível gerar resposta ($e). Verifique a RAM livre e tente novamente.',
          'Impossible de générer la réponse ($e). Vérifie la RAM libre et réessaie.',
        ),
      );
    }
  }

  Future<void> _startDownloadModel() async {
    if (_modelDownloading) return;
    setState(() {
      _modelDownloading = true;
      _downloadProgress = 0;
    });
    await NativeService.downloadCoachModel();
  }

  Future<void> _confirmDeleteModel() async {
    final confirm = await HextechDialog.confirm(
      context: context,
      backgroundColor: AppTheme.cardDark,
      title: _tr('Liberar espacio de Aureon', 'Free up Aureon storage', 'Liberar espaço do Aureon', 'Libérer l\'espace d\'Aureon'),
      message: _tr(
        'Se eliminará el modelo local de Aureon. Tu IA de Draft V3 no se verá afectada.',
        'This will delete Aureon\'s local model. Your Draft V3 AI will not be affected.',
        'Isso apagará o modelo local do Aureon. Sua IA de Draft V3 não será afetada.',
        'Cela supprimera le modèle local d\'Aureon. Ton IA Draft V3 ne sera pas touchée.',
      ),
      cancelLabel: _tr('Cancelar', 'Cancel', 'Cancelar', 'Annuler'),
      confirmLabel: _tr('Eliminar', 'Delete', 'Excluir', 'Supprimer'),
    );
    if (confirm) {
      await NativeService.deleteCoachModel();
      await _refreshModelStatus();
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
      '¡Hola! Así puedes aprovechar a Aureon al máximo en 4 pasos:\n\n'
      '1. Toca el botón circular (+) Entrenar arriba a la derecha.\n'
      '2. Sube capturas de tus estadísticas de Wild Rift en cualquiera de los 10 espacios libres, sin importar el orden (puede ser tu perfil general, campeones masterizados, historial de partidas, objetos, daño o runas).\n'
      '3. Pulsa "Analizar y guardar perfil": el sistema leerá tus fotos automáticamente y guardará tu perfil real (rango, rol fuerte, campeones que dominas, fortalezas y debilidades).\n'
      '4. Regresa aquí y pregúntame lo que quieras de forma ilimitada: con qué campeón subir más rápido, qué estás fallando en tus partidas, cómo mejorar tus builds o cómo corregir rachas de derrotas.\n\n'
      'Tip: cada espacio se puede actualizar cada 7 días para que tu perfil siempre esté al día.',
      'Hi! Here is how to get the most out of Aureon in 4 steps:\n\n'
      '1. Tap the circular (+) Entrenar button at the top right.\n'
      '2. Upload any Wild Rift stat screenshots into any of the 10 open slots in any order (profile, mastered champions, match history, items, damage, or runes).\n'
      '3. Tap "Analyze & save profile": the system automatically reads your images and saves your real player profile.\n'
      '4. Come back here and chat with me unlimitedly about how to climb faster, fix mistakes, and optimize your champion pool.\n\n'
      'Tip: each slot refreshes every 7 days so you can keep your profile up to date.',
      'Oi! Veja como aproveitar o Aureon ao máximo em 4 passos:\n\n'
      '1. Toque no botão circular (+) Entrenar no canto superior direito.\n'
      '2. Envie prints das suas estatísticas do Wild Rift em qualquer um dos 10 espaços livres, sem ordem obrigatória.\n'
      '3. Toque em "Analisar e salvar perfil" para o sistema aprender como você joga.\n'
      '4. Volte aqui e converse comigo de forma ilimitada sobre como subir de elo, melhorar builds e corrigir erros.\n\n'
      'Dica: cada espaço pode ser atualizado a cada 7 dias.',
      'Salut ! Voici comment profiter au maximum d\'Aureon en 4 étapes :\n\n'
      '1. Appuie sur le bouton circulaire (+) Entrenar en haut à droite.\n'
      '2. Envoie tes captures de stats Wild Rift dans n\'importe lequel des 10 emplacements libres, sans ordre imposé.\n'
      '3. Appuie sur "Analyser et enregistrer" pour créer ton profil réel.\n'
      '4. Reviens ici pour discuter avec moi sans limite sur tes champions, builds et axes de progression.\n\n'
      'Astuce : chaque emplacement se renouvelle tous les 7 jours.',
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
            'Descubre paso a paso cómo entrenarme con tus estadísticas y aprovecharme al máximo',
            'Step-by-step guide to train me with your stats and get the best coaching',
            'Passo a passo para me treinar com suas estatísticas e evoluir mais rápido',
            'Guide étape par étape pour m\'entraîner avec tes statistiques',
          ),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: LanguageService.instance.languageNotifier,
      builder: (context, _, _) {
        return Container(
          decoration: const BoxDecoration(gradient: AppTheme.screenBackgroundGradient),
          child: SafeArea(
            child: Column(
              children: [
                _buildHeader(),
                if (!_modelDownloaded) _buildModelBanner(),
                Expanded(
                  child: _messages.isEmpty ? _buildWelcomeState() : _buildMessageList(),
                ),
                if (_pendingAttachments.isNotEmpty || _isParsingImages) _buildPendingAttachmentsStrip(),
                _buildInputBar(),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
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
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Aureon',
                  style: TextStyle(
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
                        color: _modelDownloaded ? AppTheme.hextechEmerald : AppTheme.hextechAmber,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _modelDownloaded
                          ? '$_modelName • ${_modelSizeMb.toStringAsFixed(0)} MB'
                          : _tr('Requiere instalar modelo local', 'Install local model to start', 'Instale o modelo local', 'Installer le modèle local'),
                      style: const TextStyle(color: Colors.white54, fontSize: 11),
                    ),
                  ],
                ),
              ],
            ),
          ),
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
          if (_messages.isNotEmpty)
            IconButton(
              tooltip: _tr('Nueva conversación', 'New chat', 'Nova conversa', 'Nouvelle discussion'),
              icon: const Icon(Icons.edit_square, color: Colors.white70, size: 20),
              onPressed: _isSending ? null : _clearConversation,
            ),
          if (_modelDownloaded)
            IconButton(
              tooltip: _tr('Eliminar modelo local', 'Delete local model', 'Excluir modelo local', 'Supprimer le modèle local'),
              icon: const Icon(Icons.delete_outline_rounded, color: Colors.white54, size: 20),
              onPressed: _isSending ? null : _confirmDeleteModel,
            ),
        ],
      ),
    );
  }

  Widget _buildModelBanner() {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.hextechPurple.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.hextechPurple.withValues(alpha: 0.42)),
      ),
      child: Row(
        children: [
          const Icon(Icons.download_for_offline_rounded, color: AppTheme.hextechCyan, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _modelDownloading
                      ? _tr(
                          'Descargando Aureon ($_downloadProgress%)...',
                          'Downloading Aureon ($_downloadProgress%)...',
                          'Baixando Aureon ($_downloadProgress%)...',
                          'Téléchargement d\'Aureon ($_downloadProgress%)...',
                        )
                      : _tr(
                          'Instala Aureon Local (100% offline)',
                          'Install Aureon Local (100% offline)',
                          'Instale o Aureon Local (100% offline)',
                          'Installe Aureon Local (100% hors ligne)',
                        ),
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                if (_modelDownloading)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: _downloadProgress / 100.0,
                      minHeight: 5,
                      backgroundColor: Colors.white12,
                      valueColor: const AlwaysStoppedAnimation(AppTheme.hextechCyan),
                    ),
                  )
                else
                  Text(
                    _tr(
                      'Gratis, independiente de tu IA de Draft V3.',
                      'Free, independent from your Draft V3 AI.',
                      'Grátis, independente da sua IA de Draft V3.',
                      'Gratuit, indépendant de ton IA Draft V3.',
                    ),
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!_modelDownloading)
            ElevatedButton(
              onPressed: _startDownloadModel,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechPurple,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: Size.zero,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: Text(
                _tr('Instalar', 'Install', 'Instalar', 'Installer'),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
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
              'Tu Coach amigo de Wild Rift. Súbeme hasta 5 capturas de tu partida o perfil y las analizamos juntos 💙',
              'Your friendly Wild Rift Coach. Upload up to 5 match or profile screenshots and let\'s review them together 💙',
              'Seu Coach amigo de Wild Rift. Envie até 5 prints da sua partida ou perfil e analisamos juntos 💙',
              'Ton Coach ami Wild Rift. Envoie jusqu\'à 5 captures de ta game ou de ton profil et analysons-les ensemble 💙',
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
      if (line.startsWith('### ') || line.startsWith('## ')) {
        final heading = line.replaceFirst(RegExp(r'^#{2,3}\s+'), '');
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Text(
            heading,
            style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700, height: 1.35),
          ),
        ));
      } else if (line.trimLeft().startsWith('- ')) {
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
    final regex = RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*');
    int lastEnd = 0;
    for (final m in regex.allMatches(line)) {
      if (m.start > lastEnd) {
        spans.add(TextSpan(text: line.substring(lastEnd, m.start)));
      }
      if (m.group(1) != null) {
        spans.add(TextSpan(
          text: m.group(1),
          style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white),
        ));
      } else if (m.group(2) != null) {
        spans.add(TextSpan(
          text: m.group(2),
          style: const TextStyle(fontStyle: FontStyle.italic, color: Color(0xFFCBD5E1)),
        ));
      }
      lastEnd = m.end;
    }
    if (lastEnd < line.length) {
      spans.add(TextSpan(text: line.substring(lastEnd)));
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
