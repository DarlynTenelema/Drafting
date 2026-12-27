part of '../../screens/coach_chat_screen.dart';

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

  const _TemplateItem({
    required this.emoji,
    required this.title,
    required this.subtitle,
  });
}

class _CoachConversation {
  final String id;
  String title;
  final DateTime createdAt;
  DateTime updatedAt;
  final List<_CoachMessage> messages;
  final CoachChampionContext? championContext;

  _CoachConversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.messages,
    this.championContext,
  });

  bool get isChampionChat =>
      championContext != null && championContext!.championName.trim().isNotEmpty;

  String get previewText {
    for (int i = messages.length - 1; i >= 0; i--) {
      final t = messages[i].text.trim();
      if (t.isNotEmpty) {
        return t.replaceAll(RegExp(r'\s+'), ' ');
      }
    }
    if (isChampionChat) {
      return '${championContext!.buildLabel} · ${championContext!.items.take(3).join(' → ')}';
    }
    return '';
  }

  Map<String, dynamic> toJson() {
    final savable = messages
        .where((m) => !m.isStreaming && m.text.trim().isNotEmpty)
        .toList();
    final trimmed =
        savable.length > 36 ? savable.sublist(savable.length - 36) : savable;
    return {
      'id': id,
      'title': title,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'messages': trimmed.map((m) => m.toJson()).toList(),
      if (championContext != null) 'championContext': championContext!.toJson(),
    };
  }

  factory _CoachConversation.fromJson(Map<String, dynamic> j) {
    final rawMsgs = j['messages'];
    final msgs = <_CoachMessage>[];
    if (rawMsgs is List) {
      for (final item in rawMsgs) {
        if (item is Map<String, dynamic>) {
          msgs.add(_CoachMessage.fromJson(item));
        }
      }
    }
    final rawCtx = j['championContext'];
    final ctx = rawCtx is Map<String, dynamic>
        ? CoachChampionContext.fromJson(rawCtx)
        : null;
    final now = DateTime.now();
    return _CoachConversation(
      id: j['id']?.toString() ?? now.millisecondsSinceEpoch.toString(),
      title: j['title']?.toString() ?? 'Conversación',
      createdAt: DateTime.tryParse(j['createdAt']?.toString() ?? '') ?? now,
      updatedAt: DateTime.tryParse(j['updatedAt']?.toString() ?? '') ?? now,
      messages: msgs,
      championContext: ctx,
    );
  }
}

