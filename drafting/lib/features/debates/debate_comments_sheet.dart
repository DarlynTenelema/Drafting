import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/debate_models.dart';
import '../../core/services/debates_service.dart';
import '../../shared/utils/app_snackbar.dart';
import '../../theme/app_theme.dart';
import 'debate_avatar.dart';

/// Modal de comentarios con soporte para responder a comentarios y dar "Me encanta".
class DebateCommentsSheet extends StatefulWidget {
  final DebatePost post;
  final ValueChanged<int> onCommentsCountChanged;

  const DebateCommentsSheet({
    super.key,
    required this.post,
    required this.onCommentsCountChanged,
  });

  static Future<void> show(
    BuildContext context, {
    required DebatePost post,
    required ValueChanged<int> onCommentsCountChanged,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DebateCommentsSheet(
        post: post,
        onCommentsCountChanged: onCommentsCountChanged,
      ),
    );
  }

  @override
  State<DebateCommentsSheet> createState() => _DebateCommentsSheetState();
}

class _DebateCommentsSheetState extends State<DebateCommentsSheet> {
  final TextEditingController _inputCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  List<DebateComment> _comments = [];
  bool _loading = true;
  bool _sending = false;
  DebateComment? _replyingTo;

  @override
  void initState() {
    super.initState();
    _loadComments();
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _loadComments() async {
    setState(() => _loading = true);
    try {
      final list = await DebatesService.fetchComments(widget.post.id);
      if (!mounted) return;
      setState(() => _comments = list);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(context, e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendComment() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      final res = await DebatesService.createComment(
        postId: widget.post.id,
        content: text,
        parentCommentId: _replyingTo?.id,
        replyToUsername: _replyingTo?.authorName,
      );
      HapticFeedback.lightImpact();
      if (!mounted) return;
      setState(() {
        _comments.add(res.comment);
        _inputCtrl.clear();
        _replyingTo = null;
      });
      widget.onCommentsCountChanged(res.commentsCount);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(context, e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleCommentLike(DebateComment comment) async {
    final prevLiked = comment.hasLiked;
    final prevCount = comment.likesCount;

    setState(() {
      comment.hasLiked = !prevLiked;
      comment.likesCount = (prevCount + (prevLiked ? -1 : 1)).clamp(0, 999999);
    });

    try {
      final res = await DebatesService.toggleLikeComment(comment.id);
      if (!mounted) return;
      setState(() {
        comment.hasLiked = res['liked'] == true;
        comment.likesCount =
            (res['likes_count'] as num?)?.toInt() ?? comment.likesCount;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        comment.hasLiked = prevLiked;
        comment.likesCount = prevCount;
      });
      AppSnackBar.showError(context, e.toString());
    }
  }

  Future<void> _deleteComment(DebateComment comment) async {
    try {
      await DebatesService.deleteComment(comment.id);
      if (!mounted) return;
      setState(() {
        _comments.removeWhere(
          (c) => c.id == comment.id || c.parentCommentId == comment.id,
        );
      });
      widget.onCommentsCountChanged(_comments.length);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(context, e.toString());
    }
  }

  void _startReply(DebateComment target) {
    setState(() => _replyingTo = target);
    _inputFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final maxHeight = MediaQuery.of(context).size.height * 0.82;

    // Agrupar comentarios raíz y sus respuestas anidadas
    final rootComments = _comments.where((c) => !c.isReply).toList();
    final repliesByParent = <String, List<DebateComment>>{};
    for (final c in _comments) {
      if (c.isReply) {
        repliesByParent.putIfAbsent(c.parentCommentId!, () => []).add(c);
      }
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: maxHeight,
        decoration: const BoxDecoration(
          color: AppTheme.cardDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: AppTheme.surfaceBorder, width: 1),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.forum_rounded,
                      color: AppTheme.hextechCyan,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Comentarios (${_comments.length})',
                        style: const TextStyle(
                          color: AppTheme.textLight,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),

              // Lista de comentarios y respuestas
              Expanded(
                child: _loading
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: AppTheme.hextechCyan,
                        ),
                      )
                    : rootComments.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.chat_bubble_outline_rounded,
                                    size: 40,
                                    color: AppTheme.textMuted.withValues(alpha: 0.5),
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Aún no hay comentarios',
                                    style: TextStyle(
                                      color: AppTheme.textLight,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Sé el primero en responder y encender el debate.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppTheme.textMuted,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                            itemCount: rootComments.length,
                            itemBuilder: (_, index) {
                              final root = rootComments[index];
                              final replies = repliesByParent[root.id] ?? const [];
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _CommentTile(
                                    comment: root,
                                    isReply: false,
                                    onLike: () => _toggleCommentLike(root),
                                    onReply: () => _startReply(root),
                                    onDelete: root.isOwner
                                        ? () => _deleteComment(root)
                                        : null,
                                  ),
                                  if (replies.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 28),
                                      child: Container(
                                        decoration: BoxDecoration(
                                          border: Border(
                                            left: BorderSide(
                                              color: AppTheme.surfaceBorder
                                                  .withValues(alpha: 0.7),
                                              width: 1.5,
                                            ),
                                          ),
                                        ),
                                        padding: const EdgeInsets.only(left: 10),
                                        child: Column(
                                          children: replies
                                              .map(
                                                (rep) => _CommentTile(
                                                  comment: rep,
                                                  isReply: true,
                                                  onLike: () =>
                                                      _toggleCommentLike(rep),
                                                  onReply: () => _startReply(rep),
                                                  onDelete: rep.isOwner
                                                      ? () => _deleteComment(rep)
                                                      : null,
                                                ),
                                              )
                                              .toList(),
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
              ),

              // Banner "Respondiendo a..."
              if (_replyingTo != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  color: AppTheme.deepDarkBg,
                  child: Row(
                    children: [
                      const Icon(
                        Icons.reply_rounded,
                        size: 16,
                        color: AppTheme.hextechCyan,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Respondiendo a ${_replyingTo!.authorName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.hextechCyan,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () => setState(() => _replyingTo = null),
                        child: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),

              // Barra de entrada de comentario
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                decoration: BoxDecoration(
                  color: AppTheme.deepDarkBg,
                  border: Border(
                    top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _inputCtrl,
                        focusNode: _inputFocus,
                        maxLength: 400,
                        maxLines: 3,
                        minLines: 1,
                        style: const TextStyle(
                          color: AppTheme.textLight,
                          fontSize: 14,
                        ),
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: _replyingTo != null
                              ? 'Escribe tu respuesta...'
                              : 'Escribe un comentario...',
                          hintStyle: TextStyle(
                            color: AppTheme.textMuted.withValues(alpha: 0.7),
                            fontSize: 13.5,
                          ),
                          filled: true,
                          fillColor: AppTheme.cardDark,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: _sending ? null : _sendComment,
                      borderRadius: BorderRadius.circular(22),
                      child: Container(
                        width: 42,
                        height: 42,
                        decoration: const BoxDecoration(
                          color: AppTheme.hextechCyan,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: _sending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppTheme.deepDarkBg,
                                ),
                              )
                            : const Icon(
                                Icons.send_rounded,
                                size: 20,
                                color: AppTheme.deepDarkBg,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentTile extends StatelessWidget {
  final DebateComment comment;
  final bool isReply;
  final VoidCallback onLike;
  final VoidCallback onReply;
  final VoidCallback? onDelete;

  const _CommentTile({
    required this.comment,
    required this.isReply,
    required this.onLike,
    required this.onReply,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DebateAvatar(
            name: comment.authorName,
            photoUrl: comment.authorAvatar,
            size: isReply ? 28 : 34,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.deepDarkBg.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.05),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              comment.authorName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textLight,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            formatDebateRelativeTime(comment.createdAt),
                            style: const TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      RichText(
                        text: TextSpan(
                          style: const TextStyle(
                            color: AppTheme.textLight,
                            fontSize: 13.5,
                            height: 1.35,
                          ),
                          children: [
                            if (isReply &&
                                comment.replyToUsername.trim().isNotEmpty)
                              TextSpan(
                                text: '@${comment.replyToUsername} ',
                                style: const TextStyle(
                                  color: AppTheme.hextechCyan,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            TextSpan(text: comment.content),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () {
                        HapticFeedback.lightImpact();
                        onLike();
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              comment.hasLiked
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 14,
                              color: comment.hasLiked
                                  ? AppTheme.hextechRose
                                  : AppTheme.textMuted,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              comment.likesCount > 0
                                  ? 'Me encanta (${comment.likesCount})'
                                  : 'Me encanta',
                              style: TextStyle(
                                color: comment.hasLiked
                                    ? AppTheme.hextechRose
                                    : AppTheme.textMuted,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    InkWell(
                      onTap: onReply,
                      borderRadius: BorderRadius.circular(8),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Text(
                          'Responder',
                          style: TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    if (onDelete != null) ...[
                      const SizedBox(width: 10),
                      InkWell(
                        onTap: onDelete,
                        borderRadius: BorderRadius.circular(8),
                        child: Text(
                          'Eliminar',
                          style: TextStyle(
                            color: AppTheme.hextechCrimson.withValues(alpha: 0.85),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
