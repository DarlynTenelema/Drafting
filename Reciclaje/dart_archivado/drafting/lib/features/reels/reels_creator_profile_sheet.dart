part of '../../screens/reels_screen.dart';

// Modal de Perfil Público de un Creador (al presionar @username)
class _CreatorProfileBottomSheet extends StatefulWidget {
  final ReelModel reel;
  final List<ReelModel> initialReels;
  final VoidCallback onToggleFollow;

  const _CreatorProfileBottomSheet({
    required this.reel,
    required this.initialReels,
    required this.onToggleFollow,
  });

  @override
  State<_CreatorProfileBottomSheet> createState() => _CreatorProfileBottomSheetState();
}

class _CreatorProfileBottomSheetState extends State<_CreatorProfileBottomSheet> {
  CreatorReelsProfile? _profile;
  bool _isLoading = true;

  String _tr(String key, [Map<String, String>? params]) => LanguageService.instance.tr(key, params);

  @override
  void initState() {
    super.initState();
    _loadCreatorProfile();
  }

  Future<void> _loadCreatorProfile() async {
    try {
      final profile = await ReelsService.getUserProfile(widget.reel.creatorId);
      if (mounted) {
        setState(() {
          _profile = profile;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reel = widget.reel;
    final social = _profile?.social;
    final username = (_profile?.username.isNotEmpty == true)
        ? _profile!.username
        : reel.creatorUsername;
    final avatarUrl = (_profile?.profilePic.isNotEmpty == true)
        ? _profile!.profilePic
        : reel.creatorAvatar;
    final reelsList = _profile?.reels ?? widget.initialReels;
    final totalViews = _profile?.stats?.totalViews ??
        reelsList.fold<int>(0, (sum, item) => sum + item.viewsCount);
    final totalLikes = _profile?.stats?.totalLikes ??
        reelsList.fold<int>(0, (sum, item) => sum + item.currentLikes);
    final totalVideos = _profile?.stats?.totalReels ?? reelsList.length;
    final followersCount = _profile?.stats?.followersCount ?? reel.currentFollowers;

    return Container(
      height: MediaQuery.of(context).size.height * 0.78,
      decoration: const BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Avatar + @username + Bio + Links sociales + Botón Seguir
          ProAvatarRing(
            isPro: social?.isPro == true || reel.creatorIsPro,
            borderWidth: 2.8,
            padding: 2.2,
            child: SizedBox(
              width: 62,
              height: 62,
              child: ClipOval(
                child: avatarUrl.isNotEmpty
                    ? Image.network(
                        avatarUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          color: Colors.white12,
                          alignment: Alignment.center,
                          child: const Icon(Icons.person_rounded, color: Colors.white70, size: 34),
                        ),
                      )
                    : Container(
                        color: Colors.white12,
                        alignment: Alignment.center,
                        child: const Icon(Icons.person_rounded, color: Colors.white70, size: 34),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '@$username',
            style: AppTypography.display(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (social != null && social.bio.isNotEmpty) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                social.bio,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.body(color: Colors.white70, fontSize: 12.5),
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
          const SizedBox(height: 10),
          ElevatedButton.icon(
            onPressed: () {
              widget.onToggleFollow();
              setState(() {});
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: reel.isFollowing ? Colors.white12 : AppTheme.hextechCyan,
              foregroundColor: reel.isFollowing ? Colors.white : Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color: reel.isFollowing ? Colors.white30 : AppTheme.hextechCyan,
                ),
              ),
            ),
            icon: Icon(reel.isFollowing ? Icons.check_rounded : Icons.add_rounded, size: 18),
            label: Text(
              reel.isFollowing ? _tr('breif_following') : _tr('breif_follow'),
              style: AppTypography.display(fontWeight: FontWeight.bold, fontSize: 13.5),
            ),
          ),
          const SizedBox(height: 12),

          // Métricas del creador (incluye contador de Vistas Totales)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildCreatorStat(
                  _tr('breif_profile_views'),
                  _formatCompactCount(totalViews),
                ),
                _buildCreatorStat(
                  _tr('breif_profile_followers'),
                  _formatCompactCount(followersCount),
                ),
                _buildCreatorStat(
                  _tr('breif_profile_likes'),
                  _formatCompactCount(totalLikes),
                ),
                _buildCreatorStat(
                  _tr('breif_profile_videos'),
                  '$totalVideos',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Colors.white12),

          // Grid de videos del creador (tappable para reproducir)
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechCyan))
                : reelsList.isEmpty
                    ? Center(
                        child: Text(
                          _tr('breif_profile_empty_creator'),
                          style: AppTypography.display(color: Colors.white54),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.all(12),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 0.65,
                        ),
                        itemCount: reelsList.length,
                        itemBuilder: (context, index) {
                          final item = reelsList[index];
                          return GestureDetector(
                            onTap: () {
                              HextechModalSheet.show(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.black,
                                builder: (_) => _SingleReelPlayerSheet(reel: item),
                              );
                            },
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.black45,
                                  border: Border.all(color: Colors.white12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (item.thumbnailUrl.isNotEmpty)
                                      Image.network(
                                        item.thumbnailUrl,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Center(
                                          child: Icon(
                                            Icons.play_circle_outline_rounded,
                                            color: Colors.white.withValues(alpha: 0.4),
                                            size: 30,
                                          ),
                                        ),
                                      )
                                    else
                                      Center(
                                        child: Icon(
                                          Icons.play_circle_outline_rounded,
                                          color: Colors.white.withValues(alpha: 0.4),
                                          size: 30,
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
                                    Positioned(
                                      bottom: 6,
                                      left: 6,
                                      child: Row(
                                        children: [
                                          const Icon(Icons.visibility, color: Colors.white70, size: 12),
                                          const SizedBox(width: 4),
                                          Text(
                                            _formatCompactCount(item.viewsCount),
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.bold,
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
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildCreatorStat(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          style: AppTypography.display(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          label,
          style: AppTypography.body(color: Colors.white54, fontSize: 11.5),
        ),
      ],
    );
  }
}

