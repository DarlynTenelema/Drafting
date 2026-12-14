import 'dart:convert';
import '../models/debate_models.dart';
import 'api_client.dart';
import 'session_service.dart';

class DebatesFeedResult {
  final List<DebatePost> posts;
  final bool hasMore;

  const DebatesFeedResult({
    required this.posts,
    required this.hasMore,
  });
}

class DebatesService {
  DebatesService._();

  static Future<bool> _hasSession() async {
    final token = await SessionService.getSessionToken();
    return token != null && token.trim().isNotEmpty;
  }

  static String _extractError(String body, String fallback) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final msg = decoded['error']?.toString();
        if (msg != null && msg.trim().isNotEmpty) return msg.trim();
      }
    } catch (_) {}
    return fallback;
  }

  static Future<DebatesFeedResult> fetchFeed({
    String category = 'all',
    String sort = 'recent',
    int limit = 20,
    int offset = 0,
  }) async {
    final hasAuth = await _hasSession();
    final query = Uri(queryParameters: {
      'category': category,
      'sort': sort,
      'limit': '$limit',
      'offset': '$offset',
    }).query;

    final response = await ApiClient.get(
      '/debates?$query',
      authenticated: hasAuth,
    );

    if (response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudieron cargar los debates.'),
        statusCode: response.statusCode,
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final rawList = (data['posts'] as List?) ?? const [];
    final posts = rawList
        .whereType<Map<String, dynamic>>()
        .map(DebatePost.fromJson)
        .toList();

    return DebatesFeedResult(
      posts: posts,
      hasMore: data['has_more'] == true,
    );
  }

  static Future<DebatePost> createPost({
    required String content,
    String category = 'polemica',
    String championName = '',
    String? quotedPostId,
  }) async {
    final response = await ApiClient.post(
      '/debates',
      authenticated: true,
      body: {
        'content': content.trim(),
        'category': category,
        'champion_name': championName.trim(),
        if (quotedPostId != null && quotedPostId.isNotEmpty)
          'quoted_post_id': quotedPostId,
      },
    );

    if (response.statusCode != 201 && response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudo publicar tu argumento.'),
        statusCode: response.statusCode,
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return DebatePost.fromJson(data['post'] as Map<String, dynamic>);
  }

  static Future<Map<String, dynamic>> toggleLikePost(String postId) async {
    final response = await ApiClient.post(
      '/debates/$postId/like',
      authenticated: true,
    );

    if (response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudo actualizar Me encanta.'),
        statusCode: response.statusCode,
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<int> recordSharePost(String postId) async {
    final hasAuth = await _hasSession();
    final response = await ApiClient.post(
      '/debates/$postId/share',
      authenticated: hasAuth,
    );

    if (response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudo compartir la publicación.'),
        statusCode: response.statusCode,
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return (data['shares_count'] as num?)?.toInt() ?? 0;
  }

  static Future<void> deletePost(String postId) async {
    final response = await ApiClient.delete(
      '/debates/$postId',
      authenticated: true,
    );

    if (response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudo eliminar la publicación.'),
        statusCode: response.statusCode,
      );
    }
  }

  static Future<List<DebateComment>> fetchComments(String postId) async {
    final hasAuth = await _hasSession();
    final response = await ApiClient.get(
      '/debates/$postId/comments',
      authenticated: hasAuth,
    );

    if (response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudieron cargar los comentarios.'),
        statusCode: response.statusCode,
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final rawList = (data['comments'] as List?) ?? const [];
    return rawList
        .whereType<Map<String, dynamic>>()
        .map(DebateComment.fromJson)
        .toList();
  }

  static Future<({DebateComment comment, int commentsCount})> createComment({
    required String postId,
    required String content,
    String? parentCommentId,
    String? replyToUsername,
  }) async {
    final response = await ApiClient.post(
      '/debates/$postId/comments',
      authenticated: true,
      body: {
        'content': content.trim(),
        if (parentCommentId != null && parentCommentId.isNotEmpty)
          'parent_comment_id': parentCommentId,
        if (replyToUsername != null && replyToUsername.trim().isNotEmpty)
          'reply_to_username': replyToUsername.trim(),
      },
    );

    if (response.statusCode != 201 && response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudo enviar tu comentario.'),
        statusCode: response.statusCode,
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return (
      comment: DebateComment.fromJson(data['comment'] as Map<String, dynamic>),
      commentsCount: (data['comments_count'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<Map<String, dynamic>> toggleLikeComment(String commentId) async {
    final response = await ApiClient.post(
      '/debates/comments/$commentId/like',
      authenticated: true,
    );

    if (response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudo actualizar Me encanta.'),
        statusCode: response.statusCode,
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<void> deleteComment(String commentId) async {
    final response = await ApiClient.delete(
      '/debates/comments/$commentId',
      authenticated: true,
    );

    if (response.statusCode != 200) {
      throw ApiException(
        _extractError(response.body, 'No se pudo eliminar el comentario.'),
        statusCode: response.statusCode,
      );
    }
  }
}
