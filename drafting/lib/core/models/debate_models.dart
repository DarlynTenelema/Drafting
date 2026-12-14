import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

class DebateCategoryMeta {
  final String key;
  final String label;
  final IconData icon;
  final Color color;

  const DebateCategoryMeta({
    required this.key,
    required this.label,
    required this.icon,
    required this.color,
  });

  static const List<DebateCategoryMeta> allCategories = [
    DebateCategoryMeta(
      key: 'all',
      label: 'Todos',
      icon: Icons.public_rounded,
      color: AppTheme.hextechCyan,
    ),
    DebateCategoryMeta(
      key: 'polemica',
      label: 'Polémica',
      icon: Icons.local_fire_department_rounded,
      color: AppTheme.hextechOrange,
    ),
    DebateCategoryMeta(
      key: 'meta',
      label: 'Meta',
      icon: Icons.trending_up_rounded,
      color: AppTheme.hextechGold,
    ),
    DebateCategoryMeta(
      key: 'builds',
      label: 'Builds',
      icon: Icons.auto_fix_high_rounded,
      color: AppTheme.hextechPurple,
    ),
    DebateCategoryMeta(
      key: 'elo',
      label: 'Elo / Ranked',
      icon: Icons.emoji_events_rounded,
      color: AppTheme.hextechEmerald,
    ),
    DebateCategoryMeta(
      key: 'parche',
      label: 'Parche',
      icon: Icons.tune_rounded,
      color: AppTheme.accent,
    ),
    DebateCategoryMeta(
      key: 'general',
      label: 'General',
      icon: Icons.forum_rounded,
      color: AppTheme.textMuted,
    ),
  ];

  static List<DebateCategoryMeta> get composerCategories =>
      allCategories.where((c) => c.key != 'all').toList();

  static DebateCategoryMeta byKey(String key) {
    final normalized = key.trim().toLowerCase();
    for (final c in allCategories) {
      if (c.key == normalized) return c;
    }
    return allCategories[1]; // Polémica por defecto
  }
}

class DebateQuotedPost {
  final String id;
  final String authorId;
  final String authorName;
  final String authorHandle;
  final String authorAvatar;
  final String content;
  final String category;
  final String championName;
  final DateTime createdAt;

  const DebateQuotedPost({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.authorHandle,
    required this.authorAvatar,
    required this.content,
    required this.category,
    required this.championName,
    required this.createdAt,
  });

  factory DebateQuotedPost.fromJson(Map<String, dynamic> json) {
    return DebateQuotedPost(
      id: json['id']?.toString() ?? '',
      authorId: json['author_id']?.toString() ?? '',
      authorName: json['author_name']?.toString() ?? 'Invocador',
      authorHandle: json['author_handle']?.toString() ?? '@invocador',
      authorAvatar: json['author_avatar']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      category: json['category']?.toString() ?? 'polemica',
      championName: json['champion_name']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class DebatePost {
  final String id;
  final String authorId;
  final String authorName;
  final String authorHandle;
  final String authorAvatar;
  final bool authorIsPro;
  final String content;
  final String category;
  final String championName;
  final String? quotedPostId;
  final DebateQuotedPost? quotedPost;
  final bool isOwner;
  final DateTime createdAt;

  int likesCount;
  int commentsCount;
  int sharesCount;
  bool hasLiked;

  DebatePost({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.authorHandle,
    required this.authorAvatar,
    this.authorIsPro = false,
    required this.content,
    required this.category,
    this.championName = '',
    this.quotedPostId,
    this.quotedPost,
    required this.likesCount,
    required this.commentsCount,
    required this.sharesCount,
    this.hasLiked = false,
    this.isOwner = false,
    required this.createdAt,
  });

  factory DebatePost.fromJson(Map<String, dynamic> json) {
    final rawQuoted = json['quoted_post'];
    return DebatePost(
      id: json['id']?.toString() ?? '',
      authorId: json['author_id']?.toString() ?? '',
      authorName: json['author_name']?.toString() ?? 'Invocador',
      authorHandle: json['author_handle']?.toString() ?? '@invocador',
      authorAvatar: json['author_avatar']?.toString() ?? '',
      authorIsPro: json['author_is_pro'] == true,
      content: json['content']?.toString() ?? '',
      category: json['category']?.toString() ?? 'polemica',
      championName: json['champion_name']?.toString() ?? '',
      quotedPostId: json['quoted_post_id']?.toString(),
      quotedPost: rawQuoted is Map<String, dynamic>
          ? DebateQuotedPost.fromJson(rawQuoted)
          : null,
      likesCount: (json['likes_count'] as num?)?.toInt() ?? 0,
      commentsCount: (json['comments_count'] as num?)?.toInt() ?? 0,
      sharesCount: (json['shares_count'] as num?)?.toInt() ?? 0,
      hasLiked: json['has_liked'] == true,
      isOwner: json['is_owner'] == true,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class DebateComment {
  final String id;
  final String postId;
  final String userId;
  final String authorName;
  final String authorHandle;
  final String authorAvatar;
  final bool authorIsPro;
  final String? parentCommentId;
  final String replyToUsername;
  final String content;
  final bool isOwner;
  final DateTime createdAt;

  int likesCount;
  int repliesCount;
  bool hasLiked;

  DebateComment({
    required this.id,
    required this.postId,
    required this.userId,
    required this.authorName,
    required this.authorHandle,
    required this.authorAvatar,
    this.authorIsPro = false,
    this.parentCommentId,
    this.replyToUsername = '',
    required this.content,
    required this.likesCount,
    required this.repliesCount,
    this.hasLiked = false,
    this.isOwner = false,
    required this.createdAt,
  });

  bool get isReply => parentCommentId != null && parentCommentId!.isNotEmpty;

  factory DebateComment.fromJson(Map<String, dynamic> json) {
    final parent = json['parent_comment_id']?.toString();
    return DebateComment(
      id: json['id']?.toString() ?? '',
      postId: json['post_id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      authorName: json['author_name']?.toString() ?? 'Invocador',
      authorHandle: json['author_handle']?.toString() ?? '@invocador',
      authorAvatar: json['author_avatar']?.toString() ?? '',
      authorIsPro: json['author_is_pro'] == true,
      parentCommentId: (parent != null && parent.isNotEmpty) ? parent : null,
      replyToUsername: json['reply_to_username']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      likesCount: (json['likes_count'] as num?)?.toInt() ?? 0,
      repliesCount: (json['replies_count'] as num?)?.toInt() ?? 0,
      hasLiked: json['has_liked'] == true,
      isOwner: json['is_owner'] == true,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

String formatDebateRelativeTime(DateTime dateTime) {
  final diff = DateTime.now().difference(dateTime.toLocal());
  if (diff.inSeconds < 45) return 'Ahora';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min';
  if (diff.inHours < 24) return '${diff.inHours} h';
  if (diff.inDays < 7) return '${diff.inDays} d';
  final weeks = (diff.inDays / 7).floor();
  if (weeks < 5) return '${weeks} sem';
  return '${dateTime.day}/${dateTime.month}/${dateTime.year}';
}
