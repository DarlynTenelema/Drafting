part of '../../screens/reels_screen.dart';

// ==============================================================================
// REPRODUCTOR HORIZONTAL FULLSCREEN (BOTÓN DE ROTACIÓN)
// ==============================================================================

class _LandscapeVideoPlayerPage extends StatefulWidget {
  final ReelModel reel;
  final VideoPlayerController controller;

  const _LandscapeVideoPlayerPage({
    required this.reel,
    required this.controller,
  });

  @override
  State<_LandscapeVideoPlayerPage> createState() => _LandscapeVideoPlayerPageState();
}

class _LandscapeVideoPlayerPageState extends State<_LandscapeVideoPlayerPage> {
  bool _showOverlay = true;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _togglePlayPause() {
    if (!widget.controller.value.isInitialized) return;
    setState(() {
      if (widget.controller.value.isPlaying) {
        widget.controller.pause();
      } else {
        widget.controller.play();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final aspect = c.value.isInitialized && c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => setState(() => _showOverlay = !_showOverlay),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: aspect,
                child: VideoPlayer(c),
              ),
            ),
            if (_showOverlay) ...[
              Positioned(
                top: 16,
                left: 16,
                right: 16,
                child: SafeArea(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '${widget.reel.title} • @${widget.reel.creatorUsername}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.display(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            shadows: const [Shadow(color: Colors.black, blurRadius: 8)],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton.icon(
                        onPressed: () => Navigator.of(context).pop(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xCC0B1220),
                          foregroundColor: AppTheme.hextechCyan,
                          side: const BorderSide(color: AppTheme.hextechCyan),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        ),
                        icon: const Icon(Icons.screen_rotation_rounded, size: 16),
                        label: const Text('Vertical'),
                      ),
                    ],
                  ),
                ),
              ),
              Center(
                child: IconButton(
                  onPressed: _togglePlayPause,
                  iconSize: 64,
                  icon: Icon(
                    c.value.isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: VideoProgressIndicator(
                  c,
                  allowScrubbing: true,
                  colors: const VideoProgressColors(
                    playedColor: AppTheme.hextechCyan,
                    bufferedColor: Colors.white24,
                    backgroundColor: Colors.white12,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ==============================================================================
// REPRODUCTOR INDIVIDUAL DESDE GRID DE PERFIL
// ==============================================================================

class _SingleReelPlayerSheet extends StatefulWidget {
  final ReelModel reel;

  const _SingleReelPlayerSheet({required this.reel});

  @override
  State<_SingleReelPlayerSheet> createState() => _SingleReelPlayerSheetState();
}

class _SingleReelPlayerSheetState extends State<_SingleReelPlayerSheet> {
  VideoPlayerController? _controller;

  @override
  void initState() {
    super.initState();
    if (widget.reel.videoUrl.isNotEmpty) {
      _controller = VideoPlayerController.networkUrl(Uri.parse(widget.reel.videoUrl))
        ..initialize().then((_) {
          if (!mounted) return;
          _controller?.setLooping(true);
          _controller?.play();
          setState(() {});
        });
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final initialized = c != null && c.value.isInitialized;
    final isLandscape = initialized && c.value.size.width > 0 && c.value.size.height > 0
        ? (c.value.size.width > c.value.size.height * 1.05)
        : widget.reel.isLandscape;
    final aspect = initialized && c.value.aspectRatio > 0 ? c.value.aspectRatio : (isLandscape ? 16 / 9 : 9 / 16);

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.88,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (initialized)
            GestureDetector(
              onTap: () {
                setState(() {
                  if (c.value.isPlaying) {
                    c.pause();
                  } else {
                    c.play();
                  }
                });
              },
              child: Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: AspectRatio(aspectRatio: aspect, child: VideoPlayer(c)),
              ),
            )
          else
            const Center(child: CircularProgressIndicator(color: AppTheme.hextechCyan)),
          Positioned(
            top: 14,
            left: 14,
            right: 14,
            child: SafeArea(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      widget.reel.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.display(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        shadows: const [Shadow(color: Colors.black, blurRadius: 8)],
                      ),
                    ),
                  ),
                  if (initialized && isLandscape)
                    IconButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            fullscreenDialog: true,
                            builder: (_) => _LandscapeVideoPlayerPage(reel: widget.reel, controller: c),
                          ),
                        );
                      },
                      icon: const Icon(Icons.screen_rotation_rounded, color: AppTheme.hextechCyan),
                      tooltip: 'Ver en horizontal',
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
          if (initialized)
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
}

