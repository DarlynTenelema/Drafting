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

