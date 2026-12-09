part of '../../screens/reels_screen.dart';

// Bandeja de Notificaciones Inteligentes de Interacciones de Brief (estilo TikTok)
class _ReelsNotificationsBottomSheet extends StatefulWidget {
  final ValueChanged<int>? onUnreadChanged;

  const _ReelsNotificationsBottomSheet({this.onUnreadChanged});

  @override
  State<_ReelsNotificationsBottomSheet> createState() =>
      _ReelsNotificationsBottomSheetState();
}

class _ReelsNotificationsBottomSheetState
    extends State<_ReelsNotificationsBottomSheet> {
  List<ReelNotificationModel> _items = [];
  int _unreadCount = 0;
  bool _isLoading = true;
  bool _isMarkingAll = false;

  @override
  void initState() {
    super.initState();
    _loadNotifications();
  }

  Future<void> _loadNotifications() async {
    try {
      final page = await ReelsService.getMyNotifications();
      if (!mounted) return;
      setState(() {
        _items = page.notifications;
        _unreadCount = page.unreadCount;
        _isLoading = false;
      });
      widget.onUnreadChanged?.call(page.unreadCount);
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _markAllRead() async {
    if (_isMarkingAll || _unreadCount == 0) return;
    setState(() => _isMarkingAll = true);
    final remaining = await ReelsService.markNotificationsRead();
    if (!mounted) return;
    setState(() {
      for (final n in _items) {
        n.isRead = true;
      }
      _unreadCount = remaining;
      _isMarkingAll = false;
    });
    widget.onUnreadChanged?.call(remaining);
  }

  Future<void> _handleNotificationTap(ReelNotificationModel item) async {
    HapticFeedback.selectionClick();
    if (!item.isRead) {
      setState(() {
        item.isRead = true;
        _unreadCount = (_unreadCount - 1).clamp(0, 999999);
      });
      widget.onUnreadChanged?.call(_unreadCount);
      ReelsService.markNotificationsRead(notificationId: item.id);
    }

    if (item.reelId.isNotEmpty) {
      final reel = await ReelsService.getReelById(item.reelId);
      if (!mounted) return;
      if (reel != null) {
        HextechModalSheet.show(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.black,
          builder: (_) => _SingleReelPlayerSheet(reel: reel),
        );
      } else {
        AppSnackBar.showInfo(context, 'Este video ya no está disponible.');
      }
    }
  }

  ({IconData icon, Color color}) _badgeForType(String type) {
    switch (type) {
      case 'like':
        return (icon: Icons.favorite_rounded, color: AppTheme.hextechCrimson);
      case 'save':
        return (icon: Icons.bookmark_rounded, color: AppTheme.hextechGold);
      case 'comment':
        return (icon: Icons.chat_bubble_rounded, color: AppTheme.hextechCyan);
      case 'reply':
        return (icon: Icons.reply_rounded, color: AppTheme.hextechPurple);
      case 'follow':
        return (icon: Icons.person_add_alt_1_rounded, color: AppTheme.hextechEmerald);
      case 'rating':
        return (icon: Icons.bolt_rounded, color: AppTheme.hextechGold);
      case 'video_reply':
        return (icon: Icons.sports_kabaddi_rounded, color: AppTheme.hextechCrimson);
      case 'milestone':
        return (icon: Icons.local_fire_department_rounded, color: const Color(0xFFFF8C00));
      default:
        return (icon: Icons.notifications_rounded, color: AppTheme.hextechCyan);
    }
  }

  String _headlineFor(ReelNotificationModel item) {
    final actor = item.actorUsername.isNotEmpty ? '@${item.actorUsername}' : 'Un invocador';
    final extra = item.aggregatedCount > 1 ? ' y ${item.aggregatedCount - 1} más' : '';
    switch (item.type) {
      case 'like':
        return '$actor$extra le dieron like a tu Brief';
      case 'save':
        return '$actor$extra guardaron tu Brief';
      case 'comment':
        return '$actor comentó tu Brief';
      case 'reply':
        return '$actor respondió a tu comentario';
      case 'follow':
        return '$actor comenzó a seguirte';
      case 'rating':
        return '$actor$extra calificaron tu jugada${item.snippet.isNotEmpty && item.aggregatedCount == 1 ? ' (${item.snippet})' : ''}';
      case 'video_reply':
        return '$actor retó tu jugada con su Brief';
      case 'milestone':
        return item.snippet.isNotEmpty ? item.snippet : '¡Tu Brief alcanzó un nuevo hito!';
      default:
        return 'Nueva actividad en Brief';
    }
  }

  String _relativeTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return 'ahora';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${diff.inDays ~/ 7}sem';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.80,
      decoration: const BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 12, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.notifications_active_rounded,
                        color: AppTheme.hextechCyan, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'Actividad de Brief',
                      style: AppTypography.display(
                        color: Colors.white,
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (_unreadCount > 0) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechCrimson,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$_unreadCount',
                          style: AppTypography.display(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (_unreadCount > 0)
                  TextButton(
                    onPressed: _isMarkingAll ? null : _markAllRead,
                    child: Text(
                      'Marcar leído',
                      style: AppTypography.display(
                        color: AppTheme.hextechCyan,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  )
                else
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: Colors.white12),
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: AppTheme.hextechCyan),
                  )
                : _items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.notifications_none_rounded,
                                size: 54,
                                color: Colors.white.withValues(alpha: 0.28),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Aún no tienes actividad',
                                style: AppTypography.display(
                                  color: Colors.white,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Cuando recibas likes, comentarios, respuestas, guardados o nuevos seguidores aparecerán aquí.',
                                textAlign: TextAlign.center,
                                style: AppTypography.body(
                                  color: Colors.white54,
                                  fontSize: 12.5,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        color: AppTheme.hextechCyan,
                        onRefresh: _loadNotifications,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: _items.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, color: Colors.white10),
                          itemBuilder: (_, idx) {
                            final item = _items[idx];
                            final badge = _badgeForType(item.type);
                            final showSnippet =
                                item.type != 'milestone' && item.snippet.isNotEmpty;

                            return InkWell(
                              onTap: () => _handleNotificationTap(item),
                              child: Container(
                                color: item.isRead
                                    ? Colors.transparent
                                    : AppTheme.hextechCyan.withValues(alpha: 0.06),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 11),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    // Avatar + mini ícono de tipo
                                    Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        ProAvatarRing(
                                          isPro: item.actorIsPro,
                                          borderWidth: 1.8,
                                          padding: 1.5,
                                          child: ClipOval(
                                            child: SizedBox(
                                              width: 42,
                                              height: 42,
                                              child: item.type == 'milestone'
                                                  ? Container(
                                                      color: badge.color
                                                          .withValues(alpha: 0.2),
                                                      alignment: Alignment.center,
                                                      child: Icon(badge.icon,
                                                          color: badge.color, size: 22),
                                                    )
                                                  : (item.actorAvatar.isNotEmpty
                                                      ? Image.network(
                                                          item.actorAvatar,
                                                          fit: BoxFit.cover,
                                                          errorBuilder: (_, _, _) =>
                                                              _avatarFallback(),
                                                        )
                                                      : _avatarFallback()),
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          right: -3,
                                          bottom: -2,
                                          child: Container(
                                            padding: const EdgeInsets.all(3),
                                            decoration: BoxDecoration(
                                              color: badge.color,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                  color: AppTheme.cardDark, width: 1.5),
                                            ),
                                            child: Icon(badge.icon,
                                                color: Colors.white, size: 11),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(width: 12),
                                    // Texto de la interacción
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _headlineFor(item),
                                            style: AppTypography.display(
                                              color: Colors.white,
                                              fontSize: 13,
                                              fontWeight: item.isRead
                                                  ? FontWeight.w500
                                                  : FontWeight.w700,
                                              height: 1.25,
                                            ),
                                          ),
                                          if (showSnippet) ...[
                                            const SizedBox(height: 3),
                                            Text(
                                              '"${item.snippet}"',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppTypography.body(
                                                color: Colors.white70,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 3),
                                          Row(
                                            children: [
                                              Text(
                                                _relativeTime(item.updatedAt),
                                                style: AppTypography.body(
                                                  color: Colors.white38,
                                                  fontSize: 11,
                                                ),
                                              ),
                                              if (!item.isRead) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  width: 6,
                                                  height: 6,
                                                  decoration: const BoxDecoration(
                                                    color: AppTheme.hextechCyan,
                                                    shape: BoxShape.circle,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    // Miniatura del Brief afectado
                                    if (item.reelThumbnail.isNotEmpty) ...[
                                      const SizedBox(width: 10),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.network(
                                          item.reelThumbnail,
                                          width: 42,
                                          height: 54,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => Container(
                                            width: 42,
                                            height: 54,
                                            color: Colors.white10,
                                            child: const Icon(Icons.movie_rounded,
                                                color: Colors.white38, size: 18),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _avatarFallback() {
    return Container(
      color: Colors.white12,
      alignment: Alignment.center,
      child: const Icon(Icons.person_rounded, color: Colors.white70, size: 22),
    );
  }
}
