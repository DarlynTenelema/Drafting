import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

/// Colores y metadatos visuales de la tarjeta de reputación (Verde/Azul/Amarillo/Naranja/Rojo).
class VoiceCardStyle {
  final String code;
  final String label;
  final String description;
  final Color color;
  final IconData icon;

  const VoiceCardStyle({
    required this.code,
    required this.label,
    required this.description,
    required this.color,
    required this.icon,
  });

  static VoiceCardStyle fromCode(String raw) {
    switch (raw.toLowerCase().trim()) {
      case 'green':
        return const VoiceCardStyle(
          code: 'green',
          label: 'Tarjeta Verde • 81–100 pts',
          description: 'Excelente reputación en voz. Ganas +1 pt por partida completa limpia.',
          color: AppTheme.hextechEmerald,
          icon: Icons.verified_user_rounded,
        );
      case 'yellow':
        return const VoiceCardStyle(
          code: 'yellow',
          label: 'Tarjeta Amarilla • 41–60 pts',
          description: 'Precaución por reportes o desconexiones. Recuperas +2 pts/día hasta Azul.',
          color: Color(0xFFEAB308),
          icon: Icons.warning_amber_rounded,
        );
      case 'orange':
        return const VoiceCardStyle(
          code: 'orange',
          label: 'Tarjeta Naranja • 21–40 pts',
          description: 'Riesgo alto. Recuperas +2 pts/día y +1 pt por partida limpia hasta volver a Azul.',
          color: AppColors.hextechOrange,
          icon: Icons.report_problem_rounded,
        );
      case 'red':
        return const VoiceCardStyle(
          code: 'red',
          label: 'Tarjeta Roja • 0–20 pts',
          description: 'Sin baneo: los aliados ven tu tarjeta roja y eligen si conectarse contigo.',
          color: AppTheme.hextechCrimson,
          icon: Icons.gpp_bad_rounded,
        );
      default:
        return const VoiceCardStyle(
          code: 'blue',
          label: 'Tarjeta Azul • 61–80 pts (Estándar)',
          description: 'Nivel estándar (inicio 80 pts). Completa partidas limpias (15+ min) para subir a Verde.',
          color: AppTheme.primary,
          icon: Icons.shield_rounded,
        );
    }
  }
}

class VoiceReputationSummary {
  final int voicePoints;
  final String cardColor;
  final int windowMatches;
  final int earlyHangupCount;
  final int windowAiStrikes;
  final double cleanRatio;

  const VoiceReputationSummary({
    required this.voicePoints,
    required this.cardColor,
    required this.windowMatches,
    required this.earlyHangupCount,
    required this.windowAiStrikes,
    required this.cleanRatio,
  });

  factory VoiceReputationSummary.fromJson(Map<String, dynamic> json) {
    return VoiceReputationSummary(
      voicePoints: (json['voice_points'] as num?)?.toInt() ?? 80,
      cardColor: (json['card_color'] ?? 'blue').toString(),
      windowMatches: (json['window_matches'] as num?)?.toInt() ?? 0,
      earlyHangupCount: (json['early_hangup_count'] as num?)?.toInt() ?? 0,
      windowAiStrikes: (json['window_ai_strikes'] as num?)?.toInt() ?? 0,
      cleanRatio: (json['clean_ratio'] as num?)?.toDouble() ?? 1.0,
    );
  }
}

class VoiceProfile {
  final String userId;
  final String wrNickname;
  final String wrTag;
  final String wrAlias;
  final bool voiceOptIn;
  final int voicePoints;
  final String cardColor;
  final int voiceStrikes;
  final bool isVoiceMuted;
  final String? voiceMutedUntil;
  final bool livekitConfigured;
  final VoiceReputationSummary reputation;

  const VoiceProfile({
    required this.userId,
    required this.wrNickname,
    required this.wrTag,
    required this.wrAlias,
    required this.voiceOptIn,
    required this.voicePoints,
    required this.cardColor,
    required this.voiceStrikes,
    required this.isVoiceMuted,
    required this.voiceMutedUntil,
    required this.livekitConfigured,
    required this.reputation,
  });

  factory VoiceProfile.fromJson(Map<String, dynamic> json) {
    final repMap = (json['reputation'] is Map<String, dynamic>)
        ? json['reputation'] as Map<String, dynamic>
        : <String, dynamic>{};
    final rep = VoiceReputationSummary.fromJson(repMap);
    return VoiceProfile(
      userId: (json['user_id'] ?? '').toString(),
      wrNickname: (json['wr_nickname'] ?? '').toString(),
      wrTag: (json['wr_tag'] ?? '').toString(),
      wrAlias: (json['wr_alias'] ?? '').toString(),
      voiceOptIn: json['voice_opt_in'] != false,
      voicePoints: (json['voice_points'] as num?)?.toInt() ?? rep.voicePoints,
      cardColor: (json['voice_card_color'] ?? rep.cardColor).toString(),
      voiceStrikes: (json['voice_strikes'] as num?)?.toInt() ?? 0,
      isVoiceMuted: json['is_voice_muted'] == true,
      voiceMutedUntil: json['voice_muted_until']?.toString(),
      livekitConfigured: json['livekit_configured'] == true,
      reputation: rep,
    );
  }
}

class VoicePeerCard {
  final String userId;
  final String wrNickname;
  final String wrTag;
  final String cardColor;
  final int voicePoints;
  final String champion;
  final String role;
  final String profilePic;
  final bool isOnline;

  const VoicePeerCard({
    required this.userId,
    required this.wrNickname,
    required this.wrTag,
    required this.cardColor,
    required this.voicePoints,
    required this.champion,
    required this.role,
    required this.profilePic,
    required this.isOnline,
  });

  factory VoicePeerCard.fromJson(Map<String, dynamic> json) {
    return VoicePeerCard(
      userId: (json['user_id'] ?? '').toString(),
      wrNickname: (json['wr_nickname'] ?? '').toString(),
      wrTag: (json['wr_tag'] ?? '').toString(),
      cardColor: (json['card_color'] ?? 'blue').toString(),
      voicePoints: (json['voice_points'] as num?)?.toInt() ?? 80,
      champion: (json['champion'] ?? '').toString(),
      role: (json['role'] ?? '').toString(),
      profilePic: (json['profile_pic'] ?? '').toString(),
      isOnline: json['is_online'] == true || json['delivered_ws'] == true,
    );
  }
}

class VoiceDraftSyncResult {
  final bool synced;
  final bool waiting;
  final String roomId;
  final String livekitUrl;
  final String livekitToken;
  final bool livekitConfigured;
  final List<String> detectedPlayers;
  final List<VoicePeerCard> peers;

  const VoiceDraftSyncResult({
    required this.synced,
    required this.waiting,
    required this.roomId,
    required this.livekitUrl,
    required this.livekitToken,
    required this.livekitConfigured,
    this.detectedPlayers = const [],
    required this.peers,
  });

  factory VoiceDraftSyncResult.fromJson(Map<String, dynamic> json) {
    final rawList = (json['participants'] as List?) ??
        (json['candidates_notified'] as List?) ??
        const [];
    final rawDetected = (json['detected_players'] as List?) ?? const [];
    return VoiceDraftSyncResult(
      synced: json['synced'] == true,
      waiting: json['waiting'] == true,
      roomId: (json['room_id'] ?? '').toString(),
      livekitUrl: (json['livekit_url'] ?? '').toString(),
      livekitToken: (json['livekit_token'] ?? '').toString(),
      livekitConfigured: json['livekit_configured'] == true,
      detectedPlayers: rawDetected.map((e) => e.toString()).where((e) => e.isNotEmpty).toList(),
      peers: rawList
          .whereType<Map<String, dynamic>>()
          .map(VoicePeerCard.fromJson)
          .toList(),
    );
  }
}

class VoicePendingPing {
  final String roomId;
  final VoicePeerCard host;

  const VoicePendingPing({
    required this.roomId,
    required this.host,
  });

  factory VoicePendingPing.fromJson(Map<String, dynamic> json) {
    final hostMap = (json['host'] is Map<String, dynamic>)
        ? json['host'] as Map<String, dynamic>
        : <String, dynamic>{};
    return VoicePendingPing(
      roomId: (json['room_id'] ?? '').toString(),
      host: VoicePeerCard.fromJson(hostMap),
    );
  }
}

class VoicePairDecisionResult {
  final bool ok;
  final String status; // 'connected' | 'waiting_peer' | 'rejected'
  final bool mutualAccepted;
  final bool rejected;
  final String roomId;
  final String livekitUrl;
  final String livekitToken;
  final bool livekitConfigured;

  const VoicePairDecisionResult({
    required this.ok,
    required this.status,
    required this.mutualAccepted,
    required this.rejected,
    required this.roomId,
    required this.livekitUrl,
    required this.livekitToken,
    required this.livekitConfigured,
  });

  factory VoicePairDecisionResult.fromJson(Map<String, dynamic> json, {String fallbackRoomId = ''}) {
    return VoicePairDecisionResult(
      ok: json['ok'] == true,
      status: (json['status'] ?? 'waiting_peer').toString(),
      mutualAccepted: json['mutual_accepted'] == true,
      rejected: json['rejected'] == true,
      roomId: (json['room_id'] ?? fallbackRoomId).toString(),
      livekitUrl: (json['livekit_url'] ?? '').toString(),
      livekitToken: (json['livekit_token'] ?? '').toString(),
      livekitConfigured: json['livekit_configured'] == true,
    );
  }
}
