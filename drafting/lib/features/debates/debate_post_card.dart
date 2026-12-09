import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/debate_models.dart';
import '../../theme/app_theme.dart';
import 'debate_avatar.dart';

class DebatePostCard extends StatelessWidget {
  final DebatePost post;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenComments;
  final VoidCallback onShareTap;
  final VoidCallback? onDelete;

  const DebatePostCard({
    super.key,
    required this.post,
    required this.onToggleLike,
    required this.onOpenComments,
    required this.onShareTap,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.07),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Cabecera del autor
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DebateAvatar(
                  name: post.authorName,
                  photoUrl: post.authorAvatar,
                  size: 42,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              post.authorName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textLight,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (post.authorIsPro) ...[
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.hextechGold.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: AppTheme.hextechGold.withValues(alpha: 0.6),
                                  width: 0.8,
                                ),
                              ),
                              child: const Text(
                                'PRO',
                                style: TextStyle(
                                  color: AppTheme.hextechGoldLight,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          Text(
                            '· ${formatDebateRelativeTime(post.createdAt)}',
                            style: const TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        post.authorHandle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.textMuted.withValues(alpha: 0.8),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (post.isOwner && onDelete != null)
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 19,
                        color: AppTheme.textMuted.withValues(alpha: 0.7),
                      ),
                      tooltip: 'Eliminar publicación',
                      onPressed: onDelete,
                    ),
                  ),
              ],
            ),

            const SizedBox(height: 11),

            // Contenido de texto puro
            InkWell(
              onTap: onOpenComments,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  post.content,
                  style: const TextStyle(
                    color: AppTheme.textLight,
                    fontSize: 15,
                    height: 1.42,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ),

            // Publicación citada (cuando alguien respondió a otra publicación al compartir)
            if (post.quotedPost != null) ...[
              const SizedBox(height: 10),
              _QuotedPostBox(quoted: post.quotedPost!),
            ],

            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: Colors.white.withValues(alpha: 0.06),
            ),
            const SizedBox(height: 4),

            // Barra de acciones: Me encanta · Comentar · Compartir
            Row(
              children: [
                Expanded(
                  child: _ActionButton(
                    icon: post.hasLiked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    label: 'Me encanta',
                    count: post.likesCount,
                    isActive: post.hasLiked,
                    activeColor: AppTheme.hextechRose,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      onToggleLike();
                    },
                  ),
                ),
                Expanded(
                  child: _ActionButton(
                    icon: Icons.mode_comment_outlined,
                    label: 'Comentar',
                    count: post.commentsCount,
                    isActive: false,
                    activeColor: AppTheme.hextechCyan,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onOpenComments();
                    },
                  ),
                ),
                Expanded(
                  child: _ActionButton(
                    icon: Icons.repeat_rounded,
                    label: 'Compartir',
                    count: post.sharesCount,
                    isActive: false,
                    activeColor: AppTheme.hextechEmerald,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onShareTap();
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QuotedPostBox extends StatelessWidget {
  final DebateQuotedPost quoted;

  const _QuotedPostBox({required this.quoted});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: AppTheme.deepDarkBg.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: AppTheme.surfaceBorder.withValues(alpha: 0.75),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DebateAvatar(
                name: quoted.authorName,
                photoUrl: quoted.authorAvatar,
                size: 22,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  quoted.authorName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textLight,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '· ${formatDebateRelativeTime(quoted.createdAt)}',
                style: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            quoted.content,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppTheme.textLight.withValues(alpha: 0.86),
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final int count;
  final bool isActive;
  final Color activeColor;
  final VoidCallback onTap;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.count,
    required this.isActive,
    required this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive ? activeColor : AppTheme.textMuted;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: isActive ? 1.15 : 1.0,
              duration: const Duration(milliseconds: 180),
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                count > 0 ? '$label ($count)' : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11.8,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
