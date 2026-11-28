import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../theme/app_theme.dart';

class _AttachedScreenshot {
  final String imagePath;
  final String screenLabel;
  final String structuredJson;
  final List<String> alerts;

  const _AttachedScreenshot({
    required this.imagePath,
    required this.screenLabel,
    required this.structuredJson,
    this.alerts = const [],
  });

  Map<String, dynamic> toJson() => {
        'imagePath': imagePath,
        'screenLabel': screenLabel,
        'alerts': alerts,
      };

  factory _AttachedScreenshot.fromJson(Map<String, dynamic> j) {
    final rawAlerts = j['alerts'];
    return _AttachedScreenshot(
      imagePath: j['imagePath']?.toString() ?? '',
      screenLabel: j['screenLabel']?.toString() ?? 'Wild Rift',
      structuredJson: '',
      alerts: rawAlerts is List ? rawAlerts.map((e) => e.toString()).toList() : const [],
    );
  }
}

class _CoachMessage {
  final String id;
  final bool isUser;
  String text;
  final List<_AttachedScreenshot> attachments;
  bool isStreaming;

  _CoachMessage({
    required this.id,
    required this.isUser,
    required this.text,
    this.attachments = const [],
    this.isStreaming = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'isUser': isUser,
        'text': text,
        'attachments': attachments
            .where((a) => a.imagePath.isNotEmpty && File(a.imagePath).existsSync())
            .map((a) => a.toJson())
            .toList(),
      };

  factory _CoachMessage.fromJson(Map<String, dynamic> j) {
    final rawAtt = j['attachments'];
    final atts = <_AttachedScreenshot>[];
    if (rawAtt is List) {
      for (final item in rawAtt) {
        if (item is Map<String, dynamic>) {
          final a = _AttachedScreenshot.fromJson(item);
          if (a.imagePath.isNotEmpty && File(a.imagePath).existsSync()) {
            atts.add(a);
          }
        }
      }
    }
    return _CoachMessage(
      id: j['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
      isUser: j['isUser'] == true,
      text: j['text']?.toString() ?? '',
      attachments: atts,
    );
  }
}

class _TemplateItem {
  final String emoji;
  final String title;
  final String subtitle;
  final String? sendPrompt;
  final String? prefillPrompt;
  final bool openPhotoPicker;

  const _TemplateItem({
    required this.emoji,
    required this.title,
    required this.subtitle,
    this.sendPrompt,
    this.prefillPrompt,
    this.openPhotoPicker = false,
  });
}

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

  @override
  void initState() {
    super.initState();
    _loadSavedHistory();
    _refreshModelStatus();
    _listenNativeEvents();
  }

  @override
  void dispose() {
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_tr(
              '¡Aureon instalado y verificado! ✨',
              'Aureon installed and verified! ✨',
              'Aureon instalado e verificado! ✨',
              'Aureon installé et vérifié ! ✨',
            )),
            backgroundColor: AppTheme.hextechEmerald,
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: AppTheme.hextechCrimson),
        );
      } else if (status == 'COACH_STREAM_TOKEN' || status == 'COACH_STREAM_DONE') {
        final reqId = event['requestId']?.toString() ?? '';
        if (reqId.isNotEmpty && reqId == _activeRequestId) {
          final partial = event['message']?.toString() ?? '';
          final idx = _messages.lastIndexWhere((m) => !m.isUser && m.id == reqId);
          if (idx >= 0 && partial.isNotEmpty) {
            setState(() {
              _messages[idx].text = partial;
              if (status == 'COACH_STREAM_DONE') {
                _messages[idx].isStreaming = false;
              }
            });
            _scrollToBottom();
          }
        }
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_tr(
            'Máximo $_maxAttachments imágenes por análisis.',
            'Maximum $_maxAttachments images per analysis.',
            'Máximo de $_maxAttachments imagens por análise.',
            'Maximum $_maxAttachments images par analyse.',
          )),
        ),
      );
      return;
    }

    HapticFeedback.selectionClick();
    final choice = await showModalBottomSheet<String>(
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: AppTheme.hextechCrimson),
      );
    }
  }

  Future<void> _pickFromCamera({String? prefillAfterPick}) async {
    try {
      final XFile? photo = await _picker.pickImage(source: ImageSource.camera, imageQuality: 90);
      if (photo == null || !mounted) return;
      await _processPickedImages([photo], prefillAfterPick: prefillAfterPick);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: AppTheme.hextechCrimson),
      );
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

  void _prefillInput(String text) {
    HapticFeedback.selectionClick();
    _inputCtrl.text = text;
    _inputCtrl.selection = TextSelection.fromPosition(TextPosition(offset: text.length));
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_tr(
            'Instala primero el modelo local de Aureon arriba para chatear.',
            'Install Aureon\'s local model at the top first to start chatting.',
            'Instale primeiro o modelo local do Aureon lá em cima para conversar.',
            'Installe d\'abord le modèle local d\'Aureon en haut pour discuter.',
          )),
          backgroundColor: AppTheme.hextechPurple,
        ),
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

    try {
      final res = await NativeService.sendCoachMessage(
        message: userText,
        history: history,
        screenshotJson: combinedJson,
        language: _langCode,
        requestId: reqId,
      );
      if (!mounted) return;
      final finalText = res['text']?.toString() ?? '';
      final idx = _messages.lastIndexWhere((m) => !m.isUser && m.id == reqId);
      setState(() {
        if (idx >= 0) {
          _messages[idx].text = finalText;
          _messages[idx].isStreaming = false;
        }
        _isSending = false;
        _activeRequestId = null;
      });
      _saveHistory();
      _scrollToBottom();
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_tr(
            'No se pudo generar respuesta ($e). Verifica la RAM libre e inténtalo de nuevo.',
            'Could not generate response ($e). Check free RAM and try again.',
            'Não foi possível gerar resposta ($e). Verifique a RAM livre e tente novamente.',
            'Impossible de générer la réponse ($e). Vérifie la RAM libre et réessaie.',
          )),
          backgroundColor: AppTheme.hextechCrimson,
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
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.cardDark,
        title: Text(
          _tr('Liberar espacio de Aureon', 'Free up Aureon storage', 'Liberar espaço do Aureon', 'Libérer l\'espace d\'Aureon'),
          style: const TextStyle(color: Colors.white),
        ),
        content: Text(
          _tr(
            'Se eliminará el modelo local de Aureon. Tu IA de Draft V3 no se verá afectada.',
            'This will delete Aureon\'s local model. Your Draft V3 AI will not be affected.',
            'Isso apagará o modelo local do Aureon. Sua IA de Draft V3 não será afetada.',
            'Cela supprimera le modèle local d\'Aureon. Ton IA Draft V3 ne sera pas touchée.',
          ),
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_tr('Cancelar', 'Cancel', 'Cancelar', 'Annuler')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              _tr('Eliminar', 'Delete', 'Excluir', 'Supprimer'),
              style: const TextStyle(color: AppTheme.hextechCrimson),
            ),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await NativeService.deleteCoachModel();
      await _refreshModelStatus();
    }
  }

  List<_TemplateItem> _buildTemplates() => [
        _TemplateItem(
          emoji: '📸',
          title: _tr('Analizar hasta 5 capturas de partida', 'Analyze up to 5 match screenshots', 'Analisar até 5 prints da partida', 'Analyser jusqu\'à 5 captures'),
          subtitle: _tr('Objetos, datos, runas, gráfica de oro y progreso', 'Items, data, runes, gold graph, and progress', 'Itens, dados, runas, gráfico de ouro e progresso', 'Objets, stats, runes, graphique d\'or et progrès'),
          openPhotoPicker: true,
        ),
        _TemplateItem(
          emoji: '📊',
          title: _tr('Revisar mi Champion Pool', 'Review my Champion Pool', 'Revisar minha Champion Pool', 'Analyser mon Champion Pool'),
          subtitle: _tr('Sube tu pantalla de Campeones Masterizados', 'Upload your Mastered Champions screen', 'Envie sua tela de Campeões Masterizados', 'Envoie tes Champions Maîtrisés'),
          openPhotoPicker: true,
          prefillPrompt: _tr(
            'Analiza mis campeones masterizados y dime con cuáles subir más rápido.',
            'Analyze my mastered champions and tell me which ones to climb with.',
            'Analisa meus campeões masterizados e me diz com quais subir mais rápido.',
            'Analyse mes champions maîtrisés et dis-moi avec lesquels monter plus vite.',
          ),
        ),
        _TemplateItem(
          emoji: '🛡️',
          title: _tr('¿Cómo hacer counter a un campeón?', 'How to counter a champion?', 'Como dar counter em um campeão?', 'Comment counter un champion ?'),
          subtitle: _tr('Escribe el campeón y línea que te cuesta', 'Type the champion & lane giving you trouble', 'Digite o campeão e a rota que te complica', 'Indique le champion et la lane'),
          prefillPrompt: _tr('¿Quién le hace counter a ', 'Who counters ', 'Quem dá counter no ', 'Qui counter '),
        ),
        _TemplateItem(
          emoji: '⚔️',
          title: _tr('Build y Runas de Wild Rift', 'Wild Rift Build & Runes', 'Build e Runas de Wild Rift', 'Build et Runes Wild Rift'),
          subtitle: _tr('Objetos reales y botas nivel 3 del parche', 'Real patch items & Tier 3 boots', 'Itens reais e botas nível 3 do patch', 'Vrais objets et bottes niveau 3'),
          prefillPrompt: _tr(
            '¿Qué build y runas de Wild Rift me recomiendas para ',
            'What Wild Rift build and runes do you recommend for ',
            'Qual build e runas de Wild Rift você recomenda para ',
            'Quel build et quelles runes Wild Rift me conseilles-tu pour ',
          ),
        ),
        _TemplateItem(
          emoji: '💙',
          title: _tr('Modo Anti-Tilt', 'Anti-Tilt Mode', 'Modo Anti-Tilt', 'Mode Anti-Tilt'),
          subtitle: _tr('¿Racha de derrotas? Reseteamos la mente juntos', 'Losing streak? Let\'s reset together', 'Sequência de derrotas? Vamos respirar juntos', 'Série de défaites ? On décompresse ensemble'),
          sendPrompt: _tr(
            'Llevo varias derrotas seguidas en clasificatoria y estoy frustrado, ayúdame a resetear la mente.',
            'I\'m on a losing streak in ranked and feeling tilted, help me reset my mindset.',
            'Estou numa sequência de derrotas na ranqueada e frustrado, me ajuda a resetar a mente.',
            'Je suis sur une série de défaites en classée et frustré, aide-moi à reset mon mental.',
          ),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: LanguageService.instance.languageNotifier,
      builder: (context, _, __) {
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
                onTap: () {
                  if (t.openPhotoPicker) {
                    _showPhotoSourceSheet(prefillAfterPick: t.prefillPrompt);
                  } else if (t.sendPrompt != null) {
                    _sendMessage(t.sendPrompt);
                  } else if (t.prefillPrompt != null) {
                    _prefillInput(t.prefillPrompt!);
                  }
                },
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
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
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
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          duration: const Duration(seconds: 1),
                          content: Text(_tr('Copiado', 'Copied', 'Copiado', 'Copié')),
                        ),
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
              separatorBuilder: (_, __) => const SizedBox(width: 8),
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
