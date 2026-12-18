import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/models/debate_models.dart';
import '../core/services/debates_service.dart';
import '../features/debates/debate_avatar.dart';
import '../features/debates/debate_comments_sheet.dart';
import '../features/debates/debate_composer_sheet.dart';
import '../features/debates/debate_post_card.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/hextech_ui.dart';
import '../theme/app_theme.dart';

class DebatesScreen extends StatefulWidget {
  final String userName;
  final String? userPhotoUrl;
  final bool hasLiveEvent;
  final VoidCallback? onOpenEvents;

  const DebatesScreen({
    super.key,
    required this.userName,
    this.userPhotoUrl,
    this.hasLiveEvent = false,
    this.onOpenEvents,
  });

  @override
  State<DebatesScreen> createState() => _DebatesScreenState();
}

class _DebatesScreenState extends State<DebatesScreen> {
  final ScrollController _scrollCtrl = ScrollController();

  List<DebatePost> _posts = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _errorMsg;

  static const int _pageSize = 20;

  @override
  void initState() {
    super.initState();
    _loadFeed(reset: true);
    _scrollCtrl.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loadingMore || !_hasMore || _loading) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 280) {
      _loadFeed(reset: false);
    }
  }

  Future<void> _loadFeed({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _errorMsg = null;
      });
    } else {
      setState(() => _loadingMore = true);
    }

    try {
      final offset = reset ? 0 : _posts.length;
      final res = await DebatesService.fetchFeed(
        category: 'all',
        sort: 'smart',
        limit: _pageSize,
        offset: offset,
      );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _posts = res.posts;
        } else {
          final existingIds = _posts.map((p) => p.id).toSet();
          for (final item in res.posts) {
            if (!existingIds.contains(item.id)) {
              _posts.add(item);
            }
          }
        }
        _hasMore = res.hasMore;
      });
    } catch (e) {
      if (!mounted) return;
      if (reset) {
        setState(() => _errorMsg = e.toString());
      } else {
        AppSnackBar.showError(context, e.toString());
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _openComposer({DebatePost? quotedPost}) async {
    final created = await DebateComposerSheet.show(
      context,
      quotedPost: quotedPost,
    );
    if (created == null || !mounted) return;

    setState(() {
      if (quotedPost != null) {
        quotedPost.sharesCount += 1;
      }
      _posts.insert(0, created);
    });
    AppSnackBar.showSuccess(
      context,
      quotedPost != null
          ? '¡Respondiste a la publicación!'
          : '¡Publicación creada!',
    );
  }

  Future<void> _toggleLike(DebatePost post) async {
    final prevLiked = post.hasLiked;
    final prevCount = post.likesCount;

    setState(() {
      post.hasLiked = !prevLiked;
      post.likesCount = (prevCount + (prevLiked ? -1 : 1)).clamp(0, 999999);
    });

    try {
      final res = await DebatesService.toggleLikePost(post.id);
      if (!mounted) return;
      setState(() {
        post.hasLiked = res['liked'] == true;
        post.likesCount =
            (res['likes_count'] as num?)?.toInt() ?? post.likesCount;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        post.hasLiked = prevLiked;
        post.likesCount = prevCount;
      });
      AppSnackBar.showError(context, e.toString());
    }
  }

  Future<void> _openComments(DebatePost post) async {
    await DebateCommentsSheet.show(
      context,
      post: post,
      onCommentsCountChanged: (newCount) {
        if (mounted) {
          setState(() => post.commentsCount = newCount);
        }
      },
    );
  }

  Future<void> _openShareOptions(DebatePost post) async {
    await HextechModalSheet.show<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: AppTheme.cardDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(
            top: BorderSide(color: AppTheme.surfaceBorder, width: 1),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const HextechSheetHandle(width: 38),
                const SizedBox(height: 14),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Compartir publicación',
                    style: TextStyle(
                      color: AppTheme.textLight,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Opción 1: Responder a la publicación al compartir
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  tileColor: AppTheme.deepDarkBg,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.hextechEmerald.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.format_quote_rounded,
                      color: AppTheme.hextechEmerald,
                    ),
                  ),
                  title: const Text(
                    'Responder a publicación (Citar)',
                    style: TextStyle(
                      color: AppTheme.textLight,
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                    ),
                  ),
                  subtitle: const Text(
                    'Compártela en el feed agregando tu opinión',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _openComposer(quotedPost: post);
                  },
                ),
                const SizedBox(height: 10),
                // Opción 2: Copiar texto para compartir
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  tileColor: AppTheme.deepDarkBg,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.hextechCyan.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.copy_rounded,
                      color: AppTheme.hextechCyan,
                    ),
                  ),
                  title: const Text(
                    'Copiar texto para compartir',
                    style: TextStyle(
                      color: AppTheme.textLight,
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                    ),
                  ),
                  subtitle: const Text(
                    'Copia la publicación para enviarla en otras apps',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final shareText =
                        '${post.authorName} en Drafting | Post:\n"${post.content}"';
                    await Clipboard.setData(ClipboardData(text: shareText));
                    setState(() => post.sharesCount += 1);
                    try {
                      final updated = await DebatesService.recordSharePost(post.id);
                      if (mounted && updated > 0) {
                        setState(() => post.sharesCount = updated);
                      }
                    } catch (_) {}
                    if (mounted) {
                      AppSnackBar.showSuccess(
                        context,
                        'Texto copiado al portapapeles.',
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(DebatePost post) async {
    final confirmed = await HextechDialog.confirm(
      context: context,
      title: 'Eliminar publicación',
      message: '¿Seguro que quieres eliminar esta publicación?',
      cancelLabel: 'Cancelar',
      confirmLabel: 'Eliminar',
      backgroundColor: AppTheme.cardDark,
      confirmColor: AppTheme.hextechCrimson,
    );

    if (!confirmed) return;
    try {
      await DebatesService.deletePost(post.id);
      if (!mounted) return;
      setState(() => _posts.removeWhere((p) => p.id == post.id));
      AppSnackBar.showInfo(context, 'Publicación eliminada.');
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(context, e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return HextechScreenScaffold(
      floatingActionButton: FloatingActionButton(
        heroTag: 'debates_compose_fab',
        onPressed: () => _openComposer(),
        backgroundColor: AppTheme.hextechCyan,
        foregroundColor: AppTheme.deepDarkBg,
        tooltip: 'Publicar',
        child: const Icon(Icons.edit_rounded, size: 24),
      ),
      header: HextechScreenHeader(
        icon: Icons.forum_rounded,
        iconColor: AppTheme.hextechCyan,
        title: 'Comunidad',
        subtitle: 'Debates, estrategias y novedades',
        trailing: widget.onOpenEvents != null
            ? InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onOpenEvents?.call();
                },
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: (widget.hasLiveEvent
                            ? AppTheme.hextechCrimson
                            : Colors.white)
                        .withValues(alpha: widget.hasLiveEvent ? 0.18 : 0.06),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: widget.hasLiveEvent
                          ? AppTheme.hextechCrimson.withValues(alpha: 0.7)
                          : Colors.white12,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.podcasts_rounded,
                        size: 14,
                        color: widget.hasLiveEvent
                            ? AppTheme.hextechCrimson
                            : Colors.white70,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        widget.hasLiveEvent ? 'EN VIVO' : 'Eventos',
                        style: AppTypography.display(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: widget.hasLiveEvent
                              ? AppTheme.hextechCrimson
                              : Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : null,
      ),
      body: RefreshIndicator(
        color: AppTheme.hextechCyan,
        backgroundColor: AppTheme.cardDark,
        onRefresh: () => _loadFeed(reset: true),
        child: _buildBody(),
      ),
    );
  }

  Widget _buildQuickComposeBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 2, 14, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: InkWell(
        onTap: () => _openComposer(),
        borderRadius: BorderRadius.circular(12),
        child: Row(
          children: [
            DebateAvatar(
              name: widget.userName,
              photoUrl: widget.userPhotoUrl ?? '',
              size: 36,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '¿Qué estás pensando?',
                style: TextStyle(
                  color: AppTheme.textMuted.withValues(alpha: 0.85),
                  fontSize: 13.5,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.hextechCyan.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'Publicar',
                style: TextStyle(
                  color: AppTheme.hextechCyan,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.hextechCyan),
      );
    }

    if (_errorMsg != null && _posts.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          _buildQuickComposeBar(),
          const SizedBox(height: 60),
          Icon(
            Icons.cloud_off_rounded,
            size: 46,
            color: AppTheme.textMuted.withValues(alpha: 0.55),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              _errorMsg!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 13.5),
            ),
          ),
          const SizedBox(height: 14),
          Center(
            child: ElevatedButton(
              onPressed: () => _loadFeed(reset: true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechCyan,
                foregroundColor: AppTheme.deepDarkBg,
              ),
              child: const Text(
                'Reintentar',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      );
    }

    if (_posts.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          _buildQuickComposeBar(),
          const SizedBox(height: 64),
          Icon(
            Icons.forum_outlined,
            size: 48,
            color: AppTheme.textMuted.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 10),
          const Text(
            'Aún no hay publicaciones',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppTheme.textLight,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Sé el primero en publicar algo.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
          ),
        ],
      );
    }

    return ListView.builder(
      controller: _scrollCtrl,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 84),
      itemCount: _posts.length + 1 + (_loadingMore ? 1 : 0),
      itemBuilder: (_, index) {
        if (index == 0) {
          return _buildQuickComposeBar();
        }
        final postIndex = index - 1;
        if (postIndex >= _posts.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: AppTheme.hextechCyan,
              ),
            ),
          );
        }
        final post = _posts[postIndex];
        return DebatePostCard(
          post: post,
          onToggleLike: () => _toggleLike(post),
          onOpenComments: () => _openComments(post),
          onShareTap: () => _openShareOptions(post),
          onDelete: post.isOwner ? () => _confirmDelete(post) : null,
        );
      },
    );
  }
}
