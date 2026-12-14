part of '../../screens/reels_screen.dart';

// Item Individual del Reproductor
class _ReelPlayerItem extends StatefulWidget {
  final ReelModel reel;
  final VideoPlayerController? controller;
  final VoidCallback onDoubleTap;
  final VoidCallback onLike;
  final VoidCallback onSave;
  final VoidCallback onComments;
  final VoidCallback onVideoReplies;
  final ValueChanged<int> onRate;
  final VoidCallback onReport;
  final VoidCallback onFollow;
  final VoidCallback onOpenCreatorProfile;
  final VoidCallback onRotateFullscreen;

  const _ReelPlayerItem({
    required this.reel,
    required this.controller,
    required this.onDoubleTap,
    required this.onLike,
    required this.onSave,
    required this.onComments,
    required this.onVideoReplies,
    required this.onRate,
    required this.onReport,
    required this.onFollow,
    required this.onOpenCreatorProfile,
    required this.onRotateFullscreen,
  });

  @override
  State<_ReelPlayerItem> createState() => _ReelPlayerItemState();
}

class _ReelPlayerItemState extends State<_ReelPlayerItem> {
  List<Color> _ctaGradientForPlatform(String platform) {
    switch (platform.toLowerCase()) {
      case 'tiktok':
        return const [Color(0xFFEE1D52), Color(0xFF25F4EE)];
      case 'twitch':
        return const [AppColors.brandTwitch, Color(0xFF6441A5)];
      case 'kick':
        return const [AppColors.hextechGreen, Color(0xFF15803D)];
      case 'youtube':
        return const [AppColors.hextechCrimson, Color(0xFFB91C1C)];
      default:
        return const [AppTheme.hextechPink, AppTheme.hextechPurple];
    }
  }
  bool _showHeartAnimation = false;
  bool _showRatingOverlay = false;
  double _draftRating = 80;
  Timer? _ratingHideTimer;
  bool _isPausedManually = false;
  bool _isActionsExpanded = false;

  @override
  void initState() {
    super.initState();
    if (widget.reel.myRating > 0) {
      _draftRating = widget.reel.myRating.toDouble();
    }
  }

  @override
  void dispose() {
    _ratingHideTimer?.cancel();
    super.dispose();
  }

  void _scheduleHideRatingOverlay() {
    _ratingHideTimer?.cancel();
    _ratingHideTimer = Timer(const Duration(milliseconds: 4200), () {
      if (mounted) setState(() => _showRatingOverlay = false);
    });
  }

  void _openRatingOverlay() {
    HapticFeedback.selectionClick();
    setState(() {
      if (widget.reel.myRating > 0) {
        _draftRating = widget.reel.myRating.toDouble();
      }
      _showRatingOverlay = true;
    });
    _scheduleHideRatingOverlay();
  }

  void _triggerDoubleTap() {
    widget.onDoubleTap();
    setState(() => _showHeartAnimation = true);
    Future.delayed(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _showHeartAnimation = false);
    });
  }

  void _triggerScreenLongPress() {
    HapticFeedback.mediumImpact();
    if (_isActionsExpanded) {
      setState(() => _isActionsExpanded = false);
    }
    widget.onVideoReplies();
  }

  void _togglePlayPause() {
    if (_isActionsExpanded) {
      setState(() => _isActionsExpanded = false);
      return;
    }
    if (widget.controller == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (widget.controller!.value.isPlaying) {
        widget.controller!.pause();
        _isPausedManually = true;
      } else {
        widget.controller!.play();
        _isPausedManually = false;
      }
    });
  }

  void _toggleActionsMenu() {
    HapticFeedback.selectionClick();
    setState(() => _isActionsExpanded = !_isActionsExpanded);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final isInitialized = c != null && c.value.isInitialized;
    final lang = LanguageService.instance;
    final isLandscapeVideo = isInitialized && c.value.size.width > 0 && c.value.size.height > 0
        ? (c.value.size.width > c.value.size.height * 1.05)
        : widget.reel.isLandscape;
    final videoAspect = isInitialized && c.value.aspectRatio > 0
        ? c.value.aspectRatio
        : (isLandscapeVideo ? 16 / 9 : 9 / 16);
    final isDeviceLandscape = MediaQuery.of(context).orientation == Orientation.landscape;

    return GestureDetector(
      onTap: _togglePlayPause,
      onDoubleTap: _triggerDoubleTap,
      onLongPress: _triggerScreenLongPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Video Player en su proporción real exacta (sin recortar ni deformar ningún borde)
          if (isInitialized)
            Container(
              color: Colors.black,
              alignment: Alignment.center,
              child: AspectRatio(
                aspectRatio: videoAspect,
                child: VideoPlayer(c),
              ),
            )
          else
            Stack(
              fit: StackFit.expand,
              children: [
                if (widget.reel.thumbnailUrl.isNotEmpty)
                  Container(
                    color: Colors.black,
                    alignment: Alignment.center,
                    child: Image.network(
                      widget.reel.thumbnailUrl,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Container(color: Colors.black),
                    ),
                  )
                else
                  Container(color: Colors.black),
                const Center(
                  child: CircularProgressIndicator(color: AppTheme.hextechCyan, strokeWidth: 2),
                ),
              ],
            ),

          // Botón de rotación a pantalla completa cuando el video es horizontal y el teléfono está vertical
          if (isInitialized && isLandscapeVideo && !isDeviceLandscape)
            Positioned(
              right: 16,
              bottom: 136,
              child: HextechPressableScale(
                haptic: true,
                onTap: widget.onRotateFullscreen,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  decoration: BoxDecoration(
                    color: AppColors.hudDark.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppTheme.hextechCyan.withValues(alpha: 0.75),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.45),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.screen_rotation_rounded, color: AppTheme.hextechCyan, size: 16),
                      const SizedBox(width: 6),
                      Text(
                        'Horizontal',
                        style: AppTypography.body(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Gradiente superior sutil para legibilidad de la barra superior
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 110,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.7),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),

          // Gradiente inferior para legibilidad
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 240,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.88),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),

          // Ícono de Pausa animado suavemente cuando se pausa manualmente
          IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                opacity: _isPausedManually ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: AnimatedScale(
                  scale: _isPausedManually ? 1.0 : 0.75,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.hudDark.withValues(alpha: 0.65),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.2),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.45),
                          blurRadius: 18,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 52,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Animación de Corazón en Doble Tap con rebote elástico y glow
          if (_showHeartAnimation)
            IgnorePointer(
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.45, end: 1.25),
                  duration: const Duration(milliseconds: 360),
                  curve: Curves.elasticOut,
                  builder: (context, scale, child) {
                    return Transform.scale(
                      scale: scale,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.hextechCrimson.withValues(alpha: 0.45),
                              blurRadius: 32,
                              spreadRadius: 4,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.favorite_rounded,
                          color: AppTheme.hextechCrimson,
                          size: 92,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

          // Barra Interactiva de Calificación + Corazón (transición suave)
          Positioned(
            left: 18,
            right: 18,
            bottom: 146,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.2),
                    end: Offset.zero,
                  ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
                  child: child,
                ),
              ),
              child: _showRatingOverlay
                  ? GestureDetector(
                      key: const ValueKey('brief_rating_overlay_open'),
                      onTap: () {}, // Evita pausar el video al interactuar con la barra
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppColors.hudDark.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: _briefRatingAccentColor(_draftRating.round()).withValues(alpha: 0.8),
                            width: 1.4,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.55),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            // Opción 1: Simple Me Encanta (Corazón)
                            HextechPressableScale(
                              pressedScale: 0.86,
                              onTap: () {
                                HapticFeedback.lightImpact();
                                widget.onLike();
                                _scheduleHideRatingOverlay();
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: widget.reel.hasLiked
                                      ? AppTheme.hextechCrimson.withValues(alpha: 0.22)
                                      : Colors.white.withValues(alpha: 0.08),
                                  border: Border.all(
                                    color: widget.reel.hasLiked
                                        ? AppTheme.hextechCrimson
                                        : Colors.white24,
                                  ),
                                ),
                                child: Icon(
                                  widget.reel.hasLiked
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  color: widget.reel.hasLiked
                                      ? AppTheme.hextechCrimson
                                      : Colors.white,
                                  size: 21,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            // Opción 2: Barra colorida para calificar la jugada (1% - 100%)
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Califica esta jugada',
                                        style: AppTypography.display(
                                          color: Colors.white70,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        '${_draftRating.round()}%',
                                        style: AppTypography.display(
                                          color: _briefRatingAccentColor(_draftRating.round()),
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Stack(
                                    alignment: Alignment.centerLeft,
                                    children: [
                                      Container(
                                        height: 10,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(10),
                                          gradient: const LinearGradient(
                                            colors: _briefRatingGradientColors,
                                          ),
                                        ),
                                      ),
                                      SliderTheme(
                                        data: SliderTheme.of(context).copyWith(
                                          trackHeight: 10,
                                          activeTrackColor: Colors.transparent,
                                          inactiveTrackColor: Colors.black.withValues(alpha: 0.55),
                                          thumbColor: Colors.white,
                                          overlayColor: AppTheme.hextechCyan.withValues(alpha: 0.2),
                                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
                                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                                        ),
                                        child: Slider(
                                          min: 1,
                                          max: 100,
                                          value: _draftRating.clamp(1, 100),
                                          onChangeStart: (_) => _ratingHideTimer?.cancel(),
                                          onChanged: (v) {
                                            setState(() => _draftRating = v);
                                          },
                                          onChangeEnd: (v) {
                                            final score = v.round().clamp(1, 100);
                                            HapticFeedback.mediumImpact();
                                            widget.onRate(score);
                                            _scheduleHideRatingOverlay();
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('brief_rating_overlay_closed')),
            ),
          ),

          // Perfil del Creador en esquina inferior derecha con menú desplegable hacia arriba
          Positioned(
            right: 16,
            bottom: 20,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Menú desplegable hacia arriba (Corazón, Mensaje, Guardar, Reportar)
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  transitionBuilder: (child, animation) {
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.25),
                          end: Offset.zero,
                        ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
                        child: child,
                      ),
                    );
                  },
                  child: _isActionsExpanded
                      ? Container(
                          key: const ValueKey('breif_actions_open'),
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppColors.hudDark.withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(
                              color: AppTheme.hextechCyan.withValues(alpha: 0.35),
                              width: 1,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.45),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildActionButton(
                                icon: widget.reel.hasLiked
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                color: widget.reel.hasLiked ? AppTheme.hextechCrimson : Colors.white,
                                label: _formatCompactCount(widget.reel.currentLikes),
                                onTap: widget.onLike,
                                onLongPress: () {
                                  setState(() => _isActionsExpanded = false);
                                  _openRatingOverlay();
                                },
                              ),
                              const SizedBox(height: 12),
                              _buildActionButton(
                                icon: Icons.chat_bubble_outline_rounded,
                                color: Colors.white,
                                label: _formatCompactCount(widget.reel.currentComments),
                                onTap: () {
                                  setState(() => _isActionsExpanded = false);
                                  widget.onComments();
                                },
                              ),
                              const SizedBox(height: 12),
                              _buildActionButton(
                                icon: Icons.sports_kabaddi_rounded,
                                color: AppTheme.hextechCrimson,
                                label: _formatCompactCount(widget.reel.currentVideoReplies),
                                onTap: () {
                                  setState(() => _isActionsExpanded = false);
                                  widget.onVideoReplies();
                                },
                              ),
                              const SizedBox(height: 12),
                              _buildActionButton(
                                icon: widget.reel.hasSaved
                                    ? Icons.bookmark_rounded
                                    : Icons.bookmark_border_rounded,
                                color: widget.reel.hasSaved ? AppTheme.hextechGold : Colors.white,
                                label: _formatCompactCount(widget.reel.currentSaves),
                                onTap: widget.onSave,
                              ),
                              const SizedBox(height: 12),
                              _buildActionButton(
                                icon: Icons.flag_outlined,
                                color: Colors.white70,
                                label: lang.tr('breif_report'),
                                onTap: () {
                                  setState(() => _isActionsExpanded = false);
                                  widget.onReport();
                                },
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(key: ValueKey('breif_actions_closed')),
                ),

                // Avatar del creador (Botón desplegable con rebote y flecha rotatoria)
                HextechPressableScale(
                  pressedScale: 0.90,
                  onTap: _toggleActionsMenu,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.topCenter,
                    children: [
                      ProAvatarRing(
                        isPro: widget.reel.creatorIsPro,
                        borderWidth: _isActionsExpanded ? 2.6 : 2.3,
                        padding: 2.0,
                        child: ClipOval(
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: widget.reel.creatorAvatar.isNotEmpty
                                ? Image.network(
                                    widget.reel.creatorAvatar,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Container(
                                      color: AppTheme.cardDark,
                                      alignment: Alignment.center,
                                      child: const Icon(Icons.person_rounded, color: Colors.white70, size: 22),
                                    ),
                                  )
                                : Container(
                                    color: AppTheme.cardDark,
                                    alignment: Alignment.center,
                                    child: const Icon(Icons.person_rounded, color: Colors.white70, size: 22),
                                  ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: -8,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: _isActionsExpanded
                                ? AppTheme.hextechCyan
                                : AppColors.hudDark.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppTheme.hextechCyan.withValues(alpha: 0.8),
                              width: 1,
                            ),
                          ),
                          child: AnimatedRotation(
                            turns: _isActionsExpanded ? 0.5 : 0.0,
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            child: Icon(
                              Icons.keyboard_arrow_up_rounded,
                              size: 13,
                              color: _isActionsExpanded ? Colors.black : AppTheme.hextechCyan,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Información del Breif en la parte inferior izquierda (alineada con el perfil)
          Positioned(
            left: 16,
            right: 84,
            bottom: 20,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Insignia de Tendencia si el clip participa en el Reto de Hoy
                if (BriefEngagementService.instance.matchesTodayChallenge(
                  title: widget.reel.title,
                  description: widget.reel.description,
                )) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          AppTheme.hextechGold.withValues(alpha: 0.9),
                          const Color(0xFFFF8C00),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '🔥 Reto de hoy · #${BriefEngagementService.instance.getTodayChallenge().hashtag}',
                      style: AppTypography.display(
                        color: Colors.black,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],

                // Nombre de usuario (tappable para ir a su perfil) + botón (+) para seguir
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: GestureDetector(
                        onTap: widget.onOpenCreatorProfile,
                        child: Text(
                          '@${widget.reel.creatorUsername}',
                          style: AppTypography.display(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 15.5,
                            letterSpacing: 0.2,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (widget.reel.creatorWeeklyRank > 0) ...[
                      const SizedBox(width: 6),
                      _WeeklyRankBadge(
                        rank: widget.reel.creatorWeeklyRank,
                        compact: true,
                      ),
                    ],
                    const SizedBox(width: 8),
                    HextechPressableScale(
                      pressedScale: 0.86,
                      haptic: true,
                      onTap: widget.onFollow,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: widget.reel.isFollowing
                              ? Colors.white.withValues(alpha: 0.16)
                              : AppTheme.hextechCyan.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: widget.reel.isFollowing
                                ? Colors.white54
                                : AppTheme.hextechCyan,
                            width: 1.1,
                          ),
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          transitionBuilder: (child, anim) =>
                              ScaleTransition(scale: anim, child: child),
                          child: Icon(
                            widget.reel.isFollowing ? Icons.check_rounded : Icons.add_rounded,
                            key: ValueKey(widget.reel.isFollowing),
                            size: 14,
                            color: widget.reel.isFollowing ? Colors.white : AppTheme.hextechCyan,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),

                // Título
                Text(
                  widget.reel.title,
                  style: AppTypography.display(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (widget.reel.hasSocialCta) ...[
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      NativeService.openExternalUrl(widget.reel.ctaUrl);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: _ctaGradientForPlatform(widget.reel.ctaPlatform),
                        ),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: _ctaGradientForPlatform(widget.reel.ctaPlatform)
                                .first
                                .withValues(alpha: 0.45),
                            blurRadius: 10,
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.reel.isBoosted
                                ? Icons.rocket_launch_rounded
                                : Icons.open_in_new_rounded,
                            color: Colors.white,
                            size: 15,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            widget.reel.ctaButtonLabel,
                            style: AppTypography.display(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white, size: 11),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),

                // Estadísticas: Likes y Seguidores
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: widget.reel.hasLiked
                              ? AppTheme.hextechCrimson.withValues(alpha: 0.6)
                              : Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.reel.hasLiked
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 12,
                            color: widget.reel.hasLiked
                                ? AppTheme.hextechCrimson
                                : Colors.white70,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            lang.tr('breif_likes_label', {
                              'count': _formatCompactCount(widget.reel.currentLikes),
                            }),
                            style: AppTypography.body(
                              color: Colors.white.withValues(alpha: 0.9),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.people_outline_rounded,
                            size: 12,
                            color: AppTheme.hextechCyan,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            lang.tr('breif_followers_label', {
                              'count': _formatCompactCount(widget.reel.currentFollowers),
                            }),
                            style: AppTypography.body(
                              color: Colors.white.withValues(alpha: 0.9),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Pill de calificación promedio (tappable con rebote para abrir la barra)
                    HextechPressableScale(
                      pressedScale: 0.90,
                      onTap: _openRatingOverlay,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: widget.reel.myRating > 0
                                ? _briefRatingAccentColor(widget.reel.myRating).withValues(alpha: 0.7)
                                : Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.bolt_rounded,
                              size: 12,
                              color: widget.reel.myRating > 0
                                  ? _briefRatingAccentColor(widget.reel.myRating)
                                  : AppTheme.hextechGold,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              widget.reel.currentRatingCount > 0
                                  ? '${widget.reel.currentRatingAvg.round()}% (${_formatCompactCount(widget.reel.currentRatingCount)})'
                                  : 'Calificar',
                              style: AppTypography.body(
                                color: Colors.white.withValues(alpha: 0.92),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Barra de progreso inferior
          if (isInitialized)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: VideoProgressIndicator(
                c,
                allowScrubbing: true,
                colors: const VideoProgressColors(
                  playedColor: AppTheme.hextechCyan,
                  bufferedColor: Colors.white24,
                  backgroundColor: Colors.transparent,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    return HextechPressableScale(
      pressedScale: 0.85,
      haptic: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        child: Column(
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeOutBack,
                ),
                child: child,
              ),
              child: Icon(
                icon,
                key: ValueKey('${icon.codePoint}_${color.toARGB32()}'),
                color: color,
                size: 24,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: AppTypography.body(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

