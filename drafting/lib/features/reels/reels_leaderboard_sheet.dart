part of '../../screens/reels_screen.dart';

/// Colores llamativos de la barra de calificación (1%..100%)
const List<Color> _briefRatingGradientColors = [
  Color(0xFFFF3B5C), // Rojo intenso (1-25%)
  Color(0xFFFF9F1C), // Naranja/Ámbar (25-50%)
  Color(0xFFFFE066), // Dorado (50-75%)
  Color(0xFF00E5FF), // Hextech Cyan (75-90%)
  Color(0xFFB565FF), // Púrpura épico (90-100%)
];

Color _briefRatingAccentColor(int score) {
  if (score >= 90) return const Color(0xFFB565FF);
  if (score >= 70) return AppTheme.hextechCyan;
  if (score >= 45) return AppTheme.hextechGold;
  if (score >= 25) return const Color(0xFFFF9F1C);
  return AppTheme.hextechCrimson;
}

/// Insignia temporal de Corona para el Top 1, 2 y 3 Semanal de Brief
class _WeeklyRankBadge extends StatelessWidget {
  final int rank;
  final bool compact;

  const _WeeklyRankBadge({required this.rank, this.compact = false});

  @override
  Widget build(BuildContext context) {
    if (rank < 1 || rank > 3) return const SizedBox.shrink();

    final (String emoji, Color color, String label) = switch (rank) {
      1 => ('👑', AppTheme.hextechGold, compact ? '#1' : '#1 Semana'),
      2 => ('🥈', const Color(0xFFD0D7E2), compact ? '#2' : 'Top 2'),
      _ => ('🥉', const Color(0xFFE09F67), compact ? '#3' : 'Top 3'),
    };

    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.75), width: 1),
      ),
      child: Text(
        '$emoji $label',
        style: AppTypography.display(
          color: color,
          fontSize: compact ? 9.5 : 10,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

/// Barra visual compacta de calificación con gradiente de colores.
/// Se usa debajo de cada comentario (opacidad 50%) si el usuario calificó el video.
class _CommentRatingPlaceholderBar extends StatelessWidget {
  final int score; // 1..100

  const _CommentRatingPlaceholderBar({required this.score});

  @override
  Widget build(BuildContext context) {
    final clamped = score.clamp(1, 100);
    final accent = _briefRatingAccentColor(clamped);

    return Opacity(
      opacity: 0.5,
      child: Padding(
        padding: const EdgeInsets.only(top: 5, bottom: 2),
        child: Row(
          children: [
            Icon(Icons.bolt_rounded, color: accent, size: 13),
            const SizedBox(width: 4),
            Text(
              '$clamped%',
              style: AppTypography.display(
                color: accent,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  height: 6,
                  color: Colors.white12,
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: clamped / 100.0,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(colors: _briefRatingGradientColors),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==============================================================================
// MODAL RANKING SEMANAL DE BRIEF (TOP 10 CLIPS Y TOP 10 CREADORES)
// ==============================================================================

class _ReelsWeeklyLeaderboardSheet extends StatefulWidget {
  const _ReelsWeeklyLeaderboardSheet();

  @override
  State<_ReelsWeeklyLeaderboardSheet> createState() =>
      _ReelsWeeklyLeaderboardSheetState();
}

class _ReelsWeeklyLeaderboardSheetState
    extends State<_ReelsWeeklyLeaderboardSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  WeeklyLeaderboardModel? _data;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await ReelsService.getWeeklyLeaderboard();
      if (mounted) {
        setState(() {
          _data = res;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _openReel(ReelModel reel) {
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black,
      builder: (_) => _SingleReelPlayerSheet(reel: reel),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topReels = _data?.topReels ?? const <ReelModel>[];
    final topCreators = _data?.topCreators ?? const <WeeklyCreatorRankModel>[];

    return Container(
      height: MediaQuery.of(context).size.height * 0.82,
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
            padding: const EdgeInsets.fromLTRB(18, 0, 12, 6),
            child: Row(
              children: [
                const Icon(Icons.emoji_events_rounded, color: AppTheme.hextechGold, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ranking Semanal Brief',
                        style: AppTypography.display(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'El Top 3 lleva corona visible en sus videos y comentarios',
                        style: AppTypography.body(color: Colors.white60, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                ),
              ],
            ),
          ),
          TabBar(
            controller: _tabCtrl,
            indicatorColor: AppTheme.hextechGold,
            labelColor: AppTheme.hextechGold,
            unselectedLabelColor: Colors.white54,
            labelStyle: AppTypography.display(fontWeight: FontWeight.w800, fontSize: 13),
            tabs: const [
              Tab(text: '🔥 Top Clips'),
              Tab(text: '👑 Top Creadores'),
            ],
          ),
          const Divider(height: 1, color: Colors.white12),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechGold))
                : TabBarView(
                    controller: _tabCtrl,
                    children: [
                      _buildTopReelsList(topReels),
                      _buildTopCreatorsList(topCreators),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopReelsList(List<ReelModel> reels) {
    if (reels.isEmpty) {
      return Center(
        child: Text(
          'Sube tu primer Brief esta semana y lidera el Top 🏆',
          style: AppTypography.body(color: Colors.white60, fontSize: 13),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: reels.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final reel = reels[idx];
        final rank = idx + 1;
        return InkWell(
          onTap: () => _openReel(reel),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: rank <= 3
                  ? AppTheme.hextechGold.withValues(alpha: 0.08)
                  : Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: rank == 1
                    ? AppTheme.hextechGold.withValues(alpha: 0.65)
                    : Colors.white12,
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 30,
                  child: Text(
                    rank == 1 ? '👑' : '#$rank',
                    textAlign: TextAlign.center,
                    style: AppTypography.display(
                      color: rank <= 3 ? AppTheme.hextechGold : Colors.white54,
                      fontSize: rank == 1 ? 20 : 15,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: reel.thumbnailUrl.isNotEmpty
                      ? Image.network(
                          reel.thumbnailUrl,
                          width: 48,
                          height: 62,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _thumbFallback(),
                        )
                      : _thumbFallback(),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        reel.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.display(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '@${reel.creatorUsername}',
                        style: AppTypography.body(color: AppTheme.hextechCyan, fontSize: 11.5),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 10,
                        children: [
                          Text(
                            '❤️ ${_formatCompactCount(reel.currentLikes)}',
                            style: AppTypography.body(color: Colors.white70, fontSize: 11),
                          ),
                          Text(
                            '👁️ ${_formatCompactCount(reel.viewsCount)}',
                            style: AppTypography.body(color: Colors.white70, fontSize: 11),
                          ),
                          if (reel.currentRatingCount > 0)
                            Text(
                              '⚡ ${reel.currentRatingAvg.round()}%',
                              style: AppTypography.body(color: AppTheme.hextechGold, fontSize: 11, fontWeight: FontWeight.w700),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.play_circle_fill_rounded, color: AppTheme.hextechCyan, size: 26),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopCreatorsList(List<WeeklyCreatorRankModel> creators) {
    if (creators.isEmpty) {
      return Center(
        child: Text(
          'Aún no hay creadores en el ranking de esta semana.',
          style: AppTypography.body(color: Colors.white60, fontSize: 13),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: creators.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final c = creators[idx];
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.rank <= 3
                ? AppTheme.hextechGold.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: c.rank == 1
                  ? AppTheme.hextechGold.withValues(alpha: 0.65)
                  : Colors.white12,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                child: Text(
                  c.rank == 1 ? '👑' : '#${c.rank}',
                  textAlign: TextAlign.center,
                  style: AppTypography.display(
                    color: c.rank <= 3 ? AppTheme.hextechGold : Colors.white54,
                    fontSize: c.rank == 1 ? 20 : 15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ProAvatarRing(
                isPro: c.isPro,
                borderWidth: 2,
                padding: 1.5,
                child: ClipOval(
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: c.profilePic.isNotEmpty
                        ? Image.network(
                            c.profilePic,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => _avatarFallback(),
                          )
                        : _avatarFallback(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '@${c.username}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.display(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (c.rank <= 3) ...[
                          const SizedBox(width: 6),
                          _WeeklyRankBadge(rank: c.rank, compact: true),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${c.reelsCount} clips · 👁️ ${_formatCompactCount(c.totalViews)} · ❤️ ${_formatCompactCount(c.totalLikes)}${c.avgRating > 0 ? ' · ⚡ ${c.avgRating.round()}%' : ''}',
                      style: AppTypography.body(color: Colors.white60, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _thumbFallback() => Container(
        width: 48,
        height: 62,
        color: Colors.white10,
        child: const Icon(Icons.movie_rounded, color: Colors.white38, size: 22),
      );

  Widget _avatarFallback() => Container(
        color: Colors.white12,
        alignment: Alignment.center,
        child: const Icon(Icons.person_rounded, color: Colors.white70, size: 22),
      );
}
