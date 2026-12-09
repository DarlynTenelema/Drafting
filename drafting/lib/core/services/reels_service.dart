import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'api_client.dart';
import 'session_service.dart';

class ReelModel {
  final String id;
  final String creatorId;
  final String title;
  final String description;
  final String videoUrl;
  final String thumbnailUrl;
  final int durationSeconds;
  final int width;
  final int height;
  final String orientation;
  final String gameMode;
  final String category;
  final String language;
  final String championName;
  final int likesCount;
  final int commentsCount;
  final int savesCount;
  final int viewsCount;
  final int verifiedViewsCount;
  final double ratingAvg;
  final int ratingCount;
  final int videoRepliesCount;
  final double trendScore;
  final String creatorUsername;
  final String creatorAvatar;
  final bool creatorIsPro;
  final int creatorWeeklyRank;
  final int creatorFollowersCount;
  final String moderationStatus;
  final String moderationReason;
  final int reportsCount;
  final double weightedReportsScore;
  final bool active;
  final bool silencedByReports;
  final bool isBoosted;
  final String ctaPlatform;
  final String ctaUrl;
  bool hasLiked;
  bool hasSaved;
  bool isFollowing;
  int myRating;
  double currentRatingAvg;
  int currentRatingCount;
  int currentVideoReplies;
  int currentLikes;
  int currentComments;
  int currentSaves;
  int currentFollowers;

  ReelModel({
    required this.id,
    required this.creatorId,
    required this.title,
    required this.description,
    required this.videoUrl,
    required this.thumbnailUrl,
    required this.durationSeconds,
    this.width = 0,
    this.height = 0,
    this.orientation = 'portrait',
    required this.gameMode,
    required this.category,
    required this.language,
    required this.championName,
    required this.likesCount,
    required this.commentsCount,
    required this.savesCount,
    required this.viewsCount,
    this.verifiedViewsCount = 0,
    this.ratingAvg = 0.0,
    this.ratingCount = 0,
    this.videoRepliesCount = 0,
    required this.trendScore,
    required this.creatorUsername,
    required this.creatorAvatar,
    this.creatorIsPro = false,
    this.creatorWeeklyRank = 0,
    this.creatorFollowersCount = 0,
    this.moderationStatus = 'approved',
    this.moderationReason = '',
    this.reportsCount = 0,
    this.weightedReportsScore = 0.0,
    this.active = true,
    this.silencedByReports = false,
    this.isBoosted = false,
    this.ctaPlatform = '',
    this.ctaUrl = '',
    this.hasLiked = false,
    this.hasSaved = false,
    this.isFollowing = false,
    this.myRating = 0,
  })  : currentLikes = likesCount,
        currentComments = commentsCount,
        currentSaves = savesCount,
        currentFollowers = creatorFollowersCount,
        currentRatingAvg = ratingAvg,
        currentRatingCount = ratingCount,
        currentVideoReplies = videoRepliesCount;

  factory ReelModel.fromJson(Map<String, dynamic> json) {
    return ReelModel(
      id: json['id']?.toString() ?? '',
      creatorId: json['creator_id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      videoUrl: json['video_url']?.toString() ?? '',
      thumbnailUrl: json['thumbnail_url']?.toString() ?? '',
      durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 15,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      orientation: json['orientation']?.toString() ?? 'portrait',
      gameMode: json['game_mode']?.toString() ?? 'wild_rift',
      category: json['category']?.toString() ?? 'jugadas',
      language: json['language']?.toString() ?? 'universal',
      championName: json['champion_name']?.toString() ?? '',
      likesCount: (json['likes_count'] as num?)?.toInt() ?? 0,
      commentsCount: (json['comments_count'] as num?)?.toInt() ?? 0,
      savesCount: (json['saves_count'] as num?)?.toInt() ?? 0,
      viewsCount: (json['views_count'] as num?)?.toInt() ?? 0,
      verifiedViewsCount: (json['verified_views_count'] as num?)?.toInt() ?? 0,
      ratingAvg: (json['rating_avg'] as num?)?.toDouble() ?? 0.0,
      ratingCount: (json['rating_count'] as num?)?.toInt() ?? 0,
      videoRepliesCount: (json['video_replies_count'] as num?)?.toInt() ?? 0,
      trendScore: (json['trend_score'] as num?)?.toDouble() ?? 0.0,
      creatorUsername: json['creator_username']?.toString() ?? 'Invocador',
      creatorAvatar: json['creator_avatar']?.toString() ?? '',
      creatorIsPro: json['creator_is_pro'] == true,
      creatorWeeklyRank: (json['creator_weekly_rank'] as num?)?.toInt() ?? 0,
      creatorFollowersCount: (json['creator_followers_count'] as num?)?.toInt() ?? 0,
      moderationStatus: json['moderation_status']?.toString() ?? 'approved',
      moderationReason: json['moderation_reason']?.toString() ?? '',
      reportsCount: (json['reports_count'] as num?)?.toInt() ?? 0,
      weightedReportsScore: (json['weighted_reports_score'] as num?)?.toDouble() ?? 0.0,
      active: json['active'] != false,
      silencedByReports: json['silenced_by_reports'] == true,
      isBoosted: json['is_boosted'] == true,
      ctaPlatform: json['cta_platform']?.toString() ?? '',
      ctaUrl: json['cta_url']?.toString() ?? '',
      hasLiked: json['has_liked'] == true,
      hasSaved: json['has_saved'] == true,
      isFollowing: json['is_following'] == true,
      myRating: (json['my_rating'] as num?)?.toInt() ?? 0,
    );
  }

  bool get isLandscape {
    if (width > 0 && height > 0) {
      return width > height * 1.05;
    }
    return orientation.toLowerCase() == 'landscape';
  }

  bool get hasSocialCta => ctaUrl.trim().isNotEmpty;

  String get ctaButtonLabel {
    switch (ctaPlatform.toLowerCase()) {
      case 'tiktok':
        return 'Seguir en TikTok';
      case 'twitch':
        return 'Seguir en Twitch';
      case 'kick':
        return 'Seguir en Kick';
      case 'youtube':
        return 'Seguir en YouTube';
      default:
        return 'Visitar canal';
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'creator_id': creatorId,
      'title': title,
      'description': description,
      'video_url': videoUrl,
      'thumbnail_url': thumbnailUrl,
      'duration_seconds': durationSeconds,
      'width': width,
      'height': height,
      'orientation': orientation,
      'game_mode': gameMode,
      'category': category,
      'language': language,
      'champion_name': championName,
      'likes_count': currentLikes,
      'comments_count': currentComments,
      'saves_count': currentSaves,
      'views_count': viewsCount,
      'verified_views_count': verifiedViewsCount,
      'trend_score': trendScore,
      'creator_username': creatorUsername,
      'creator_avatar': creatorAvatar,
      'creator_is_pro': creatorIsPro,
      'creator_followers_count': currentFollowers,
      'moderation_status': moderationStatus,
      'is_boosted': isBoosted,
      'cta_platform': ctaPlatform,
      'cta_url': ctaUrl,
      'has_liked': hasLiked,
      'has_saved': hasSaved,
      'is_following': isFollowing,
    };
  }
}

class ReelCommentModel {
  final String id;
  final String reelId;
  final String userId;
  final String? parentId;
  final String replyToUsername;
  final String username;
  final String profilePic;
  final bool isPro;
  final int authorRating;
  final int weeklyRank;
  final String content;
  final DateTime createdAt;

  ReelCommentModel({
    required this.id,
    required this.reelId,
    required this.userId,
    this.parentId,
    this.replyToUsername = '',
    required this.username,
    required this.profilePic,
    this.isPro = false,
    this.authorRating = 0,
    this.weeklyRank = 0,
    required this.content,
    required this.createdAt,
  });

  factory ReelCommentModel.fromJson(Map<String, dynamic> json) {
    DateTime parsedDate;
    try {
      parsedDate = DateTime.parse(json['created_at'].toString());
    } catch (_) {
      parsedDate = DateTime.now();
    }

    final rawParent = json['parent_id']?.toString().trim();
    return ReelCommentModel(
      id: json['id']?.toString() ?? '',
      reelId: json['reel_id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      parentId: (rawParent != null && rawParent.isNotEmpty) ? rawParent : null,
      replyToUsername: json['reply_to_username']?.toString() ?? '',
      username: json['username']?.toString() ?? 'Invocador',
      profilePic: json['profile_pic']?.toString() ?? '',
      isPro: json['is_pro'] == true,
      authorRating: (json['author_rating'] as num?)?.toInt() ?? 0,
      weeklyRank: (json['weekly_rank'] as num?)?.toInt() ?? 0,
      content: json['content']?.toString() ?? '',
      createdAt: parsedDate,
    );
  }
}

class UserReelsStats {
  final int totalReels;
  final int totalViews;
  final int totalVerifiedViews;
  final int lifetimeVerifiedViews;
  final int totalLikes;
  final int totalComments;
  final int totalSaves;
  final int followersCount;
  final int followingCount;
  final double estimatedEarningsUsd;
  final double pendingPayoutUsd;
  final double paidOutUsd;
  final double availableBalanceUsd;
  final double minPayoutUsd;
  final bool canWithdraw;

  UserReelsStats({
    required this.totalReels,
    required this.totalViews,
    this.totalVerifiedViews = 0,
    this.lifetimeVerifiedViews = 0,
    required this.totalLikes,
    required this.totalComments,
    required this.totalSaves,
    this.followersCount = 0,
    this.followingCount = 0,
    this.estimatedEarningsUsd = 0.0,
    this.pendingPayoutUsd = 0.0,
    this.paidOutUsd = 0.0,
    this.availableBalanceUsd = 0.0,
    this.minPayoutUsd = 100.0,
    this.canWithdraw = false,
  });

  factory UserReelsStats.fromJson(Map<String, dynamic> json) {
    final est = (json['estimated_earnings_usd'] as num?)?.toDouble() ?? 0.0;
    return UserReelsStats(
      totalReels: (json['total_reels'] as num?)?.toInt() ?? 0,
      totalViews: (json['total_views'] as num?)?.toInt() ?? 0,
      totalVerifiedViews: (json['total_verified_views'] as num?)?.toInt() ?? 0,
      lifetimeVerifiedViews: (json['lifetime_verified_views'] as num?)?.toInt() ??
          (json['total_verified_views'] as num?)?.toInt() ??
          0,
      totalLikes: (json['total_likes'] as num?)?.toInt() ?? 0,
      totalComments: (json['total_comments'] as num?)?.toInt() ?? 0,
      totalSaves: (json['total_saves'] as num?)?.toInt() ?? 0,
      followersCount: (json['followers_count'] as num?)?.toInt() ?? 0,
      followingCount: (json['following_count'] as num?)?.toInt() ?? 0,
      estimatedEarningsUsd: est,
      pendingPayoutUsd: (json['pending_payout_usd'] as num?)?.toDouble() ?? 0.0,
      paidOutUsd: (json['paid_out_usd'] as num?)?.toDouble() ?? 0.0,
      availableBalanceUsd: (json['available_balance_usd'] as num?)?.toDouble() ?? est,
      minPayoutUsd: (json['min_payout_usd'] as num?)?.toDouble() ?? 100.0,
      canWithdraw: json['can_withdraw'] == true,
    );
  }
}

class CreatorSocialProfile {
  final String id;
  final String username;
  final String profilePic;
  final String bio;
  final String twitchUrl;
  final String tiktokUrl;
  final String facebookUrl;
  final String youtubeUrl;
  final String instagramUrl;
  final String kickUrl;
  final bool isPro;
  final bool isFollowing;

  const CreatorSocialProfile({
    this.id = '',
    this.username = 'Invocador',
    this.profilePic = '',
    this.bio = '',
    this.twitchUrl = '',
    this.tiktokUrl = '',
    this.facebookUrl = '',
    this.youtubeUrl = '',
    this.instagramUrl = '',
    this.kickUrl = '',
    this.isPro = false,
    this.isFollowing = false,
  });

  factory CreatorSocialProfile.fromJson(Map<String, dynamic> json) {
    return CreatorSocialProfile(
      id: json['id']?.toString() ?? '',
      username: json['username']?.toString() ?? 'Invocador',
      profilePic: json['profile_pic']?.toString() ?? '',
      bio: json['bio']?.toString() ?? '',
      twitchUrl: json['twitch_url']?.toString() ?? '',
      tiktokUrl: json['tiktok_url']?.toString() ?? '',
      facebookUrl: json['facebook_url']?.toString() ?? '',
      youtubeUrl: json['youtube_url']?.toString() ?? '',
      instagramUrl: json['instagram_url']?.toString() ?? '',
      kickUrl: json['kick_url']?.toString() ?? '',
      isPro: json['is_pro'] == true,
      isFollowing: json['is_following'] == true,
    );
  }

  bool get hasAnySocialLink =>
      twitchUrl.isNotEmpty ||
      tiktokUrl.isNotEmpty ||
      facebookUrl.isNotEmpty ||
      youtubeUrl.isNotEmpty ||
      instagramUrl.isNotEmpty ||
      kickUrl.isNotEmpty;
}

class CreatorPayoutModel {
  final String id;
  final double amountUsd;
  final int verifiedViewsSnapshot;
  final String payoutMethod;
  final String payoutDestination;
  final String status;
  final String adminNotes;
  final DateTime createdAt;

  const CreatorPayoutModel({
    required this.id,
    required this.amountUsd,
    required this.verifiedViewsSnapshot,
    required this.payoutMethod,
    required this.payoutDestination,
    required this.status,
    required this.adminNotes,
    required this.createdAt,
  });

  factory CreatorPayoutModel.fromJson(Map<String, dynamic> json) {
    DateTime created;
    try {
      created = DateTime.parse(json['created_at'].toString());
    } catch (_) {
      created = DateTime.now();
    }
    return CreatorPayoutModel(
      id: json['id']?.toString() ?? '',
      amountUsd: (json['amount_usd'] as num?)?.toDouble() ?? 0.0,
      verifiedViewsSnapshot: (json['verified_views_snapshot'] as num?)?.toInt() ?? 0,
      payoutMethod: json['payout_method']?.toString() ?? 'paypal',
      payoutDestination: json['payout_destination']?.toString() ?? '',
      status: json['status']?.toString() ?? 'pending',
      adminNotes: json['admin_notes']?.toString() ?? '',
      createdAt: created,
    );
  }
}

class BlockedUserModel {
  final String id;
  final String username;
  final String profilePic;
  final DateTime? blockedAt;

  const BlockedUserModel({
    required this.id,
    required this.username,
    required this.profilePic,
    this.blockedAt,
  });

  factory BlockedUserModel.fromJson(Map<String, dynamic> json) {
    DateTime? parsed;
    if (json['blocked_at'] != null) {
      parsed = DateTime.tryParse(json['blocked_at'].toString());
    }
    return BlockedUserModel(
      id: json['id']?.toString() ?? '',
      username: json['username']?.toString() ?? 'Invocador',
      profilePic: json['profile_pic']?.toString() ?? '',
      blockedAt: parsed,
    );
  }
}

class AdminPayoutModel {
  final String id;
  final String userId;
  final String username;
  final String userEmail;
  final double amountUsd;
  final int verifiedViewsSnapshot;
  final String payoutMethod;
  final String payoutDestination;
  final String status;
  final String adminNotes;
  final DateTime createdAt;

  const AdminPayoutModel({
    required this.id,
    required this.userId,
    required this.username,
    required this.userEmail,
    required this.amountUsd,
    required this.verifiedViewsSnapshot,
    required this.payoutMethod,
    required this.payoutDestination,
    required this.status,
    required this.adminNotes,
    required this.createdAt,
  });

  factory AdminPayoutModel.fromJson(Map<String, dynamic> json) {
    final userMap = json['user'] is Map<String, dynamic>
        ? json['user'] as Map<String, dynamic>
        : <String, dynamic>{};
    DateTime created;
    try {
      created = DateTime.parse(json['created_at'].toString());
    } catch (_) {
      created = DateTime.now();
    }
    return AdminPayoutModel(
      id: json['id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      username: userMap['username']?.toString() ?? 'Invocador',
      userEmail: userMap['email']?.toString() ?? '',
      amountUsd: (json['amount_usd'] as num?)?.toDouble() ?? 0.0,
      verifiedViewsSnapshot: (json['verified_views_snapshot'] as num?)?.toInt() ?? 0,
      payoutMethod: json['payout_method']?.toString() ?? 'paypal',
      payoutDestination: json['payout_destination']?.toString() ?? '',
      status: json['status']?.toString() ?? 'pending',
      adminNotes: json['admin_notes']?.toString() ?? '',
      createdAt: created,
    );
  }
}

class ReelsFeedPage {
  final List<ReelModel> reels;
  final String? nextCursor;
  final bool feedExhausted;
  final String? seed;

  const ReelsFeedPage({
    required this.reels,
    this.nextCursor,
    this.feedExhausted = false,
    this.seed,
  });
}

class CreatorReelsProfile {
  final String id;
  final String username;
  final String profilePic;
  final CreatorSocialProfile social;
  final UserReelsStats? stats;
  final List<ReelModel> reels;

  const CreatorReelsProfile({
    required this.id,
    required this.username,
    required this.profilePic,
    this.social = const CreatorSocialProfile(),
    this.stats,
    required this.reels,
  });
}

class ReelsService {
  ReelsService._();

  static String _extractError(http.Response resp, String fallback) {
    try {
      final data = jsonDecode(resp.body);
      if (data is Map && data['error'] != null && data['error'].toString().isNotEmpty) {
        return data['error'].toString();
      }
    } catch (_) {}
    return fallback;
  }

  static Future<ReelsFeedPage> getFeedPage({
    String? lang,
    String? category,
    String? gameMode,
    String? cursor,
    String? seed,
    List<String>? excludeIds,
    int limit = 10,
  }) async {
    final cleanedExcludes = excludeIds
        ?.map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(150)
        .toList();

    final queryParams = <String, String>{
      'limit': limit.toString(),
      if (lang != null && lang.isNotEmpty) 'lang': lang,
      if (category != null && category.isNotEmpty) 'category': category,
      if (gameMode != null && gameMode.isNotEmpty) 'game_mode': gameMode,
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      if (seed != null && seed.isNotEmpty) 'seed': seed,
      if (cleanedExcludes != null && cleanedExcludes.isNotEmpty)
        'exclude_ids': cleanedExcludes.join(','),
    };

    final uri = AppConfig.apiUri('/reels/feed').replace(queryParameters: queryParams);
    final token = await SessionService.getSessionToken();
    final headers = <String, String>{
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };

    final resp = await http.get(uri, headers: headers);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final list = (data['reels'] as List?) ?? [];
      final rawCursor = data['next_cursor']?.toString();
      final rawSeed = data['seed']?.toString();
      return ReelsFeedPage(
        reels: list.map((item) => ReelModel.fromJson(item as Map<String, dynamic>)).toList(),
        nextCursor: (rawCursor != null && rawCursor.isNotEmpty) ? rawCursor : null,
        feedExhausted: data['feed_exhausted'] == true,
        seed: (rawSeed != null && rawSeed.isNotEmpty) ? rawSeed : seed,
      );
    }
    throw ApiException(_extractError(resp, 'Error al cargar el feed'));
  }

  static Future<List<ReelModel>> getFeed({
    String? lang,
    String? category,
    String? gameMode,
    String? cursor,
    String? seed,
    List<String>? excludeIds,
    int limit = 10,
  }) async {
    final page = await getFeedPage(
      lang: lang,
      category: category,
      gameMode: gameMode,
      cursor: cursor,
      seed: seed,
      excludeIds: excludeIds,
      limit: limit,
    );
    return page.reels;
  }

  static Future<CreatorReelsProfile?> getUserProfile(String userId) async {
    final token = await SessionService.getSessionToken();
    final headers = <String, String>{
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
    final resp = await http.get(AppConfig.apiUri('/reels/users/$userId'), headers: headers);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final userMap = (data['user'] as Map<String, dynamic>?) ?? {};
      final list = (data['reels'] as List?) ?? [];
      final stats = data['stats'] is Map<String, dynamic>
          ? UserReelsStats.fromJson(data['stats'] as Map<String, dynamic>)
          : null;
      final social = CreatorSocialProfile.fromJson(userMap);
      return CreatorReelsProfile(
        id: social.id.isNotEmpty ? social.id : userId,
        username: social.username,
        profilePic: social.profilePic,
        social: social,
        stats: stats,
        reels: list.map((item) => ReelModel.fromJson(item as Map<String, dynamic>)).toList(),
      );
    }
    return null;
  }

  static Future<Map<String, dynamic>> toggleFollow(String userId) async {
    final resp = await ApiClient.post('/reels/users/$userId/follow', authenticated: true);
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException(_extractError(resp, 'No se pudo actualizar el seguimiento'));
  }

  static Future<CreatorSocialProfile> updateCreatorProfile({
    String? bio,
    String? twitchUrl,
    String? tiktokUrl,
    String? youtubeUrl,
    String? instagramUrl,
    String? kickUrl,
  }) async {
    final body = <String, dynamic>{};
    if (bio != null) body['bio'] = bio;
    if (twitchUrl != null) body['twitch_url'] = twitchUrl;
    if (tiktokUrl != null) body['tiktok_url'] = tiktokUrl;
    if (youtubeUrl != null) body['youtube_url'] = youtubeUrl;
    if (instagramUrl != null) body['instagram_url'] = instagramUrl;
    if (kickUrl != null) body['kick_url'] = kickUrl;

    final resp = await ApiClient.put('/auth/me', authenticated: true, body: body);
    if (resp.statusCode == 200) {
      return CreatorSocialProfile.fromJson(jsonDecode(resp.body) as Map<String, dynamic>);
    }
    throw ApiException(_extractError(resp, 'No se pudo actualizar tu perfil'));
  }

  static Future<List<CreatorPayoutModel>> getMyPayouts() async {
    final resp = await ApiClient.get('/reels/me/payouts', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final list = (data['payouts'] as List?) ?? [];
      return list.map((item) => CreatorPayoutModel.fromJson(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  static Future<String> requestPayout({
    required String payoutMethod,
    required String payoutDestination,
  }) async {
    final resp = await ApiClient.post(
      '/reels/me/payouts',
      authenticated: true,
      body: {
        'payout_method': payoutMethod,
        'payout_destination': payoutDestination,
      },
    );
    if (resp.statusCode == 201 || resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return data['message']?.toString() ?? 'Solicitud de retiro enviada';
    }
    throw ApiException(_extractError(resp, 'No se pudo solicitar el retiro'));
  }

  static Future<Map<String, dynamic>> toggleLike(String reelId) async {
    final resp = await ApiClient.post('/reels/$reelId/like', authenticated: true);
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException(_extractError(resp, 'No se pudo procesar el me gusta'));
  }

  static Future<Map<String, dynamic>> toggleSave(String reelId) async {
    final resp = await ApiClient.post('/reels/$reelId/save', authenticated: true);
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException(_extractError(resp, 'No se pudo guardar el video'));
  }

  /// Inicia una sesión de reproducción y devuelve el token firmado anti-bot del servidor.
  static Future<String?> startViewSession(String reelId) async {
    try {
      final token = await SessionService.getSessionToken();
      final headers = <String, String>{
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      };
      final resp = await http.post(AppConfig.apiUri('/reels/$reelId/view/start'), headers: headers);
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['view_token']?.toString();
      }
    } catch (_) {}
    return null;
  }

  /// Registra una vista única (verificada si alcanzó >=90% del video con token firmado válido).
  static Future<void> recordView(
    String reelId, {
    String? viewToken,
    int watchedSeconds = 0,
    int watchedPercent = 0,
  }) async {
    try {
      final token = await SessionService.getSessionToken();
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      };
      await http.post(
        AppConfig.apiUri('/reels/$reelId/view'),
        headers: headers,
        body: jsonEncode({
          'view_token': viewToken ?? '',
          'watched_seconds': watchedSeconds,
          'watched_percent': watchedPercent,
        }),
      );
    } catch (_) {}
  }

  /// Reporta un reel por contenido inapropiado o baja calidad.
  static Future<String> reportReel(
    String reelId, {
    required String reason,
    String details = '',
  }) async {
    final resp = await ApiClient.post(
      '/reels/$reelId/report',
      authenticated: true,
      body: {
        'reason': reason,
        'details': details,
      },
    );
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body);
      return data['message']?.toString() ?? 'Reporte enviado';
    }
    throw ApiException(_extractError(resp, 'No se pudo enviar el reporte'));
  }

  /// Bloquea o desbloquea a un creador para ocultar inmediatamente todos sus videos y comentarios (Play Store UGC).
  static Future<Map<String, dynamic>> toggleBlockUser(String userId) async {
    final resp = await ApiClient.post(
      '/reels/users/$userId/block',
      authenticated: true,
    );
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException(_extractError(resp, 'No se pudo bloquear al usuario'));
  }

  static Future<List<ReelCommentModel>> getComments(String reelId) async {
    final resp = await ApiClient.get('/reels/$reelId/comments');
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body);
      final list = (data['comments'] as List?) ?? [];
      return list.map((item) => ReelCommentModel.fromJson(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  static Future<ReelCommentModel> addComment(
    String reelId,
    String content, {
    String? parentId,
  }) async {
    final body = <String, dynamic>{'content': content};
    if (parentId != null && parentId.trim().isNotEmpty) {
      body['parent_id'] = parentId.trim();
    }
    final resp = await ApiClient.post(
      '/reels/$reelId/comments',
      authenticated: true,
      body: body,
    );
    if (resp.statusCode == 201) {
      return ReelCommentModel.fromJson(jsonDecode(resp.body));
    }
    throw ApiException(_extractError(resp, 'Error al publicar comentario'));
  }

  static Future<void> deleteComment(String commentId) async {
    final resp = await ApiClient.delete('/reels/comments/$commentId', authenticated: true);
    if (resp.statusCode != 200) {
      throw ApiException(_extractError(resp, 'No se pudo eliminar el comentario'));
    }
  }

  static Future<Map<String, dynamic>> reportComment(
    String commentId, {
    String reason = 'harassment_hate',
  }) async {
    final resp = await ApiClient.post(
      '/reels/comments/$commentId/report',
      authenticated: true,
      body: {'reason': reason},
    );
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException(_extractError(resp, 'No se pudo reportar el comentario'));
  }

  /// Sube el video comprimido a 720p usando URL prefirmada directa a R2/S3 (cero RAM en el servidor Go)
  /// con fallback automático a multipart si el backend está en modo almacenamiento local.
  static Future<Map<String, dynamic>> uploadMedia({
    required File videoFile,
    File? thumbnailFile,
    required int durationSeconds,
  }) async {
    final fileSizeBytes = await videoFile.length();
    final filename = videoFile.path.split(Platform.pathSeparator).last;

    // 1. Solicitar URL prefirmada y validar límite diario (2/día) y tamaño (<=15MB) antes de transferir bytes
    final presignResp = await ApiClient.post(
      '/reels/presign-upload',
      authenticated: true,
      body: {
        'filename': filename,
        'content_type': 'video/mp4',
        'file_size_bytes': fileSizeBytes,
        'duration_seconds': durationSeconds,
        'include_thumb': thumbnailFile != null,
      },
    );

    if (presignResp.statusCode != 200) {
      throw ApiException(_extractError(presignResp, 'No se pudo autorizar la subida del video'));
    }

    final presignData = jsonDecode(presignResp.body) as Map<String, dynamic>;
    if (presignData['use_direct_upload'] == true && presignData['video'] is Map) {
      final videoInfo = presignData['video'] as Map<String, dynamic>;
      final uploadUrl = videoInfo['upload_url']?.toString() ?? '';
      final videoKey = videoInfo['object_key']?.toString() ?? '';
      final publicUrl = videoInfo['public_url']?.toString() ?? '';

      final videoBytes = await videoFile.readAsBytes();
      final putResp = await http.put(
        Uri.parse(uploadUrl),
        headers: {'Content-Type': 'video/mp4'},
        body: videoBytes,
      );
      if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
        throw ApiException('Error subiendo el video al almacenamiento (${putResp.statusCode})');
      }

      String thumbPublicUrl = '';
      if (thumbnailFile != null && presignData['thumbnail'] is Map) {
        final thumbInfo = presignData['thumbnail'] as Map<String, dynamic>;
        final thumbUploadUrl = thumbInfo['upload_url']?.toString() ?? '';
        if (thumbUploadUrl.isNotEmpty) {
          final thumbBytes = await thumbnailFile.readAsBytes();
          final thumbPut = await http.put(
            Uri.parse(thumbUploadUrl),
            headers: {'Content-Type': 'image/jpeg'},
            body: thumbBytes,
          );
          if (thumbPut.statusCode >= 200 && thumbPut.statusCode < 300) {
            thumbPublicUrl = thumbInfo['public_url']?.toString() ?? '';
          }
        }
      }

      return {
        'video_url': publicUrl,
        'video_key': videoKey,
        'thumbnail_url': thumbPublicUrl,
        'file_size_bytes': fileSizeBytes,
      };
    }

    // 2. Fallback multipart para desarrollo local sin R2/S3
    final token = await SessionService.getSessionToken();
    final request = http.MultipartRequest('POST', AppConfig.apiUri('/reels/upload'));

    if (token != null && token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $token';
    }

    request.files.add(await http.MultipartFile.fromPath('video', videoFile.path));
    if (thumbnailFile != null) {
      request.files.add(await http.MultipartFile.fromPath('thumbnail', thumbnailFile.path));
    }

    final streamedResp = await request.send();
    final resp = await http.Response.fromStream(streamedResp);

    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return {
        'video_url': data['video_url']?.toString() ?? '',
        'video_key': data['video_key']?.toString() ?? '',
        'thumbnail_url': data['thumbnail_url']?.toString() ?? '',
        'file_size_bytes': (data['file_size_bytes'] as num?)?.toInt() ?? fileSizeBytes,
      };
    }
    throw ApiException(_extractError(resp, 'Error al subir archivos multimedia'));
  }

  static Future<ReelModel> createReel(Map<String, dynamic> data) async {
    final resp = await ApiClient.post('/reels', authenticated: true, body: data);
    if (resp.statusCode == 201) {
      return ReelModel.fromJson(jsonDecode(resp.body));
    }
    throw ApiException(_extractError(resp, 'Error al publicar el reel'));
  }

  static Future<Map<String, dynamic>> getMyUploadedReels({String query = ''}) async {
    final trimmed = query.trim();
    final path = trimmed.isEmpty
        ? '/reels/me/uploaded'
        : '/reels/me/uploaded?q=${Uri.encodeQueryComponent(trimmed)}';
    final resp = await ApiClient.get(path, authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body);
      final list = (data['reels'] as List?) ?? [];
      final stats = data['stats'] != null ? UserReelsStats.fromJson(data['stats']) : null;
      final user = data['user'] is Map<String, dynamic>
          ? CreatorSocialProfile.fromJson(data['user'] as Map<String, dynamic>)
          : null;
      return {
        'user': user,
        'stats': stats,
        'reels': list.map((item) => ReelModel.fromJson(item as Map<String, dynamic>)).toList(),
      };
    }
    return {'user': null, 'stats': null, 'reels': <ReelModel>[]};
  }

  static Future<List<ReelModel>> getMyLikedReels() async {
    final resp = await ApiClient.get('/reels/me/liked', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body);
      final list = (data['reels'] as List?) ?? [];
      return list.map((item) => ReelModel.fromJson(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  static Future<List<ReelModel>> getMySavedReels() async {
    final resp = await ApiClient.get('/reels/me/saved', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body);
      final list = (data['reels'] as List?) ?? [];
      return list.map((item) => ReelModel.fromJson(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  static Future<void> deleteReel(String reelId) async {
    final resp = await ApiClient.delete('/reels/$reelId', authenticated: true);
    if (resp.statusCode != 200) {
      throw ApiException(_extractError(resp, 'Error al eliminar el video'));
    }
  }

  /// Lista los usuarios bloqueados por el usuario autenticado.
  static Future<List<BlockedUserModel>> getBlockedUsers() async {
    final resp = await ApiClient.get('/reels/me/blocked', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final list = (data['blocked_users'] as List?) ?? [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(BlockedUserModel.fromJson)
          .toList();
    }
    throw ApiException(_extractError(resp, 'No se pudo cargar la lista de bloqueados'));
  }

  // ============================================================================
  // ENDPOINTS EXCLUSIVOS DE ADMINISTRADOR (protegidos en backend con 403)
  // ============================================================================

  static Future<List<ReelModel>> adminGetReportedReels() async {
    final resp = await ApiClient.get('/reels/admin/reported', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final list = (data['reels'] as List?) ?? [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(ReelModel.fromJson)
          .toList();
    }
    throw ApiException(_extractError(resp, 'Acceso denegado o error cargando moderación'));
  }

  static Future<void> adminModerateReel(String reelId, String action) async {
    final resp = await ApiClient.post(
      '/reels/admin/$reelId/moderate',
      authenticated: true,
      body: {'action': action},
    );
    if (resp.statusCode != 200) {
      throw ApiException(_extractError(resp, 'No se pudo aplicar la acción de moderación'));
    }
  }

  static Future<List<AdminPayoutModel>> adminGetPayouts() async {
    final resp = await ApiClient.get('/reels/admin/payouts', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final list = (data['payouts'] as List?) ?? [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(AdminPayoutModel.fromJson)
          .toList();
    }
    throw ApiException(_extractError(resp, 'Acceso denegado o error cargando retiros'));
  }

  static Future<void> adminReviewPayout(
    String payoutId,
    String status, {
    String adminNotes = '',
  }) async {
    final resp = await ApiClient.post(
      '/reels/admin/payouts/$payoutId/review',
      authenticated: true,
      body: {
        'status': status,
        'admin_notes': adminNotes,
      },
    );
    if (resp.statusCode != 200) {
      throw ApiException(_extractError(resp, 'No se pudo actualizar la solicitud de retiro'));
    }
  }

  // ============================================================================
  // NOTIFICACIONES INTELIGENTES DE INTERACCIONES EN BRIEF (ESTILO TIKTOK)
  // ============================================================================

  static Future<ReelNotificationsPage> getMyNotifications() async {
    final resp = await ApiClient.get('/reels/me/notifications', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final rawList = (data['notifications'] as List?) ?? [];
      final items = rawList
          .whereType<Map<String, dynamic>>()
          .map(ReelNotificationModel.fromJson)
          .toList();
      final unread = (data['unread_count'] as num?)?.toInt() ?? 0;
      return ReelNotificationsPage(unreadCount: unread, notifications: items);
    }
    throw ApiException(_extractError(resp, 'No se pudieron cargar las notificaciones'));
  }

  static Future<int> markNotificationsRead({String? notificationId}) async {
    final body = <String, dynamic>{};
    if (notificationId != null && notificationId.trim().isNotEmpty) {
      body['notification_id'] = notificationId.trim();
    }
    final resp = await ApiClient.post(
      '/reels/me/notifications/read',
      authenticated: true,
      body: body,
    );
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return (data['unread_count'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  static Future<ReelModel?> getReelById(String reelId) async {
    final resp = await ApiClient.get('/reels/$reelId', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['reel'] is Map<String, dynamic>) {
        return ReelModel.fromJson(data['reel'] as Map<String, dynamic>);
      }
      return ReelModel.fromJson(data);
    }
    return null;
  }

  // ============================================================================
  // CALIFICACIÓN INTERACTIVA (1-100%), RANKING SEMANAL Y DUELOS (VIDEO REPLIES)
  // ============================================================================

  static Future<Map<String, dynamic>> rateReel(String reelId, int score) async {
    final resp = await ApiClient.post(
      '/reels/$reelId/rate',
      authenticated: true,
      body: {'score': score.clamp(1, 100)},
    );
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException(_extractError(resp, 'No se pudo guardar tu calificación'));
  }

  static Future<WeeklyLeaderboardModel> getWeeklyLeaderboard() async {
    final resp = await ApiClient.get('/reels/leaderboard/weekly', authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final topReels = ((data['top_reels'] as List?) ?? [])
          .whereType<Map<String, dynamic>>()
          .map(ReelModel.fromJson)
          .toList();
      final topCreators = ((data['top_creators'] as List?) ?? [])
          .whereType<Map<String, dynamic>>()
          .map(WeeklyCreatorRankModel.fromJson)
          .toList();
      return WeeklyLeaderboardModel(
        topReels: topReels,
        topCreators: topCreators,
      );
    }
    throw ApiException(_extractError(resp, 'No se pudo cargar el ranking semanal'));
  }

  static Future<List<ReelVideoReplyModel>> getVideoReplies(
    String parentReelId, {
    String query = '',
  }) async {
    final trimmed = query.trim();
    final path = trimmed.isEmpty
        ? '/reels/$parentReelId/video-replies'
        : '/reels/$parentReelId/video-replies?q=${Uri.encodeQueryComponent(trimmed)}';
    final resp = await ApiClient.get(path, authenticated: true);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final list = (data['replies'] as List?) ?? [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(ReelVideoReplyModel.fromJson)
          .toList();
    }
    throw ApiException(_extractError(resp, 'No se pudieron cargar las respuestas en video'));
  }

  static Future<ReelVideoReplyModel> createVideoReply(
    String parentReelId,
    String replyReelId, {
    String caption = '',
  }) async {
    final resp = await ApiClient.post(
      '/reels/$parentReelId/video-replies',
      authenticated: true,
      body: {
        'reply_reel_id': replyReelId,
        'caption': caption.trim(),
      },
    );
    if (resp.statusCode == 201 || resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return ReelVideoReplyModel.fromJson(
        (data['reply'] as Map<String, dynamic>?) ?? data,
      );
    }
    throw ApiException(_extractError(resp, 'No se pudo publicar tu duelo en video'));
  }

  static Future<void> deleteVideoReply(String parentReelId, String replyReelId) async {
    final resp = await ApiClient.delete(
      '/reels/$parentReelId/video-replies/$replyReelId',
      authenticated: true,
    );
    if (resp.statusCode != 200) {
      throw ApiException(_extractError(resp, 'No se pudo eliminar la respuesta en video'));
    }
  }
}

class WeeklyCreatorRankModel {
  final int rank;
  final String userId;
  final String username;
  final String profilePic;
  final bool isPro;
  final double weeklyScore;
  final int totalViews;
  final int totalLikes;
  final int reelsCount;
  final double avgRating;

  const WeeklyCreatorRankModel({
    required this.rank,
    required this.userId,
    required this.username,
    required this.profilePic,
    required this.isPro,
    required this.weeklyScore,
    required this.totalViews,
    required this.totalLikes,
    required this.reelsCount,
    required this.avgRating,
  });

  factory WeeklyCreatorRankModel.fromJson(Map<String, dynamic> json) {
    return WeeklyCreatorRankModel(
      rank: (json['rank'] as num?)?.toInt() ?? 0,
      userId: json['user_id']?.toString() ?? '',
      username: json['username']?.toString() ?? 'Invocador',
      profilePic: json['profile_pic']?.toString() ?? '',
      isPro: json['is_pro'] == true,
      weeklyScore: (json['weekly_score'] as num?)?.toDouble() ?? 0.0,
      totalViews: (json['total_views'] as num?)?.toInt() ?? 0,
      totalLikes: (json['total_likes'] as num?)?.toInt() ?? 0,
      reelsCount: (json['reels_count'] as num?)?.toInt() ?? 0,
      avgRating: (json['avg_rating'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class WeeklyLeaderboardModel {
  final List<ReelModel> topReels;
  final List<WeeklyCreatorRankModel> topCreators;

  const WeeklyLeaderboardModel({
    required this.topReels,
    required this.topCreators,
  });
}

class ReelVideoReplyModel {
  final String id;
  final String parentReelId;
  final String replyReelId;
  final String userId;
  final String caption;
  final DateTime createdAt;
  final ReelModel? replyReel;

  const ReelVideoReplyModel({
    required this.id,
    required this.parentReelId,
    required this.replyReelId,
    required this.userId,
    required this.caption,
    required this.createdAt,
    this.replyReel,
  });

  factory ReelVideoReplyModel.fromJson(Map<String, dynamic> json) {
    DateTime parsed;
    try {
      parsed = DateTime.parse(json['created_at'].toString()).toLocal();
    } catch (_) {
      parsed = DateTime.now();
    }
    return ReelVideoReplyModel(
      id: json['id']?.toString() ?? '',
      parentReelId: json['parent_reel_id']?.toString() ?? '',
      replyReelId: json['reply_reel_id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      caption: json['caption']?.toString() ?? '',
      createdAt: parsed,
      replyReel: json['reply_reel'] is Map<String, dynamic>
          ? ReelModel.fromJson(json['reply_reel'] as Map<String, dynamic>)
          : null,
    );
  }
}

class ReelNotificationsPage {
  final int unreadCount;
  final List<ReelNotificationModel> notifications;

  const ReelNotificationsPage({
    required this.unreadCount,
    required this.notifications,
  });
}

class ReelNotificationModel {
  final String id;
  final String recipientId;
  final String actorId;
  final String type; // like, save, comment, reply, follow, milestone
  final String reelId;
  final String commentId;
  final String snippet;
  final int aggregatedCount;
  bool isRead;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String actorUsername;
  final String actorAvatar;
  final bool actorIsPro;
  final String reelTitle;
  final String reelThumbnail;

  ReelNotificationModel({
    required this.id,
    required this.recipientId,
    required this.actorId,
    required this.type,
    required this.reelId,
    required this.commentId,
    required this.snippet,
    required this.aggregatedCount,
    required this.isRead,
    required this.createdAt,
    required this.updatedAt,
    required this.actorUsername,
    required this.actorAvatar,
    required this.actorIsPro,
    required this.reelTitle,
    required this.reelThumbnail,
  });

  factory ReelNotificationModel.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic raw) {
      try {
        return DateTime.parse(raw.toString()).toLocal();
      } catch (_) {
        return DateTime.now();
      }
    }

    return ReelNotificationModel(
      id: json['id']?.toString() ?? '',
      recipientId: json['recipient_id']?.toString() ?? '',
      actorId: json['actor_id']?.toString() ?? '',
      type: json['type']?.toString() ?? 'like',
      reelId: json['reel_id']?.toString() ?? '',
      commentId: json['comment_id']?.toString() ?? '',
      snippet: json['snippet']?.toString() ?? '',
      aggregatedCount: (json['aggregated_count'] as num?)?.toInt() ?? 1,
      isRead: json['is_read'] == true,
      createdAt: parseDate(json['created_at']),
      updatedAt: parseDate(json['updated_at'] ?? json['created_at']),
      actorUsername: json['actor_username']?.toString() ?? '',
      actorAvatar: json['actor_avatar']?.toString() ?? '',
      actorIsPro: json['actor_is_pro'] == true,
      reelTitle: json['reel_title']?.toString() ?? '',
      reelThumbnail: json['reel_thumbnail']?.toString() ?? '',
    );
  }
}
