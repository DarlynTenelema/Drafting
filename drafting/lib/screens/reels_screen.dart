import 'dart:async';
import 'dart:io';
import '../shared/widgets/hextech_ui.dart';
import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_player/video_player.dart';

import '../core/services/api_client.dart';
import '../core/services/brief_engagement_service.dart';
import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../core/services/reels_offline_cache_service.dart';
import '../core/services/reels_service.dart';
import '../shared/mixins/localized_state_mixin.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/pro_badge.dart';
import '../theme/app_theme.dart';
import 'store_screen.dart';

part '../features/reels/reel_player_item.dart';
part '../features/reels/reels_comments_sheet.dart';
part '../features/reels/reels_upload_sheet.dart';
part '../features/reels/reels_profile_sheet.dart';
part '../features/reels/reels_creator_profile_sheet.dart';
part '../features/reels/reels_video_players.dart';
part '../features/reels/reels_creator_tools.dart';
part '../features/reels/reels_moderation_sheets.dart';
part '../features/reels/reels_notifications_sheet.dart';
part '../features/reels/reels_leaderboard_sheet.dart';
part '../features/reels/reels_video_replies_sheet.dart';

class ReelsScreen extends StatefulWidget {
  final bool isTab;
  final bool isActive;
  final String? userPhotoUrl;
  final String? userEmail;
  final String? currentUserId;

  const ReelsScreen({
    super.key,
    this.isTab = true,
    this.isActive = true,
    this.userPhotoUrl,
    this.userEmail,
    this.currentUserId,
  });

  @override
  State<ReelsScreen> createState() => ReelsScreenState();
}

class ReelsScreenState extends State<ReelsScreen>
    with WidgetsBindingObserver, LocalizedStateMixin<ReelsScreen> {
  static const String _authorizedAdminEmail = '0805409802d@gmail.com';
  static const int _promoInterval = 6;

  bool get _isAuthorizedAdmin =>
      (widget.userEmail ?? '').trim().toLowerCase() == _authorizedAdminEmail;

  late PageController _pageController;
  final List<ReelModel> _reels = [];
  final Map<int, VideoPlayerController> _controllers = {};
  final Map<String, String> _viewTokens = {};
  final Set<String> _impressionsSent = {};
  final Set<String> _verifiedViewsSent = {};
  final Map<String, int> _watchedAccumulatedMs = {};
  final Map<String, int> _lastObservedPosMs = {};
  final Map<int, VoidCallback> _progressListeners = {};

  int _currentIndex = 0;
  int _currentPageIndex = 0;
  bool _isLoading = true;
  bool _hasError = false;
  bool _isLoadingMore = false;
  bool _isOpeningLandscape = false;
  bool _isOfflineMode = false;
  bool _showChallengeBanner = true;
  int _unreadNotificationsCount = 0;
  String? _nextCursor;
  String _feedSeed = '';

  int get _totalFeedPages {
    if (_reels.isEmpty) return 0;
    if (_reels.length < _promoInterval) return _reels.length + 1;
    return _reels.length + (_reels.length ~/ _promoInterval);
  }

  bool _isPromoPage(int pageIndex) {
    if (_reels.isEmpty) return false;
    if (_reels.length < _promoInterval) return pageIndex == _reels.length;
    return (pageIndex + 1) % (_promoInterval + 1) == 0;
  }

  int _reelIndexFromPage(int pageIndex) {
    if (_reels.length < _promoInterval) return pageIndex;
    return pageIndex - (pageIndex ~/ (_promoInterval + 1));
  }

  /// Abre el modal de subida (opcionalmente pre-llenado con un reto) desde deep-links o notificaciones.
  void openUploadWithChallenge([BriefChallenge? challenge]) {
    if (!mounted) return;
    _openUploadReel(challenge: challenge ?? BriefEngagementService.instance.getTodayChallenge());
  }

  /// Abre la bandeja de actividad/notificaciones de Brief (o un video específico si viene en el push).
  Future<void> openNotificationsInbox({String? reelId}) async {
    if (!mounted) return;
    if (reelId != null && reelId.trim().isNotEmpty) {
      final reel = await ReelsService.getReelById(reelId.trim());
      if (mounted && reel != null) {
        HextechModalSheet.show(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.black,
          builder: (_) => _SingleReelPlayerSheet(reel: reel),
        );
        _refreshUnreadNotificationsCount();
        return;
      }
    }
    _openNotificationsSheet();
  }

  /// Refresca silenciosamente el contador de notificaciones sin leer (sin molestar al usuario).
  Future<void> refreshUnreadNotificationsBadge() => _refreshUnreadNotificationsCount();

  Future<void> _refreshUnreadNotificationsCount() async {
    try {
      final page = await ReelsService.getMyNotifications();
      if (mounted) {
        setState(() => _unreadNotificationsCount = page.unreadCount);
      }
    } catch (_) {}
  }

  void _openNotificationsSheet() {
    HapticFeedback.selectionClick();
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ReelsNotificationsBottomSheet(
        onUnreadChanged: (count) {
          if (mounted) setState(() => _unreadNotificationsCount = count);
        },
      ),
    );
  }

  String _generateFeedSeed() {
    final rand = Random().nextInt(1 << 30);
    return '${DateTime.now().microsecondsSinceEpoch}-$rand';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController = PageController();
    _fetchReels();
    _refreshUnreadNotificationsCount();
  }

  @override
  void didUpdateWidget(covariant ReelsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive && !widget.isActive) {
      // Pausar reproducción inmediatamente al cambiar de pestaña en IndexedStack
      _controllers[_currentIndex]?.pause();
      _restorePortraitOrientation();
    } else if (!oldWidget.isActive && widget.isActive) {
      _refreshUnreadNotificationsCount();
      if (!_isPromoPage(_currentPageIndex)) {
        final ctrl = _controllers[_currentIndex];
        if (ctrl != null && ctrl.value.isInitialized) {
          ctrl.play();
          _startVerifiedViewTracking(_currentIndex, ctrl);
        }
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _restorePortraitOrientation();
    _pageController.dispose();
    _disposeAllControllers();
    super.dispose();
  }

  void _restorePortraitOrientation() {
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _syncAllowedOrientationsForIndex(int index) {
    if (!widget.isActive || index < 0 || index >= _reels.length) {
      _restorePortraitOrientation();
      return;
    }
    final reel = _reels[index];
    final ctrl = _controllers[index];
    final isLandscapeVideo = _isControllerLandscape(ctrl, reel);
    if (isLandscapeVideo) {
      // Permitir giro físico automático del teléfono cuando el video es horizontal
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
  }

  bool _isControllerLandscape(VideoPlayerController? c, ReelModel reel) {
    if (c != null && c.value.isInitialized && c.value.size.width > 0 && c.value.size.height > 0) {
      return c.value.size.width > c.value.size.height * 1.05;
    }
    return reel.isLandscape;
  }

  Future<void> _openLandscapeFullscreen(ReelModel reel, VideoPlayerController? controller) async {
    if (controller == null || !controller.value.isInitialized || _isOpeningLandscape) return;
    _isOpeningLandscape = true;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _LandscapeVideoPlayerPage(
          reel: reel,
          controller: controller,
        ),
      ),
    );
    _isOpeningLandscape = false;
    if (mounted) {
      _syncAllowedOrientationsForIndex(_currentIndex);
      if (widget.isActive && controller.value.isInitialized && !controller.value.isPlaying) {
        controller.play();
      }
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _controllers[_currentIndex]?.pause();
    }
  }

  void _disposeAllControllers() {
    _progressListeners.forEach((idx, listener) {
      _controllers[idx]?.removeListener(listener);
    });
    _progressListeners.clear();
    for (final c in _controllers.values) {
      c.dispose();
    }
    _controllers.clear();
  }

  Future<void> _startVerifiedViewTracking(int index, VideoPlayerController controller) async {
    if (!widget.isActive || index < 0 || index >= _reels.length) return;
    final reel = _reels[index];
    if (_verifiedViewsSent.contains(reel.id)) return;

    // 1. Obtener token firmado con timestamp real del servidor
    if (!_viewTokens.containsKey(reel.id)) {
      final token = await ReelsService.startViewSession(reel.id);
      if (!mounted) return;
      if (token != null && token.isNotEmpty) {
        _viewTokens[reel.id] = token;
      }
    }

    // 2. Acumular tiempo real reproducido (anti-scrubbing: ignora saltos manuales de barra)
    if (_progressListeners.containsKey(index)) {
      controller.removeListener(_progressListeners[index]!);
    }

    _lastObservedPosMs[reel.id] = controller.value.position.inMilliseconds;

    void listener() {
      if (_verifiedViewsSent.contains(reel.id)) return;
      if (!widget.isActive || index != _currentIndex) return;
      if (!controller.value.isInitialized || !controller.value.isPlaying) {
        _lastObservedPosMs[reel.id] = controller.value.position.inMilliseconds;
        return;
      }
      final totalMs = controller.value.duration.inMilliseconds;
      if (totalMs <= 0) return;

      final posMs = controller.value.position.inMilliseconds;
      final prevMs = _lastObservedPosMs[reel.id] ?? posMs;
      _lastObservedPosMs[reel.id] = posMs;

      final deltaMs = posMs - prevMs;
      // Solo acumular avances naturales de reproducción (<= 1.5s entre ticks; ignora adelantos manuales)
      if (deltaMs > 0 && deltaMs <= 1500) {
        final accumulated = (_watchedAccumulatedMs[reel.id] ?? 0) + deltaMs;
        _watchedAccumulatedMs[reel.id] = accumulated;

        final realPercent = ((accumulated / totalMs) * 100).round();

        // Registrar impresión ligera tras 1.5s reales de reproducción para que el algoritmo
        // recuerde que este video ya fue visto (sin contar como vista verificada monetizable).
        if (accumulated >= 1500 && !_impressionsSent.contains(reel.id) && realPercent < 90) {
          _impressionsSent.add(reel.id);
          final watchedSec = (accumulated / 1000).round().clamp(1, 30);
          ReelsService.recordView(
            reel.id,
            watchedSeconds: watchedSec,
            watchedPercent: realPercent.clamp(10, 89),
          );
        }

        if (realPercent >= 90) {
          _impressionsSent.add(reel.id);
          _verifiedViewsSent.add(reel.id);
          final watchedSec = (accumulated / 1000).round();
          ReelsService.recordView(
            reel.id,
            viewToken: _viewTokens[reel.id],
            watchedSeconds: watchedSec,
            watchedPercent: realPercent.clamp(90, 100),
          );
        }
      }
    }

    _progressListeners[index] = listener;
    controller.addListener(listener);
  }

  Future<void> _fetchReels() async {
    _feedSeed = _generateFeedSeed();
    setState(() {
      _isLoading = true;
      _hasError = false;
      _isOfflineMode = false;
      _nextCursor = null;
    });
    _disposeAllControllers();

    try {
      final page = await ReelsService.getFeedPage(seed: _feedSeed);

      if (mounted) {
        setState(() {
          _reels
            ..clear()
            ..addAll(page.reels);
          _nextCursor = page.nextCursor;
          if (page.seed != null && page.seed!.isNotEmpty) {
            _feedSeed = page.seed!;
          }
          _isLoading = false;
          _hasError = false;
          _isOfflineMode = false;
          _currentIndex = 0;
        });

        // Precargar en caché offline FIFO (solo si tiene Drafting Pass activo)
        ReelsOfflineCacheService.instance.enqueueBatch(page.reels, maxBatch: 8);

        if (_reels.isNotEmpty) {
          _initControllerAtIndex(0);
          if (_reels.length > 1) {
            _initControllerAtIndex(1);
          }
        }
      }
    } catch (_) {
      // Fallback automático a Reels Offline para suscriptores de Drafting Pass
      final hasPass = await ReelsOfflineCacheService.instance.hasActivePass();
      if (hasPass) {
        final offlineReels = await ReelsOfflineCacheService.instance.loadOfflineFeed();
        if (offlineReels.isNotEmpty && mounted) {
          setState(() {
            _reels
              ..clear()
              ..addAll(offlineReels);
            _nextCursor = null;
            _isLoading = false;
            _hasError = false;
            _isOfflineMode = true;
            _currentIndex = 0;
          });
          _initControllerAtIndex(0);
          if (_reels.length > 1) {
            _initControllerAtIndex(1);
          }
          return;
        }
      }

      if (mounted) {
        setState(() {
          _reels.clear();
          _isLoading = false;
          _hasError = true;
          _isOfflineMode = false;
        });
      }
    }
  }

  Future<void> _loadMoreReels() async {
    if (_isOfflineMode || _isLoadingMore || _nextCursor == null || _nextCursor!.isEmpty) return;
    _isLoadingMore = true;

    try {
      final existingIds = _reels.map((r) => r.id).toList();
      final page = await ReelsService.getFeedPage(
        cursor: _nextCursor,
        seed: _feedSeed,
        excludeIds: existingIds,
      );
      if (!mounted) return;

      final existingSet = existingIds.toSet();
      final fresh = page.reels.where((r) => !existingSet.contains(r.id)).toList();

      setState(() {
        _reels.addAll(fresh);
        _nextCursor = fresh.isNotEmpty ? page.nextCursor : null;
      });

      if (fresh.isNotEmpty) {
        ReelsOfflineCacheService.instance.enqueueBatch(fresh, maxBatch: 6);
      }
    } catch (_) {
      // Silencioso en paginación secundaria para no interrumpir la reproducción actual
    } finally {
      _isLoadingMore = false;
    }
  }

  Future<void> _initControllerAtIndex(int index) async {
    if (index < 0 || index >= _reels.length) return;
    if (_controllers.containsKey(index)) return;

    final reel = _reels[index];
    if (reel.videoUrl.isEmpty) return;

    // Si existe en caché local, reproducir desde disco (0 ms de carga y funciona sin internet)
    final localFile = await ReelsOfflineCacheService.instance.getLocalVideoFile(reel.id);
    if (!mounted || _controllers.containsKey(index)) return;

    final controller = localFile != null
        ? VideoPlayerController.file(localFile)
        : VideoPlayerController.networkUrl(Uri.parse(reel.videoUrl));

    // Si no estaba en caché aún, encolar en segundo plano para usuarios Drafting Pass
    if (localFile == null && !_isOfflineMode) {
      ReelsOfflineCacheService.instance.enqueueReelForCache(reel);
    }

    _controllers[index] = controller;
    controller.initialize().then((_) {
      if (!mounted) return;
      controller.setLooping(true);
      controller.setVolume(1.0);
      if (index == _currentIndex && widget.isActive) {
        controller.play();
        if (!_isOfflineMode) {
          _startVerifiedViewTracking(index, controller);
        }
        _syncAllowedOrientationsForIndex(index);
      }
      setState(() {});
    }).catchError((err) {
      debugPrint('Error inicializando video Breif: $err');
    });
  }

  void _onPageChanged(int pageIndex) {
    // 1. Pausar video anterior
    _controllers[_currentIndex]?.pause();

    if (_isPromoPage(pageIndex)) {
      setState(() {
        _currentPageIndex = pageIndex;
      });
      _restorePortraitOrientation();
      return;
    }

    final index = _reelIndexFromPage(pageIndex);
    if (index < 0 || index >= _reels.length) return;

    setState(() {
      _currentPageIndex = pageIndex;
      _currentIndex = index;
    });

    // 2. Reproducir el actual
    final currentCtrl = _controllers[index];
    if (currentCtrl != null && currentCtrl.value.isInitialized) {
      currentCtrl.seekTo(Duration.zero);
      if (widget.isActive) {
        currentCtrl.play();
        _startVerifiedViewTracking(index, currentCtrl);
      }
    } else {
      _initControllerAtIndex(index);
    }
    _syncAllowedOrientationsForIndex(index);

    // 3. Pre-cargar el siguiente video
    if (index + 1 < _reels.length) {
      _initControllerAtIndex(index + 1);
    }

    // 4. Cargar más Breifs automáticamente al acercarse al final del feed
    if (index >= _reels.length - 2) {
      _loadMoreReels();
    }

    // 5. Liberar memoria de videos que estén a más de 1 posición de distancia
    final keysToRemove = <int>[];
    _controllers.forEach((idx, ctrl) {
      if ((idx - index).abs() > 1) {
        final listener = _progressListeners.remove(idx);
        if (listener != null) {
          ctrl.removeListener(listener);
        }
        ctrl.dispose();
        keysToRemove.add(idx);
      }
    });
    for (final k in keysToRemove) {
      _controllers.remove(k);
    }
  }

  Future<void> _handleLike(ReelModel reel) async {
    HapticFeedback.lightImpact();
    setState(() {
      reel.hasLiked = !reel.hasLiked;
      reel.currentLikes = (reel.currentLikes + (reel.hasLiked ? 1 : -1)).clamp(0, 999999999);
    });

    try {
      final res = await ReelsService.toggleLike(reel.id);
      if (mounted && res['likes_count'] != null) {
        setState(() {
          reel.currentLikes = (res['likes_count'] as num).toInt();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          reel.hasLiked = !reel.hasLiked;
          reel.currentLikes = (reel.currentLikes + (reel.hasLiked ? 1 : -1)).clamp(0, 999999999);
        });
      }
    }
  }

  Future<void> _handleSave(ReelModel reel) async {
    HapticFeedback.selectionClick();
    setState(() {
      reel.hasSaved = !reel.hasSaved;
      reel.currentSaves = (reel.currentSaves + (reel.hasSaved ? 1 : -1)).clamp(0, 999999999);
    });

    try {
      final res = await ReelsService.toggleSave(reel.id);
      if (mounted) {
        if (res['saves_count'] != null) {
          setState(() {
            reel.currentSaves = (res['saves_count'] as num).toInt();
          });
        }
        AppSnackBar.showInfo(
          context,
          reel.hasSaved ? tr('breif_saved_added') : tr('breif_saved_removed'),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          reel.hasSaved = !reel.hasSaved;
          reel.currentSaves = (reel.currentSaves + (reel.hasSaved ? 1 : -1)).clamp(0, 999999999);
        });
      }
    }
  }

  Future<void> _handleRate(ReelModel reel, int score) async {
    final prevRating = reel.myRating;
    setState(() {
      reel.myRating = score;
    });
    try {
      final res = await ReelsService.rateReel(reel.id, score);
      if (mounted) {
        setState(() {
          reel.myRating = (res['my_rating'] as num?)?.toInt() ?? score;
          reel.currentRatingAvg = (res['rating_avg'] as num?)?.toDouble() ?? reel.currentRatingAvg;
          reel.currentRatingCount = (res['rating_count'] as num?)?.toInt() ?? reel.currentRatingCount;
        });
        AppSnackBar.showSuccess(context, '⚡ Calificaste esta jugada con ${reel.myRating}%');
      }
    } catch (_) {
      if (mounted) {
        setState(() => reel.myRating = prevRating);
      }
    }
  }

  void _openVideoReplies(ReelModel reel) {
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ReelsVideoRepliesBottomSheet(
        parentReel: reel,
        currentUserId: widget.currentUserId,
        isAdmin: _isAuthorizedAdmin,
        onCountChanged: () {
          if (mounted) setState(() {});
        },
        onRequestUploadNew: () => _openUploadReel(),
      ),
    );
  }

  void _openWeeklyLeaderboard() {
    HapticFeedback.selectionClick();
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _ReelsWeeklyLeaderboardSheet(),
    );
  }

  void _openComments(ReelModel reel) {
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _CommentsBottomSheet(
        reel: reel,
        currentUserId: widget.currentUserId,
        isAdmin: _isAuthorizedAdmin,
        onCommentAdded: () {
          if (mounted) {
            setState(() {
              reel.currentComments += 1;
            });
          }
        },
        onCommentDeleted: () {
          if (mounted) {
            setState(() {
              reel.currentComments = (reel.currentComments - 1).clamp(0, 999999999);
            });
          }
        },
      ),
    );
  }

  void _handleReport(ReelModel reel) {
    final reasons = <Map<String, String>>[
      {'key': 'nsfw_gore', 'label': tr('breif_report_nsfw_gore')},
      {'key': 'harassment_hate', 'label': tr('breif_report_harassment_hate')},
      {'key': 'impersonation_stolen', 'label': tr('breif_report_impersonation_stolen')},
      {'key': 'spam', 'label': tr('breif_report_spam')},
      {'key': 'off_topic', 'label': tr('breif_report_off_topic')},
    ];

    HextechModalSheet.show(
      context: context,
      backgroundColor: AppTheme.cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('breif_report_title'),
                  style: AppTypography.display(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  tr('breif_report_subtitle'),
                  style: AppTypography.body(color: Colors.white60, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                ...reasons.map((item) {
                  final isSevere = item['key'] == 'nsfw_gore';
                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    leading: Icon(
                      isSevere ? Icons.warning_amber_rounded : Icons.flag_outlined,
                      color: AppTheme.hextechCrimson,
                      size: 20,
                    ),
                    title: Text(
                      item['label']!,
                      style: AppTypography.body(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: isSevere ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    onTap: () async {
                      Navigator.pop(sheetCtx);
                      try {
                        final msg = await ReelsService.reportReel(reel.id, reason: item['key']!);
                        if (mounted) {
                          AppSnackBar.showSuccess(context, msg);
                          if (isSevere) {
                            setState(() {
                              _reels.removeWhere((r) => r.id == reel.id);
                            });
                          }
                        }
                      } catch (e) {
                        if (mounted) {
                          AppSnackBar.showError(
                            context,
                            e is ApiException ? e.message : tr('breif_report_error'),
                          );
                        }
                      }
                    },
                  );
                }),
                const Divider(color: Colors.white12, height: 18),
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  leading: const Icon(Icons.block_rounded, color: Colors.orangeAccent, size: 20),
                  title: Text(
                    tr('breif_block_creator', {'user': reel.creatorUsername}),
                    style: AppTypography.body(
                      color: Colors.orangeAccent,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    tr('breif_block_creator_desc'),
                    style: AppTypography.body(color: Colors.white54, fontSize: 11.5),
                  ),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    try {
                      final res = await ReelsService.toggleBlockUser(reel.creatorId);
                      if (mounted) {
                        final isBlocked = res['blocked'] == true;
                        final msg = res['message']?.toString() ?? tr('breif_block_creator', {'user': reel.creatorUsername});
                        AppSnackBar.showSuccess(context, msg);
                        if (isBlocked) {
                          setState(() {
                            _reels.removeWhere((r) => r.creatorId == reel.creatorId);
                          });
                        }
                      }
                    } catch (e) {
                      if (mounted) {
                        AppSnackBar.showError(
                          context,
                          e is ApiException ? e.message : tr('breif_block_error'),
                        );
                      }
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _handleFollow(ReelModel reel) async {
    HapticFeedback.lightImpact();
    final prevFollowing = reel.isFollowing;
    final nextFollowing = !prevFollowing;
    setState(() {
      for (final item in _reels) {
        if (item.creatorId == reel.creatorId) {
          item.isFollowing = nextFollowing;
          item.currentFollowers = (item.currentFollowers + (nextFollowing ? 1 : -1)).clamp(0, 999999999);
        }
      }
    });

    try {
      final res = await ReelsService.toggleFollow(reel.creatorId);
      final serverFollowing = res['following'] == true;
      final serverFollowers = (res['followers_count'] as num?)?.toInt();
      if (mounted) {
        setState(() {
          for (final item in _reels) {
            if (item.creatorId == reel.creatorId) {
              item.isFollowing = serverFollowing;
              if (serverFollowers != null) {
                item.currentFollowers = serverFollowers;
              }
            }
          }
        });
        AppSnackBar.showInfo(
          context,
          serverFollowing
              ? tr('breif_following_snack', {'user': reel.creatorUsername})
              : tr('breif_unfollow_snack', {'user': reel.creatorUsername}),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          for (final item in _reels) {
            if (item.creatorId == reel.creatorId) {
              item.isFollowing = prevFollowing;
              item.currentFollowers = (item.currentFollowers + (prevFollowing ? 1 : -1)).clamp(0, 999999999);
            }
          }
        });
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo actualizar el seguimiento',
        );
      }
    }
  }

  void _openCreatorProfile(ReelModel reel) {
    final fallbackReels = _reels.where((r) => r.creatorId == reel.creatorId).toList();
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _CreatorProfileBottomSheet(
        reel: reel,
        initialReels: fallbackReels,
        onToggleFollow: () => _handleFollow(reel),
      ),
    );
  }

  static const String _ugcGuidelinesAcceptedKey = 'breif_ugc_guidelines_accepted_v1';

  Future<void> _openUploadReel({BriefChallenge? challenge}) async {
    final prefs = await SharedPreferences.getInstance();
    final accepted = prefs.getBool(_ugcGuidelinesAcceptedKey) == true;
    if (!accepted && mounted) {
      final agreed = await HextechDialog.show<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: AppTheme.cardDark,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              const Icon(Icons.verified_user_rounded, color: AppTheme.hextechCyan, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Normas de la Comunidad',
                  style: AppTypography.display(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Para mantener Drafting seguro para todos los invocadores, está estrictamente prohibido:',
                style: AppTypography.body(color: Colors.white70, fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 10),
              Text(
                '• Contenido sexual explícito (+18) o desnudez.\n'
                '• Gore real, violencia extrema o autolesiones.\n'
                '• Discriminación, racismo, acoso o lenguaje de odio.\n'
                '• Todos los videos pasan verificación automática antes de publicarse.',
                style: AppTypography.body(color: Colors.white, fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: 10),
              Text(
                'Incumplir estas reglas conlleva la eliminación inmediata del contenido y el baneo permanente de la cuenta y dispositivo.',
                style: AppTypography.body(
                  color: Colors.orangeAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx, false),
              child: Text(tr('cancel'), style: const TextStyle(color: Colors.white60)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogCtx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechCyan,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Aceptar y continuar', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (agreed != true) return;
      await prefs.setBool(_ugcGuidelinesAcceptedKey, true);
    }

    if (!mounted) return;
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _UploadReelBottomSheet(
        initialChallenge: challenge,
        onSuccess: () => _fetchReels(),
      ),
    );
  }

  void _openWeeklyChallengesSheet() {
    HapticFeedback.selectionClick();
    final weekChallenges = BriefEngagementService.instance.getCurrentWeekChallenges();
    final today = BriefEngagementService.instance.getTodayChallenge();
    final weekNum = BriefEngagementService.instance.currentRotationWeek();

    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(ctx).size.height * 0.78,
          padding: const EdgeInsets.all(20),
          decoration: const BoxDecoration(
            color: AppTheme.cardDark,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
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
                          'RETOS DE LA SEMANA $weekNum',
                          style: AppTypography.display(
                            color: AppTheme.hextechGold,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Genera tendencia y hazte viral',
                          style: AppTypography.display(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Sube un clip de 5–60s, lleva seguidores a tus redes y gana \$1.00 USD por cada 1,000 visualizaciones.',
                style: AppTypography.body(color: Colors.white70, fontSize: 12.5, height: 1.35),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: ListView.separated(
                  itemCount: weekChallenges.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final ch = weekChallenges[i];
                    final isToday = ch.id == today.id;
                    return InkWell(
                      onTap: () {
                        Navigator.pop(ctx);
                        _openUploadReel(challenge: ch);
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: isToday
                              ? AppTheme.hextechCyan.withValues(alpha: 0.14)
                              : Colors.white.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isToday ? AppTheme.hextechCyan : Colors.white12,
                            width: isToday ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(ch.emoji, style: const TextStyle(fontSize: 24)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (isToday)
                                        Container(
                                          margin: const EdgeInsets.only(right: 6),
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppTheme.hextechCyan,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            'HOY',
                                            style: AppTypography.display(
                                              color: Colors.black,
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          ),
                                        ),
                                      Text(
                                        '#${ch.hashtag}',
                                        style: AppTypography.body(
                                          color: AppTheme.hextechGold,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    ch.title,
                                    style: AppTypography.display(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    ch.subtitle,
                                    style: AppTypography.body(color: Colors.white60, fontSize: 11.5),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.arrow_forward_ios_rounded, color: AppTheme.hextechCyan, size: 15),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFeedChallengePromoCard() {
    final today = BriefEngagementService.instance.getTodayChallenge();
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF07111F),
            Color(0xFF0E1B30),
            Color(0xFF150E26),
          ],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(24, 110, 24, 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.hextechGold.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.65)),
            ),
            child: Text(
              '🔥 RETO DE HOY · #${today.hashtag.toUpperCase()}',
              style: AppTypography.display(
                color: AppTheme.hextechGold,
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(today.emoji, style: const TextStyle(fontSize: 52)),
          const SizedBox(height: 14),
          Text(
            today.title,
            textAlign: TextAlign.center,
            style: AppTypography.display(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w900,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            today.subtitle,
            textAlign: TextAlign.center,
            style: AppTypography.body(color: Colors.white70, fontSize: 14, height: 1.45),
          ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.hextechCyan.withValues(alpha: 0.35)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.rocket_launch_rounded, color: AppTheme.hextechCyan, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Hazte viral y lleva seguidores directo a tu TikTok, Twitch o YouTube.',
                        style: AppTypography.body(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.monetization_on_rounded, color: AppTheme.hextechGold, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Gana \$1.00 USD por cada 1,000 visualizaciones verificadas en Brief.',
                        style: AppTypography.body(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: () => _openUploadReel(challenge: today),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechCyan,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.add_circle_rounded, size: 22),
              label: Text(
                'Participar y subir mi video',
                style: AppTypography.display(fontWeight: FontWeight.w900, fontSize: 15),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _openWeeklyChallengesSheet,
            child: Text(
              'Ver todos los retos de esta semana →',
              style: AppTypography.display(
                color: AppTheme.hextechGold,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openOfflineSettingsSheet() async {
    HapticFeedback.selectionClick();
    final hasPass = await ReelsOfflineCacheService.instance.hasActivePass();
    final stats = await ReelsOfflineCacheService.instance.getStats();
    bool enabled = await ReelsOfflineCacheService.instance.isOfflineCachingEnabled();
    if (!mounted) return;

    HextechModalSheet.show(
      context: context,
      backgroundColor: AppTheme.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.offline_pin_rounded, color: AppTheme.hextechEmerald, size: 24),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Reels Sin Conexión',
                            style: AppTypography.display(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, color: Colors.white54),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (!hasPass) ...[
                      Text(
                        'Guarda automáticamente hasta 100 videos recientes (máx. 400 MB) para ver Reels incluso sin internet. Exclusivo de Drafting Pass.',
                        style: AppTypography.body(fontSize: 13.5, color: Colors.white70, height: 1.4),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => StoreScreen(onDataChanged: () {}),
                              ),
                            );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.hextechCyan,
                            foregroundColor: Colors.black,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: const Icon(Icons.auto_awesome_rounded, size: 20),
                          label: Text(
                            'Probar 7 días gratis (sin tarjeta)',
                            style: AppTypography.display(fontWeight: FontWeight.w800, fontSize: 14.5),
                          ),
                        ),
                      ),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${stats.cachedCount} / ${stats.maxVideos} videos guardados',
                                  style: AppTypography.display(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Espacio usado: ${stats.totalMb.toStringAsFixed(1)} MB / ${stats.maxMb.toStringAsFixed(0)} MB (rotación automática)',
                                  style: AppTypography.body(fontSize: 12, color: Colors.white60),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: AppTheme.hextechEmerald,
                        title: Text(
                          'Guardar Reels automáticamente',
                          style: AppTypography.display(color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          'Reemplaza el video más viejo al llegar al límite',
                          style: AppTypography.body(color: Colors.white54, fontSize: 12),
                        ),
                        value: enabled,
                        onChanged: (val) async {
                          await ReelsOfflineCacheService.instance.setOfflineCachingEnabled(val);
                          setModalState(() => enabled = val);
                        },
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await ReelsOfflineCacheService.instance.clearCache();
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            AppSnackBar.showSuccess(context, 'Caché offline limpiado correctamente.');
                          }
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        label: const Text('Limpiar caché offline'),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openProfile() {
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _ReelsProfileBottomSheet(
        userPhotoUrl: widget.userPhotoUrl,
        onReelDeleted: () => _fetchReels(),
      ),
    );
  }

  void _openAdminPanel() {
    if (!_isAuthorizedAdmin) return;
    HapticFeedback.selectionClick();
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _ReelsAdminBottomSheet(
        onFeedChanged: () => _fetchReels(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Feed de Video
          if (_isLoading)
            const Center(
              child: CircularProgressIndicator(color: AppTheme.hextechCyan),
            )
          else if (_hasError)
            _buildErrorState()
          else if (_reels.isEmpty)
            _buildEmptyState()
          else
            PageView.builder(
              controller: _pageController,
              scrollDirection: Axis.vertical,
              onPageChanged: _onPageChanged,
              itemCount: _totalFeedPages,
              itemBuilder: (context, pageIndex) {
                if (_isPromoPage(pageIndex)) {
                  return _buildFeedChallengePromoCard();
                }
                final reelIdx = _reelIndexFromPage(pageIndex);
                final reel = _reels[reelIdx];
                final controller = _controllers[reelIdx];
                return _ReelPlayerItem(
                  reel: reel,
                  controller: controller,
                  onDoubleTap: () => _handleLike(reel),
                  onLike: () => _handleLike(reel),
                  onSave: () => _handleSave(reel),
                  onComments: () => _openComments(reel),
                  onVideoReplies: () => _openVideoReplies(reel),
                  onRate: (score) => _handleRate(reel, score),
                  onReport: () => _handleReport(reel),
                  onFollow: () => _handleFollow(reel),
                  onOpenCreatorProfile: () => _openCreatorProfile(reel),
                  onRotateFullscreen: () => _openLandscapeFullscreen(reel, controller),
                );
              },
            ),

          // Top Bar Superpuesta
          SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: const LinearGradient(
                                colors: [AppTheme.hextechCrimson, AppTheme.hextechPink],
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: AppTheme.hextechCrimson.withValues(alpha: 0.4),
                                  blurRadius: 8,
                                ),
                              ],
                            ),
                            child: const Icon(Icons.movie_filter_rounded, color: Colors.white, size: 16),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            tr('breif_title'),
                            style: AppTypography.display(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: 0.5,
                            ),
                          ),
                          if (_isOfflineMode) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppTheme.hextechEmerald.withValues(alpha: 0.25),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: AppTheme.hextechEmerald.withValues(alpha: 0.7),
                                ),
                              ),
                              child: Text(
                                'OFFLINE',
                                style: AppTypography.display(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.hextechEmerald,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      Row(
                        children: [
                          if (_isAuthorizedAdmin)
                            IconButton(
                              icon: const Icon(
                                Icons.admin_panel_settings_rounded,
                                color: AppTheme.hextechGold,
                                size: 22,
                              ),
                              tooltip: 'Panel Admin',
                              onPressed: _openAdminPanel,
                            ),
                          IconButton(
                            icon: Icon(
                              Icons.offline_pin_rounded,
                              color: _isOfflineMode ? AppTheme.hextechEmerald : Colors.white70,
                              size: 22,
                            ),
                            tooltip: 'Reels sin conexión',
                            onPressed: _openOfflineSettingsSheet,
                          ),
                          // Botón Ranking Semanal (Top 10 Brief + Corona)
                          IconButton(
                            onPressed: _openWeeklyLeaderboard,
                            tooltip: 'Ranking Semanal Brief',
                            icon: const Icon(
                              Icons.emoji_events_rounded,
                              color: AppTheme.hextechGold,
                              size: 22,
                            ),
                          ),
                          // Botón Actividad / Notificaciones de Brief (con badge de no leídas)
                          IconButton(
                            onPressed: _openNotificationsSheet,
                            tooltip: 'Actividad de Brief',
                            icon: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                const Icon(
                                  Icons.notifications_none_rounded,
                                  color: Colors.white,
                                  size: 23,
                                ),
                                if (_unreadNotificationsCount > 0)
                                  Positioned(
                                    right: -4,
                                    top: -4,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                                      decoration: BoxDecoration(
                                        color: AppTheme.hextechCrimson,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: Colors.black, width: 1.2),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        _unreadNotificationsCount > 99
                                            ? '99+'
                                            : '$_unreadNotificationsCount',
                                        style: AppTypography.display(
                                          color: Colors.white,
                                          fontSize: 9,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          // Botón Subir Breif
                          IconButton(
                            onPressed: () => _openUploadReel(),
                            tooltip: tr('breif_upload_tooltip'),
                            icon: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppTheme.hextechCyan.withValues(alpha: 0.2),
                                border: Border.all(color: AppTheme.hextechCyan, width: 1.5),
                              ),
                              child: const Icon(Icons.add_rounded, color: AppTheme.hextechCyan, size: 20),
                            ),
                          ),
                          const SizedBox(width: 4),
                          // Botón Mi Perfil con foto del usuario
                          GestureDetector(
                            onTap: _openProfile,
                            child: _buildUserAvatar(widget.userPhotoUrl, size: 34),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_showChallengeBanner && !_isPromoPage(_currentPageIndex))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: _buildDailyChallengePill(),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDailyChallengePill() {
    final today = BriefEngagementService.instance.getTodayChallenge();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xCC0B1220),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.55)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 10,
          ),
        ],
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: _openWeeklyChallengesSheet,
            child: Text(today.emoji, style: const TextStyle(fontSize: 18)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: _openWeeklyChallengesSheet,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'RETO DE HOY · #${today.hashtag}',
                    style: AppTypography.display(
                      color: AppTheme.hextechGold,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                    ),
                  ),
                  Text(
                    today.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.display(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: () => _openUploadReel(challenge: today),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppTheme.hextechCyan,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Subir',
                style: AppTypography.display(
                  color: Colors.black,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          GestureDetector(
            onTap: () => setState(() => _showChallengeBanner = false),
            child: const Icon(Icons.close_rounded, color: Colors.white54, size: 16),
          ),
        ],
      ),
    );
  }

  Widget _buildUserAvatar(String? photoUrl, {double size = 34}) {
    final hasPhoto = photoUrl != null && photoUrl.trim().isNotEmpty;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: AppTheme.hextechCyan.withValues(alpha: 0.8),
          width: 1.5,
        ),
      ),
      child: ClipOval(
        child: hasPhoto
            ? Image.network(
                photoUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _buildAvatarFallback(size),
              )
            : _buildAvatarFallback(size),
      ),
    );
  }

  Widget _buildAvatarFallback(double size) {
    return Container(
      color: AppTheme.cardDark,
      alignment: Alignment.center,
      child: Icon(
        Icons.person_outline_rounded,
        color: Colors.white,
        size: size * 0.58,
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.video_collection_outlined, size: 64, color: Colors.white.withValues(alpha: 0.3)),
            const SizedBox(height: 16),
            Text(
              tr('breif_empty_title'),
              textAlign: TextAlign.center,
              style: AppTypography.display(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: _openUploadReel,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechCyan,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.add_rounded),
              label: Text(
                tr('breif_empty_btn'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off_rounded, size: 58, color: Colors.white.withValues(alpha: 0.35)),
            const SizedBox(height: 16),
            Text(
              tr('breif_error_title'),
              textAlign: TextAlign.center,
              style: AppTypography.display(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _fetchReels,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.hextechCyan,
                side: const BorderSide(color: AppTheme.hextechCyan),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr('breif_retry'), style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatCompactCount(int value) {
  if (value >= 1000000) {
    return '${(value / 1000000).toStringAsFixed(1).replaceAll('.0', '')}M';
  }
  if (value >= 1000) {
    return '${(value / 1000).toStringAsFixed(1).replaceAll('.0', '')}K';
  }
  return '$value';
}
