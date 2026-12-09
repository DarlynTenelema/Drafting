part of '../../screens/reels_screen.dart';

// Modal de Comentarios
class _CommentsBottomSheet extends StatefulWidget {
  final ReelModel reel;
  final String? currentUserId;
  final bool isAdmin;
  final VoidCallback? onCommentAdded;
  final VoidCallback? onCommentDeleted;

  const _CommentsBottomSheet({
    required this.reel,
    this.currentUserId,
    this.isAdmin = false,
    this.onCommentAdded,
    this.onCommentDeleted,
  });

  @override
  State<_CommentsBottomSheet> createState() => _CommentsBottomSheetState();
}

class _CommentsBottomSheetState extends State<_CommentsBottomSheet> {
  final List<ReelCommentModel> _comments = [];
  final Set<String> _expandedThreads = {};
  final TextEditingController _textCtrl = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  ReelCommentModel? _replyingTo;
  bool _isLoading = true;
  bool _isPosting = false;

  String _tr(String key, [Map<String, String>? params]) => LanguageService.instance.tr(key, params);

  @override
  void initState() {
    super.initState();
    _loadComments();
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _startReply(ReelCommentModel target) {
    HapticFeedback.selectionClick();
    setState(() {
      _replyingTo = target;
      final rootId = (target.parentId != null && target.parentId!.isNotEmpty) ? target.parentId! : target.id;
      _expandedThreads.add(rootId);
    });
    _inputFocusNode.requestFocus();
  }

  Future<void> _loadComments() async {
    try {
      final list = await ReelsService.getComments(widget.reel.id);
      if (mounted) {
        setState(() {
          _comments
            ..clear()
            ..addAll(list);
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _submitComment() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) return;

    final replyTarget = _replyingTo;
    setState(() {
      _isPosting = true;
      _replyingTo = null;
    });
    _textCtrl.clear();
    FocusScope.of(context).unfocus();

    try {
      final newComment = await ReelsService.addComment(
        widget.reel.id,
        text,
        parentId: replyTarget?.id,
      );
      if (mounted) {
        setState(() {
          _comments.add(newComment);
          if (newComment.parentId != null && newComment.parentId!.isNotEmpty) {
            _expandedThreads.add(newComment.parentId!);
          }
          _isPosting = false;
        });
        widget.onCommentAdded?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isPosting = false;
          _replyingTo = replyTarget;
        });
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : _tr('breif_comments_error'),
        );
      }
    }
  }

  Future<void> _deleteComment(ReelCommentModel comment) async {
    final confirmed = await HextechDialog.confirm(
      context: context,
      backgroundColor: AppTheme.cardDark,
      borderRadius: AppRadii.xxl,
      title: 'Eliminar comentario',
      message: widget.isAdmin && comment.userId != widget.currentUserId
          ? '¿Seguro que deseas eliminar este comentario de @${comment.username} como administrador?'
          : '¿Seguro que deseas eliminar tu comentario?',
      cancelLabel: _tr('cancel'),
      confirmLabel: 'Eliminar',
      filledConfirmButton: true,
    );
    if (!confirmed) return;

    try {
      await ReelsService.deleteComment(comment.id);
      if (mounted) {
        setState(() {
          _comments.removeWhere((c) => c.id == comment.id || c.parentId == comment.id);
          if (_replyingTo != null && (_replyingTo!.id == comment.id || _replyingTo!.parentId == comment.id)) {
            _replyingTo = null;
          }
        });
        widget.onCommentDeleted?.call();
        AppSnackBar.showSuccess(context, 'Comentario eliminado');
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo eliminar el comentario',
        );
      }
    }
  }

  Future<void> _reportComment(ReelCommentModel comment) async {
    final reason = await HextechModalSheet.show<String>(
      context: context,
      backgroundColor: AppTheme.cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Reportar comentario de @${comment.username}',
                style: AppTypography.display(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                dense: true,
                leading: const Icon(Icons.warning_amber_rounded, color: AppTheme.hextechCrimson, size: 20),
                title: const Text('Odio, discriminación o insultos', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                onTap: () => Navigator.pop(sheetCtx, 'harassment_hate'),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.no_adult_content_rounded, color: AppTheme.hextechCrimson, size: 20),
                title: const Text('Contenido sexual (+18) o gore', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                onTap: () => Navigator.pop(sheetCtx, 'nsfw_gore'),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.flag_outlined, color: Colors.orangeAccent, size: 20),
                title: const Text('Spam o acoso', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                onTap: () => Navigator.pop(sheetCtx, 'spam'),
              ),
            ],
          ),
        ),
      ),
    );
    if (reason == null) return;

    try {
      final res = await ReelsService.reportComment(comment.id, reason: reason);
      if (!mounted) return;
      final removed = res['removed'] == true;
      final msg = res['message']?.toString() ?? 'Reporte enviado';
      if (removed) {
        setState(() {
          _comments.removeWhere((c) => c.id == comment.id || c.parentId == comment.id);
        });
        widget.onCommentDeleted?.call();
      }
      AppSnackBar.showSuccess(context, msg);
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo reportar el comentario',
        );
      }
    }
  }

  Widget _buildCommentRow(ReelCommentModel item, {bool isReply = false}) {
    final avatarSize = isReply ? 24.0 : 32.0;
    final canDelete = widget.isAdmin ||
        (widget.currentUserId != null &&
            widget.currentUserId!.isNotEmpty &&
            item.userId == widget.currentUserId);
    final canReport = widget.currentUserId != null &&
        widget.currentUserId!.isNotEmpty &&
        item.userId != widget.currentUserId;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: isReply ? 6 : 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ProAvatarRing(
            isPro: item.isPro,
            borderWidth: isReply ? 1.8 : 2.0,
            padding: 1.5,
            showDefaultBorder: false,
            child: ClipOval(
              child: SizedBox(
                width: avatarSize,
                height: avatarSize,
                child: item.profilePic.isNotEmpty
                    ? Image.network(
                        item.profilePic,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          color: Colors.white12,
                          alignment: Alignment.center,
                          child: Icon(Icons.person, size: avatarSize * 0.56, color: Colors.white70),
                        ),
                      )
                    : Container(
                        color: Colors.white12,
                        alignment: Alignment.center,
                        child: Icon(Icons.person, size: avatarSize * 0.56, color: Colors.white70),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    Text(
                      '@${item.username}',
                      style: AppTypography.display(
                        color: Colors.white70,
                        fontWeight: FontWeight.bold,
                        fontSize: isReply ? 12 : 13,
                      ),
                    ),
                    if (item.weeklyRank > 0)
                      _WeeklyRankBadge(rank: item.weeklyRank, compact: true),
                    if (isReply && item.replyToUsername.isNotEmpty) ...[
                      const Icon(Icons.arrow_right_rounded, size: 14, color: Colors.white38),
                      Text(
                        '@${item.replyToUsername}',
                        style: AppTypography.display(
                          color: AppTheme.hextechCyan.withValues(alpha: 0.85),
                          fontWeight: FontWeight.w600,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  item.content,
                  style: AppTypography.body(
                    color: Colors.white,
                    fontSize: isReply ? 12.5 : 13,
                  ),
                ),
                // Si el autor del comentario calificó este video, mostrar su barra colorida al 50% de opacidad
                if (item.authorRating > 0)
                  _CommentRatingPlaceholderBar(score: item.authorRating),
                const SizedBox(height: 4),
                GestureDetector(
                  onTap: () => _startReply(item),
                  child: Text(
                    'Responder',
                    style: AppTypography.body(
                      color: Colors.white54,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (canDelete)
            IconButton(
              onPressed: () => _deleteComment(item),
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: widget.isAdmin && item.userId != widget.currentUserId
                    ? AppTheme.hextechCrimson
                    : Colors.white54,
              ),
              tooltip: 'Eliminar comentario',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            ),
          if (canReport)
            IconButton(
              onPressed: () => _reportComment(item),
              icon: const Icon(
                Icons.flag_outlined,
                size: 17,
                color: Colors.white38,
              ),
              tooltip: 'Reportar comentario',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    // Agrupar comentarios padre e hijos (1 nivel de hilo estilo TikTok/Reels)
    final rootIds = _comments
        .where((c) => c.parentId == null || c.parentId!.isEmpty)
        .map((c) => c.id)
        .toSet();
    final List<ReelCommentModel> topLevel = [];
    final Map<String, List<ReelCommentModel>> repliesByParent = {};
    for (final c in _comments) {
      if (c.parentId != null && c.parentId!.isNotEmpty && rootIds.contains(c.parentId)) {
        repliesByParent.putIfAbsent(c.parentId!, () => []).add(c);
      } else {
        topLevel.add(c);
      }
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.68,
        decoration: const BoxDecoration(
          color: AppTheme.cardDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _tr('breif_comments_title', {'count': '${_comments.length}'}),
                    style: AppTypography.display(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white12),

            // Lista de comentarios con hilos de respuesta
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechCyan))
                  : topLevel.isEmpty
                      ? Center(
                          child: Text(
                            _tr('breif_comments_empty'),
                            style: AppTypography.display(color: Colors.white54),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          itemCount: topLevel.length,
                          itemBuilder: (context, index) {
                            final parent = topLevel[index];
                            final replies = repliesByParent[parent.id] ?? const [];
                            final isExpanded = _expandedThreads.contains(parent.id) || replies.length <= 2;
                            final visibleReplies = isExpanded ? replies : replies.take(1).toList();

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildCommentRow(parent),
                                if (replies.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 34),
                                    child: Container(
                                      padding: const EdgeInsets.only(left: 10),
                                      decoration: const BoxDecoration(
                                        border: Border(
                                          left: BorderSide(color: Colors.white12, width: 1.5),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          ...visibleReplies.map((r) => _buildCommentRow(r, isReply: true)),
                                          if (replies.length > 2)
                                            Padding(
                                              padding: const EdgeInsets.only(top: 2, bottom: 6),
                                              child: GestureDetector(
                                                onTap: () {
                                                  setState(() {
                                                    if (_expandedThreads.contains(parent.id)) {
                                                      _expandedThreads.remove(parent.id);
                                                    } else {
                                                      _expandedThreads.add(parent.id);
                                                    }
                                                  });
                                                },
                                                child: Text(
                                                  isExpanded
                                                      ? 'Ocultar respuestas'
                                                      : 'Ver ${replies.length - 1} respuestas más',
                                                  style: AppTypography.body(
                                                    color: AppTheme.hextechCyan,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
            ),

            // Barra contextual cuando se está respondiendo a un usuario
            if (_replyingTo != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                color: Colors.white.withValues(alpha: 0.05),
                child: Row(
                  children: [
                    const Icon(Icons.reply_rounded, size: 16, color: AppTheme.hextechCyan),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Respondiendo a @${_replyingTo!.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.body(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => setState(() => _replyingTo = null),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded, size: 16, color: Colors.white54),
                      ),
                    ),
                  ],
                ),
              ),

            // Input de Comentario / Respuesta
            SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Colors.white12)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textCtrl,
                        focusNode: _inputFocusNode,
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _isPosting ? null : _submitComment(),
                        decoration: InputDecoration(
                          hintText: _replyingTo != null
                              ? 'Responder a @${_replyingTo!.username}...'
                              : _tr('breif_comments_hint'),
                          hintStyle: const TextStyle(color: Colors.white38),
                          filled: true,
                          fillColor: Colors.white.withValues(alpha: 0.05),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: _isPosting ? null : _submitComment,
                      icon: _isPosting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(color: AppTheme.hextechCyan, strokeWidth: 2),
                            )
                          : const Icon(Icons.send_rounded, color: AppTheme.hextechCyan),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

