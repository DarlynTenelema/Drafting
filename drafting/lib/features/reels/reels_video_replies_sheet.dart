part of '../../screens/reels_screen.dart';

// ==============================================================================
// CAJA APARTE DE RESPUESTAS EN VIDEO / DUELOS ("⚔️ Superar esta jugada")
// CON MINI BUSCADOR EN RESPUESTAS Y EN TUS PROPIOS VIDEOS
// ==============================================================================

class _ReelsVideoRepliesBottomSheet extends StatefulWidget {
  final ReelModel parentReel;
  final String? currentUserId;
  final bool isAdmin;
  final VoidCallback onCountChanged;
  final VoidCallback onRequestUploadNew;

  const _ReelsVideoRepliesBottomSheet({
    required this.parentReel,
    required this.currentUserId,
    required this.isAdmin,
    required this.onCountChanged,
    required this.onRequestUploadNew,
  });

  @override
  State<_ReelsVideoRepliesBottomSheet> createState() =>
      _ReelsVideoRepliesBottomSheetState();
}

class _ReelsVideoRepliesBottomSheetState
    extends State<_ReelsVideoRepliesBottomSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<ReelVideoReplyModel> _replies = [];
  bool _isLoading = true;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _loadReplies();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadReplies({String query = ''}) async {
    try {
      final list = await ReelsService.getVideoReplies(
        widget.parentReel.id,
        query: query,
      );
      if (mounted) {
        setState(() {
          _replies = list;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _onSearchChanged(String val) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 280), () {
      _loadReplies(query: val);
    });
  }

  Future<void> _openMyVideoPicker() async {
    final created = await HextechModalSheet.show<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PickMyVideoForDuelSheet(
        parentReel: widget.parentReel,
        onUploadNew: () {
          Navigator.pop(context); // cerrar picker
          Navigator.pop(context); // cerrar sheet de duelos
          widget.onRequestUploadNew();
        },
      ),
    );
    if (created == true && mounted) {
      widget.parentReel.currentVideoReplies += 1;
      widget.onCountChanged();
      _loadReplies(query: _searchCtrl.text);
    }
  }

  Future<void> _deleteReply(ReelVideoReplyModel item) async {
    try {
      await ReelsService.deleteVideoReply(widget.parentReel.id, item.replyReelId);
      if (!mounted) return;
      setState(() {
        _replies.removeWhere((r) => r.replyReelId == item.replyReelId);
      });
      widget.parentReel.currentVideoReplies =
          (widget.parentReel.currentVideoReplies - 1).clamp(0, 999999);
      widget.onCountChanged();
      AppSnackBar.showSuccess(context, 'Respuesta en video eliminada');
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo eliminar',
        );
      }
    }
  }

  void _playReply(ReelModel reel) {
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black,
      builder: (_) => _SingleReelPlayerSheet(reel: reel),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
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
              padding: const EdgeInsets.fromLTRB(18, 0, 12, 8),
              child: Row(
                children: [
                  const Icon(Icons.sports_kabaddi_rounded, color: AppTheme.hextechCrimson, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Duelos de Jugada (${_replies.length})',
                          style: AppTypography.display(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '¿Tienes una jugada mejor que @${widget.parentReel.creatorUsername}?',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
            // Mini buscador de respuestas en video
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                controller: _searchCtrl,
                onChanged: _onSearchChanged,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Buscar duelo por título o @creador...',
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 12.5),
                  prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.hextechCyan, size: 19),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, color: Colors.white54, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            _loadReplies();
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.05),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Colors.white12),
                  ),
                ),
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechCyan))
                  : _replies.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 30),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.sports_kabaddi_rounded,
                                  size: 52,
                                  color: Colors.white.withValues(alpha: 0.25),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Nadie ha retado esta jugada todavía',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.display(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Presume tu mejor clip de la misma jugada y demuestra quién la hace más limpia.',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.body(color: Colors.white54, fontSize: 12.5),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: _replies.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final item = _replies[idx];
                            final reel = item.replyReel;
                            if (reel == null) return const SizedBox.shrink();
                            final canDelete = widget.isAdmin ||
                                (widget.currentUserId != null &&
                                    widget.currentUserId == item.userId);
                            return InkWell(
                              onTap: () => _playReply(reel),
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.04),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: Colors.white12),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: reel.thumbnailUrl.isNotEmpty
                                          ? Image.network(
                                              reel.thumbnailUrl,
                                              width: 52,
                                              height: 68,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) => _replyThumbFallback(),
                                            )
                                          : _replyThumbFallback(),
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
                                                  '@${reel.creatorUsername}',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: AppTypography.display(
                                                    color: AppTheme.hextechCyan,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                              if (reel.creatorWeeklyRank > 0) ...[
                                                const SizedBox(width: 6),
                                                _WeeklyRankBadge(
                                                  rank: reel.creatorWeeklyRank,
                                                  compact: true,
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 2),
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
                                          if (item.caption.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              '"${item.caption}"',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppTypography.body(color: Colors.white70, fontSize: 11.5),
                                            ),
                                          ],
                                          const SizedBox(height: 4),
                                          Text(
                                            '❤️ ${_formatCompactCount(reel.currentLikes)} · 👁️ ${_formatCompactCount(reel.viewsCount)}${reel.currentRatingCount > 0 ? ' · ⚡ ${reel.currentRatingAvg.round()}%' : ''}',
                                            style: AppTypography.body(color: Colors.white54, fontSize: 11),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (canDelete)
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded,
                                            color: Colors.redAccent, size: 19),
                                        onPressed: () => _deleteReply(item),
                                      )
                                    else
                                      const Icon(Icons.play_circle_fill_rounded,
                                          color: AppTheme.hextechCyan, size: 26),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: _openMyVideoPicker,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.hextechCrimson,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: const Icon(Icons.sports_kabaddi_rounded, size: 20),
                    label: Text(
                      'Responder con mi jugada',
                      style: AppTypography.display(fontWeight: FontWeight.w800, fontSize: 14.5),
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

  Widget _replyThumbFallback() => Container(
        width: 52,
        height: 68,
        color: Colors.white10,
        child: const Icon(Icons.movie_rounded, color: Colors.white38, size: 22),
      );
}

// ==============================================================================
// SELECTOR DE MIS PROPIOS VIDEOS CON MINI BUSCADOR (PARA CREAR DUELO RÁPIDO)
// ==============================================================================

class _PickMyVideoForDuelSheet extends StatefulWidget {
  final ReelModel parentReel;
  final VoidCallback onUploadNew;

  const _PickMyVideoForDuelSheet({
    required this.parentReel,
    required this.onUploadNew,
  });

  @override
  State<_PickMyVideoForDuelSheet> createState() =>
      _PickMyVideoForDuelSheetState();
}

class _PickMyVideoForDuelSheetState extends State<_PickMyVideoForDuelSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _captionCtrl = TextEditingController();
  List<ReelModel> _allMyReels = [];
  List<ReelModel> _filtered = [];
  ReelModel? _selected;
  bool _isLoading = true;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _loadMyReels();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _captionCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMyReels() async {
    try {
      final data = await ReelsService.getMyUploadedReels();
      final list = ((data['reels'] as List<ReelModel>?) ?? [])
          .where((r) => r.id != widget.parentReel.id)
          .toList();
      if (mounted) {
        setState(() {
          _allMyReels = list;
          _filtered = list;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _applyFilter(String q) {
    final clean = q.trim().toLowerCase();
    setState(() {
      if (clean.isEmpty) {
        _filtered = _allMyReels;
      } else {
        _filtered = _allMyReels.where((r) {
          return r.title.toLowerCase().contains(clean) ||
              r.description.toLowerCase().contains(clean) ||
              r.championName.toLowerCase().contains(clean);
        }).toList();
      }
    });
  }

  Future<void> _submit() async {
    if (_selected == null || _isSubmitting) return;
    setState(() => _isSubmitting = true);
    try {
      await ReelsService.createVideoReply(
        widget.parentReel.id,
        _selected!.id,
        caption: _captionCtrl.text.trim(),
      );
      if (mounted) {
        AppSnackBar.showSuccess(context, '⚔️ ¡Tu jugada ya fue publicada como duelo!');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo publicar el duelo',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.82,
        padding: const EdgeInsets.all(18),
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
                  child: Text(
                    'Elige uno de tus Briefs',
                    style: AppTypography.display(
                      color: Colors.white,
                      fontSize: 17.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // Mini buscador rápido entre todos los videos del usuario
            TextField(
              controller: _searchCtrl,
              onChanged: _applyFilter,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Buscar en tus videos (título, #tag, campeón)...',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 12.5),
                prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.hextechCyan, size: 19),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.05),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechCyan))
                  : _filtered.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _allMyReels.isEmpty
                                    ? 'Aún no has subido ningún Brief'
                                    : 'No encontramos videos con "${_searchCtrl.text}"',
                                style: AppTypography.body(color: Colors.white60, fontSize: 13),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: widget.onUploadNew,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.hextechCyan,
                                  side: const BorderSide(color: AppTheme.hextechCyan),
                                ),
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('Subir un Brief nuevo'),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          itemCount: _filtered.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final r = _filtered[idx];
                            final isSelected = _selected?.id == r.id;
                            return InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _selected = r);
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? AppTheme.hextechCyan.withValues(alpha: 0.16)
                                      : Colors.white.withValues(alpha: 0.04),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isSelected ? AppTheme.hextechCyan : Colors.white12,
                                    width: isSelected ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: r.thumbnailUrl.isNotEmpty
                                          ? Image.network(r.thumbnailUrl,
                                              width: 44, height: 56, fit: BoxFit.cover)
                                          : Container(
                                              width: 44,
                                              height: 56,
                                              color: Colors.white10,
                                              child: const Icon(Icons.movie_rounded,
                                                  color: Colors.white38, size: 20),
                                            ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            r.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTypography.display(
                                              color: Colors.white,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '👁️ ${_formatCompactCount(r.viewsCount)} · ❤️ ${_formatCompactCount(r.currentLikes)}',
                                            style: AppTypography.body(color: Colors.white54, fontSize: 11),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      isSelected
                                          ? Icons.check_circle_rounded
                                          : Icons.radio_button_unchecked_rounded,
                                      color: isSelected ? AppTheme.hextechCyan : Colors.white38,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _captionCtrl,
              maxLength: 140,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Mensaje opcional (ej. "Mira cómo la hice yo más limpio 🔥")',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                counterText: '',
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                OutlinedButton(
                  onPressed: widget.onUploadNew,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Subir nuevo'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: ElevatedButton(
                      onPressed: (_selected == null || _isSubmitting) ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.hextechCyan,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: _isSubmitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(color: Colors.black, strokeWidth: 2),
                            )
                          : const Text(
                              'Publicar duelo',
                              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5),
                            ),
                    ),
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
