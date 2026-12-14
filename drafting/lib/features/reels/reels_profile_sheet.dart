part of '../../screens/reels_screen.dart';

// Modal Perfil de Breifs del Usuario Actual
class _ReelsProfileBottomSheet extends StatefulWidget {
  final String? userPhotoUrl;
  final VoidCallback? onReelDeleted;
  final VoidCallback? onUploadTap;

  const _ReelsProfileBottomSheet({
    this.userPhotoUrl,
    this.onReelDeleted,
    this.onUploadTap,
  });

  @override
  State<_ReelsProfileBottomSheet> createState() => _ReelsProfileBottomSheetState();
}

class _ReelsProfileBottomSheetState extends State<_ReelsProfileBottomSheet>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  CreatorSocialProfile? _mySocial;
  UserReelsStats? _stats;
  List<ReelModel> _myReels = [];
  List<ReelModel> _likedReels = [];
  List<ReelModel> _savedReels = [];
  bool _isLoading = true;

  String _tr(String key, [Map<String, String>? params]) => LanguageService.instance.tr(key, params);

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
    _loadProfileData();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadProfileData() async {
    try {
      final results = await Future.wait([
        ReelsService.getMyUploadedReels(),
        ReelsService.getMyLikedReels(),
        ReelsService.getMySavedReels(),
      ]);
      final myData = results[0] as Map<String, dynamic>;
      final liked = results[1] as List<ReelModel>;
      final saved = results[2] as List<ReelModel>;

      if (mounted) {
        setState(() {
          _mySocial = myData['user'] as CreatorSocialProfile?;
          _stats = myData['stats'] as UserReelsStats?;
          _myReels = (myData['reels'] as List<ReelModel>?) ?? [];
          _likedReels = liked;
          _savedReels = saved;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _openEditProfile() async {
    final updated = await HextechModalSheet.show<CreatorSocialProfile>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditCreatorProfileDialog(initial: _mySocial ?? const CreatorSocialProfile()),
    );
    if (updated != null && mounted) {
      setState(() => _mySocial = updated);
    }
  }

  Future<void> _openPayoutDialog() async {
    final stats = _stats;
    if (stats == null) return;
    final submitted = await HextechModalSheet.show<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PayoutRequestDialog(stats: stats),
    );
    if (submitted == true && mounted) {
      _loadProfileData();
    }
  }

  void _openCreatorAnalytics() {
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreatorAnalyticsBottomSheet(
        stats: _stats,
        reels: _myReels,
        onOpenPayouts: _openPayoutDialog,
      ),
    );
  }

  Future<void> _openBlockedUsers() async {
    final changed = await HextechModalSheet.show<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _BlockedUsersBottomSheet(),
    );
    if (changed == true && mounted) {
      widget.onReelDeleted?.call();
    }
  }

  void _playGridReel(ReelModel reel) {
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black,
      builder: (_) => _SingleReelPlayerSheet(reel: reel),
    );
  }

  Future<void> _confirmDeleteReel(ReelModel reel) async {
    final confirmed = await HextechDialog.confirm(
      context: context,
      backgroundColor: AppTheme.cardDark,
      borderRadius: AppRadii.xxl,
      title: _tr('breif_delete_title'),
      message: _tr('breif_delete_body'),
      cancelLabel: _tr('cancel'),
      confirmLabel: _tr('breif_delete_confirm'),
      filledConfirmButton: true,
    );

    if (!confirmed) return;

    try {
      await ReelsService.deleteReel(reel.id);
      if (mounted) {
        setState(() {
          _myReels.removeWhere((r) => r.id == reel.id);
        });
        AppSnackBar.showSuccess(context, _tr('breif_delete_success'));
        widget.onReelDeleted?.call();
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : _tr('breif_delete_error'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final social = _mySocial;
    final stats = _stats;
    final availableUsd = stats?.availableBalanceUsd ?? 0.0;
    final minPayoutUsd = stats?.minPayoutUsd ?? 100.0;
    final progress = (availableUsd / (minPayoutUsd > 0 ? minPayoutUsd : 100.0)).clamp(0.0, 1.0);

    return Container(
      height: MediaQuery.of(context).size.height * 0.86,
      decoration: const BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: _isLoading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechCyan))
          : Column(
              children: [
                // Header Handle + Botones Bloqueados y Editar Perfil
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        onPressed: _openBlockedUsers,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white70,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.block_rounded, size: 15, color: Colors.orangeAccent),
                        label: Text(
                          'Bloqueados',
                          style: AppTypography.body(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                      Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _openEditProfile,
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.hextechCyan,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.edit_rounded, size: 15),
                        label: Text(
                          'Editar',
                          style: AppTypography.body(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),

                // Avatar + @username
                ProAvatarRing(
                  isPro: social?.isPro == true,
                  borderWidth: 2.5,
                  padding: 2.0,
                  child: SizedBox(
                    width: 54,
                    height: 54,
                    child: ClipOval(
                      child: (widget.userPhotoUrl != null && widget.userPhotoUrl!.trim().isNotEmpty)
                          ? Image.network(
                              widget.userPhotoUrl!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: Colors.white12,
                                alignment: Alignment.center,
                                child: const Icon(Icons.person_rounded, color: Colors.white70, size: 28),
                              ),
                            )
                          : Container(
                              color: Colors.white12,
                              alignment: Alignment.center,
                              child: const Icon(Icons.person_rounded, color: Colors.white70, size: 28),
                            ),
                    ),
                  ),
                ),
                if (social != null && social.username.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '@${social.username}',
                    style: AppTypography.display(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
                if (social != null && social.bio.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      social.bio,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.body(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                ],
                if (social != null && social.hasAnySocialLink) ...[
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _SocialLinksRow(profile: social),
                  ),
                ],
                if (widget.onUploadTap != null) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: SizedBox(
                      width: double.infinity,
                      height: 40,
                      child: ElevatedButton.icon(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          Navigator.pop(context);
                          widget.onUploadTap?.call();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.hextechCyan,
                          foregroundColor: Colors.black,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.add_rounded, size: 20),
                        label: Text(
                          'Subir Brief',
                          style: AppTypography.display(
                            fontWeight: FontWeight.w900,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),

                // Resumen de Métricas (Videos, Vistas Totales, Vistas Verificadas, Likes)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildStatCard(
                        _tr('breif_profile_videos'),
                        '${stats?.totalReels ?? _myReels.length}',
                        Icons.movie_outlined,
                      ),
                      _buildStatCard(
                        _tr('breif_profile_views'),
                        _formatCompactCount(stats?.totalViews ?? 0),
                        Icons.visibility_outlined,
                      ),
                      _buildStatCard(
                        'Verificadas',
                        _formatCompactCount(stats?.lifetimeVerifiedViews ?? 0),
                        Icons.verified_outlined,
                      ),
                      _buildStatCard(
                        _tr('breif_profile_likes'),
                        _formatCompactCount(stats?.totalLikes ?? 0),
                        Icons.favorite_border_rounded,
                      ),
                    ],
                  ),
                ),

                // Tarjeta compacta de Monetización ($0.01 / 1,000 vistas verificadas • Mín. $100 USD)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: (stats?.canWithdraw == true)
                            ? AppTheme.hextechGold.withValues(alpha: 0.7)
                            : AppTheme.hextechCyan.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Saldo disponible: \$${availableUsd.toStringAsFixed(4)} USD',
                                    style: AppTypography.display(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    '\$0.01 por cada 1,000 vistas verificadas (90% único)',
                                    style: AppTypography.body(color: Colors.white54, fontSize: 10.5),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                OutlinedButton(
                                  onPressed: _openCreatorAnalytics,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppTheme.hextechCyan,
                                    side: BorderSide(color: AppTheme.hextechCyan.withValues(alpha: 0.6)),
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  child: Text(
                                    'Métricas',
                                    style: AppTypography.body(fontSize: 11, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                ElevatedButton(
                                  onPressed: _openPayoutDialog,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: (stats?.canWithdraw == true)
                                        ? AppTheme.hextechGold
                                        : Colors.white12,
                                    foregroundColor: (stats?.canWithdraw == true)
                                        ? Colors.black
                                        : Colors.white70,
                                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  child: Text(
                                    'Retirar',
                                    style: AppTypography.body(fontSize: 11, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 5,
                            backgroundColor: Colors.white12,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              (stats?.canWithdraw == true) ? AppTheme.hextechGold : AppTheme.hextechCyan,
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Meta mínima de retiro: \$${minPayoutUsd.toStringAsFixed(0)} USD (${(progress * 100).toStringAsFixed(2)}%)',
                          style: AppTypography.body(color: Colors.white54, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ),

                // Tabs (Mis Videos, Me Gusta, Guardados)
                TabBar(
                  controller: _tabCtrl,
                  indicatorColor: AppTheme.hextechCyan,
                  labelColor: Colors.white,
                  unselectedLabelColor: Colors.white54,
                  tabs: [
                    Tab(icon: const Icon(Icons.grid_on_rounded), text: _tr('breif_profile_tab_mine')),
                    Tab(icon: const Icon(Icons.favorite_rounded), text: _tr('breif_profile_tab_liked')),
                    Tab(icon: const Icon(Icons.bookmark_rounded), text: _tr('breif_profile_tab_saved')),
                  ],
                ),

                // Tab Views
                Expanded(
                  child: TabBarView(
                    controller: _tabCtrl,
                    children: [
                      _buildReelsGrid(
                        _myReels,
                        emptyMsg: _tr('breif_profile_empty_mine'),
                        allowDelete: true,
                      ),
                      _buildReelsGrid(_likedReels, emptyMsg: _tr('breif_profile_empty_liked')),
                      _buildReelsGrid(_savedReels, emptyMsg: _tr('breif_profile_empty_saved')),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildStatCard(String label, String value, IconData icon) {
    return Column(
      children: [
        Icon(icon, color: AppTheme.hextechCyan, size: 20),
        const SizedBox(height: 4),
        Text(
          value,
          style: AppTypography.display(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
        ),
        Text(
          label,
          style: AppTypography.body(color: Colors.white54, fontSize: 11),
        ),
      ],
    );
  }

  Widget _buildReelsGrid(
    List<ReelModel> list, {
    required String emptyMsg,
    bool allowDelete = false,
  }) {
    if (list.isEmpty) {
      return Center(
        child: Text(emptyMsg, style: AppTypography.display(color: Colors.white54)),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
        childAspectRatio: 0.65,
      ),
      itemCount: list.length,
      itemBuilder: (context, index) {
        final reel = list[index];
        return GestureDetector(
          onTap: () => _playGridReel(reel),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: Colors.black45,
              border: Border.all(color: Colors.white12),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (reel.thumbnailUrl.isNotEmpty)
                  Image.network(
                    reel.thumbnailUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Center(
                      child: Icon(
                        Icons.play_circle_outline_rounded,
                        color: Colors.white.withValues(alpha: 0.4),
                        size: 32,
                      ),
                    ),
                  )
                else
                  Center(
                    child: Icon(
                      Icons.play_circle_outline_rounded,
                      color: Colors.white.withValues(alpha: 0.4),
                      size: 32,
                    ),
                  ),
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.7),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
                if (allowDelete && _moderationBadgeFor(reel) != null)
                  Positioned(
                    top: 5,
                    left: 5,
                    child: _moderationBadgeFor(reel)!,
                  ),
                if (allowDelete)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: GestureDetector(
                      onTap: () => _confirmDeleteReel(reel),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.delete_outline_rounded,
                          color: AppTheme.hextechCrimson,
                          size: 16,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  bottom: 6,
                  left: 6,
                  child: Row(
                    children: [
                      const Icon(Icons.visibility, color: Colors.white70, size: 12),
                      const SizedBox(width: 4),
                      Text(
                        _formatCompactCount(reel.viewsCount),
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ),
        );
      },
    );
  }
}

