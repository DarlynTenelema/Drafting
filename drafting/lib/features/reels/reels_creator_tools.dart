part of '../../screens/reels_screen.dart';

// ==============================================================================
// LINKS SOCIALES DEL CREADOR (TWITCH, TIKTOK, YOUTUBE, INSTAGRAM, KICK)
// ==============================================================================

class _SocialLinksRow extends StatelessWidget {
  final CreatorSocialProfile profile;

  const _SocialLinksRow({required this.profile});

  @override
  Widget build(BuildContext context) {
    final items = <Map<String, dynamic>>[
      if (profile.twitchUrl.isNotEmpty)
        {'label': 'Twitch', 'url': profile.twitchUrl, 'color': AppColors.brandTwitch, 'icon': Icons.live_tv_rounded},
      if (profile.tiktokUrl.isNotEmpty)
        {'label': 'TikTok', 'url': profile.tiktokUrl, 'color': AppColors.hextechPink, 'icon': Icons.music_note_rounded},
      if (profile.facebookUrl.isNotEmpty)
        {'label': 'Facebook', 'url': profile.facebookUrl, 'color': AppColors.brandFacebook, 'icon': Icons.public_rounded},
      if (profile.youtubeUrl.isNotEmpty)
        {'label': 'YouTube', 'url': profile.youtubeUrl, 'color': AppColors.brandYoutube, 'icon': Icons.play_arrow_rounded},
      if (profile.kickUrl.isNotEmpty)
        {'label': 'Kick', 'url': profile.kickUrl, 'color': AppColors.brandKick, 'icon': Icons.bolt_rounded},
      if (profile.instagramUrl.isNotEmpty)
        {'label': 'Instagram', 'url': profile.instagramUrl, 'color': AppColors.brandInstagram, 'icon': Icons.camera_alt_rounded},
    ];

    if (items.isEmpty) return const SizedBox.shrink();

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: items.map((item) {
        final color = item['color'] as Color;
        return InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            NativeService.openExternalUrl(item['url'] as String);
          },
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: color.withValues(alpha: 0.7)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(item['icon'] as IconData, color: color, size: 14),
                const SizedBox(width: 5),
                Text(
                  item['label'] as String,
                  style: AppTypography.body(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 3),
                const Icon(Icons.open_in_new_rounded, color: Colors.white54, size: 11),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}

// ==============================================================================
// MODAL EDITAR PERFIL DE CREADOR (BIO + TWITCH / TIKTOK / REDES)
// ==============================================================================

class _EditCreatorProfileDialog extends StatefulWidget {
  final CreatorSocialProfile initial;

  const _EditCreatorProfileDialog({required this.initial});

  @override
  State<_EditCreatorProfileDialog> createState() => _EditCreatorProfileDialogState();
}

class _EditCreatorProfileDialogState extends State<_EditCreatorProfileDialog> {
  late final TextEditingController _bioCtrl;
  late final TextEditingController _twitchCtrl;
  late final TextEditingController _tiktokCtrl;
  late final TextEditingController _youtubeCtrl;
  late final TextEditingController _kickCtrl;
  late final TextEditingController _instagramCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _bioCtrl = TextEditingController(text: widget.initial.bio);
    _twitchCtrl = TextEditingController(text: widget.initial.twitchUrl);
    _tiktokCtrl = TextEditingController(text: widget.initial.tiktokUrl);
    _youtubeCtrl = TextEditingController(text: widget.initial.youtubeUrl);
    _kickCtrl = TextEditingController(text: widget.initial.kickUrl);
    _instagramCtrl = TextEditingController(text: widget.initial.instagramUrl);
  }

  @override
  void dispose() {
    _bioCtrl.dispose();
    _twitchCtrl.dispose();
    _tiktokCtrl.dispose();
    _youtubeCtrl.dispose();
    _kickCtrl.dispose();
    _instagramCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final updated = await ReelsService.updateCreatorProfile(
        bio: _bioCtrl.text.trim(),
        twitchUrl: _twitchCtrl.text.trim(),
        tiktokUrl: _tiktokCtrl.text.trim(),
        youtubeUrl: _youtubeCtrl.text.trim(),
        kickUrl: _kickCtrl.text.trim(),
        instagramUrl: _instagramCtrl.text.trim(),
      );
      if (mounted) {
        AppSnackBar.showSuccess(context, 'Perfil actualizado correctamente');
        Navigator.of(context).pop(updated);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo guardar el perfil',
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
        height: MediaQuery.of(context).size.height * 0.78,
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
                Text(
                  'Editar Perfil de Creador',
                  style: AppTypography.display(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  TextField(
                    controller: _bioCtrl,
                    maxLines: 3,
                    maxLength: 220,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    decoration: const InputDecoration(
                      labelText: 'Descripción / Bio',
                      hintText: 'Cuéntale a la comunidad qué juegas o cuándo haces directo...',
                      labelStyle: TextStyle(color: Colors.white70),
                      hintStyle: TextStyle(color: Colors.white38),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildLinkField(_twitchCtrl, 'Twitch', 'https://twitch.tv/tu_canal', Icons.live_tv_rounded),
                  const SizedBox(height: 10),
                  _buildLinkField(_tiktokCtrl, 'TikTok', 'https://tiktok.com/@tu_usuario', Icons.music_note_rounded),
                  const SizedBox(height: 10),
                  _buildLinkField(_youtubeCtrl, 'YouTube', 'https://youtube.com/@tu_canal', Icons.play_arrow_rounded),
                  const SizedBox(height: 10),
                  _buildLinkField(_kickCtrl, 'Kick', 'https://kick.com/tu_canal', Icons.bolt_rounded),
                  const SizedBox(height: 10),
                  _buildLinkField(_instagramCtrl, 'Instagram', 'https://instagram.com/tu_usuario', Icons.camera_alt_rounded),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.hextechCyan,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(color: Colors.black, strokeWidth: 2),
                      )
                    : const Text('Guardar cambios', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLinkField(TextEditingController ctrl, String label, String hint, IconData icon) {
    return TextField(
      controller: ctrl,
      keyboardType: TextInputType.url,
      style: const TextStyle(color: Colors.white, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: Icon(icon, color: AppTheme.hextechCyan, size: 19),
        labelStyle: const TextStyle(color: Colors.white70),
        hintStyle: const TextStyle(color: Colors.white30, fontSize: 12),
        border: const OutlineInputBorder(),
      ),
    );
  }
}

// ==============================================================================
// MODAL SOLICITUD DE RETIRO ($100 USD MÍNIMO) E HISTORIAL
// ==============================================================================

class _PayoutRequestDialog extends StatefulWidget {
  final UserReelsStats stats;

  const _PayoutRequestDialog({required this.stats});

  @override
  State<_PayoutRequestDialog> createState() => _PayoutRequestDialogState();
}

class _PayoutRequestDialogState extends State<_PayoutRequestDialog> {
  final TextEditingController _destCtrl = TextEditingController();
  String _method = 'paypal';
  bool _submitting = false;
  bool _loadingHistory = true;
  List<CreatorPayoutModel> _history = [];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _destCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final list = await ReelsService.getMyPayouts();
      if (mounted) {
        setState(() {
          _history = list;
          _loadingHistory = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  Future<void> _submit() async {
    final dest = _destCtrl.text.trim();
    if (dest.length < 4) {
      AppSnackBar.showError(context, 'Ingresa un correo o cuenta válida para el pago');
      return;
    }
    setState(() => _submitting = true);
    try {
      final msg = await ReelsService.requestPayout(
        payoutMethod: _method,
        payoutDestination: dest,
      );
      if (mounted) {
        AppSnackBar.showSuccess(context, msg);
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo procesar la solicitud de retiro',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final stats = widget.stats;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.74,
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
                Text(
                  'Monetización y Retiros',
                  style: AppTypography.display(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
              ],
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Disponible: \$${stats.availableBalanceUsd.toStringAsFixed(4)} USD',
                    style: AppTypography.display(color: AppTheme.hextechGold, fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Vistas verificadas históricas: ${_formatCompactCount(stats.lifetimeVerifiedViews)} • Tarifa: \$0.01 / 1,000 vistas',
                    style: AppTypography.body(color: Colors.white70, fontSize: 11.5),
                  ),
                  if (stats.pendingPayoutUsd > 0 || stats.paidOutUsd > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Pendiente: \$${stats.pendingPayoutUsd.toStringAsFixed(2)} • Pagado: \$${stats.paidOutUsd.toStringAsFixed(2)}',
                        style: AppTypography.body(color: Colors.white54, fontSize: 11),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (stats.canWithdraw) ...[
              Wrap(
                spacing: 8,
                children: ['paypal', 'wise', 'binance', 'bank'].map((m) {
                  final selected = _method == m;
                  return ChoiceChip(
                    label: Text(m.toUpperCase()),
                    selected: selected,
                    onSelected: (_) => setState(() => _method = m),
                    selectedColor: AppTheme.hextechCyan,
                    labelStyle: TextStyle(
                      color: selected ? Colors.black : Colors.white70,
                      fontWeight: FontWeight.bold,
                      fontSize: 11.5,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _destCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13.5),
                decoration: const InputDecoration(
                  labelText: 'Correo o cuenta destino',
                  hintText: 'Ej: tu-correo@paypal.com / Binance ID / Cuenta',
                  labelStyle: TextStyle(color: Colors.white70),
                  hintStyle: TextStyle(color: Colors.white38),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: ElevatedButton(
                  onPressed: _submitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.hextechGold,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(color: Colors.black, strokeWidth: 2),
                        )
                      : Text(
                          'Solicitar retiro de \$${stats.availableBalanceUsd.toStringAsFixed(2)} USD',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                ),
              ),
            ] else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Alcanza el mínimo de \$${stats.minPayoutUsd.toStringAsFixed(0)} USD en vistas verificadas (90% reproducido, 1 vista única por usuario) para habilitar el botón de retiro.',
                  style: AppTypography.body(color: Colors.white60, fontSize: 12),
                ),
              ),
            const SizedBox(height: 14),
            Text(
              'Historial de retiros',
              style: AppTypography.display(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: _loadingHistory
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechCyan))
                  : _history.isEmpty
                      ? Center(
                          child: Text(
                            'Aún no tienes solicitudes de retiro.',
                            style: AppTypography.body(color: Colors.white54, fontSize: 12.5),
                          ),
                        )
                      : ListView.separated(
                          itemCount: _history.length,
                          separatorBuilder: (_, _) => const Divider(color: Colors.white12, height: 1),
                          itemBuilder: (_, idx) {
                            final item = _history[idx];
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '\$${item.amountUsd.toStringAsFixed(2)} USD • ${item.payoutMethod.toUpperCase()}',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              subtitle: Text(
                                item.payoutDestination,
                                style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                              ),
                              trailing: Text(
                                item.status.toUpperCase(),
                                style: TextStyle(
                                  color: item.status == 'paid'
                                      ? AppTheme.hextechEmerald
                                      : item.status == 'rejected'
                                          ? AppTheme.hextechCrimson
                                          : AppTheme.hextechGold,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}


// ==============================================================================
// BADGE DE ESTADO DE MODERACIÓN PARA MIS VIDEOS
// ==============================================================================

Widget? _moderationBadgeFor(ReelModel reel) {
  String? label;
  Color bg;
  Color fg;

  switch (reel.moderationStatus.toLowerCase()) {
    case 'pending_scan':
      label = 'En revisión';
      bg = const Color(0xCC1E293B);
      fg = AppTheme.hextechCyan;
      break;
    case 'quarantined':
      label = 'Cuarentena';
      bg = const Color(0xCC422006);
      fg = AppTheme.hextechGold;
      break;
    case 'rejected':
      label = 'Rechazado';
      bg = const Color(0xCC450A0A);
      fg = AppTheme.hextechCrimson;
      break;
    default:
      if (!reel.active) {
        label = 'Oculto';
        bg = const Color(0xCC1E293B);
        fg = Colors.white70;
      } else {
        return null;
      }
  }

  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: fg.withValues(alpha: 0.7), width: 0.8),
    ),
    child: Text(
      label,
      style: AppTypography.body(
        color: fg,
        fontSize: 9,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

// ==============================================================================
// DASHBOARD DE MÉTRICAS DEL CREADOR (DESGLOSE POR VIDEO + GANANCIAS)
// ==============================================================================

class _CreatorAnalyticsBottomSheet extends StatelessWidget {
  final UserReelsStats? stats;
  final List<ReelModel> reels;
  final VoidCallback onOpenPayouts;

  const _CreatorAnalyticsBottomSheet({
    required this.stats,
    required this.reels,
    required this.onOpenPayouts,
  });

  @override
  Widget build(BuildContext context) {
    final totalViews = stats?.totalViews ?? 0;
    final verifiedViews = stats?.lifetimeVerifiedViews ?? 0;
    final verifyRate = totalViews > 0 ? ((verifiedViews / totalViews) * 100).clamp(0.0, 100.0) : 0.0;
    final availableUsd = stats?.availableBalanceUsd ?? 0.0;
    final totalEarnedUsd = stats?.estimatedEarningsUsd ?? 0.0;
    final minPayout = stats?.minPayoutUsd ?? 100.0;
    final progress = (availableUsd / (minPayout > 0 ? minPayout : 100.0)).clamp(0.0, 1.0);

    return Container(
      height: MediaQuery.of(context).size.height * 0.84,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
      decoration: const BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.insights_rounded, color: AppTheme.hextechCyan, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'Métricas de mi Canal',
                    style: AppTypography.display(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white70),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Tarjeta Resumen de Ingresos y Meta
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Saldo disponible',
                          style: AppTypography.body(color: Colors.white60, fontSize: 11.5),
                        ),
                        Text(
                          '\$${availableUsd.toStringAsFixed(4)} USD',
                          style: AppTypography.display(
                            color: AppTheme.hextechGold,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        onOpenPayouts();
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: (stats?.canWithdraw == true)
                            ? AppTheme.hextechGold
                            : Colors.white12,
                        foregroundColor: (stats?.canWithdraw == true) ? Colors.black : Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.account_balance_wallet_rounded, size: 16),
                      label: const Text('Retiros', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: Colors.white12,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      (stats?.canWithdraw == true) ? AppTheme.hextechGold : AppTheme.hextechCyan,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Total histórico generado: \$${totalEarnedUsd.toStringAsFixed(4)} USD',
                      style: AppTypography.body(color: Colors.white70, fontSize: 11),
                    ),
                    Text(
                      'Meta: \$${minPayout.toStringAsFixed(0)}',
                      style: AppTypography.body(color: Colors.white54, fontSize: 11),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // KPIs rápidos
          Row(
            children: [
              Expanded(
                child: _buildKpiTile('Vistas totales', _formatCompactCount(totalViews), Icons.visibility_outlined),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildKpiTile('Verificadas (90%)', _formatCompactCount(verifiedViews), Icons.verified_outlined),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildKpiTile('Tasa verificada', '${verifyRate.toStringAsFixed(1)}%', Icons.trending_up_rounded),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Text(
            'Rendimiento por video (${reels.length})',
            style: AppTypography.display(
              color: Colors.white,
              fontSize: 14.5,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),

          Expanded(
            child: reels.isEmpty
                ? Center(
                    child: Text(
                      'Sube tu primer Brief para comenzar a ver métricas por video.',
                      textAlign: TextAlign.center,
                      style: AppTypography.body(color: Colors.white54, fontSize: 13),
                    ),
                  )
                : ListView.separated(
                    itemCount: reels.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final reel = reels[index];
                      final videoEarned = reel.verifiedViewsCount * 0.00001;
                      final badge = _moderationBadgeFor(reel);
                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 52,
                                height: 70,
                                child: reel.thumbnailUrl.isNotEmpty
                                    ? Image.network(
                                        reel.thumbnailUrl,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Container(
                                          color: Colors.black38,
                                          child: const Icon(Icons.movie_outlined, color: Colors.white38),
                                        ),
                                      )
                                    : Container(
                                        color: Colors.black38,
                                        child: const Icon(Icons.movie_outlined, color: Colors.white38),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          reel.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTypography.display(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                      ),
                                      if (badge != null) ...[
                                        const SizedBox(width: 6),
                                        badge,
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Generado: \$${videoEarned.toStringAsFixed(4)} USD • ${_formatCompactCount(reel.verifiedViewsCount)} verificadas',
                                    style: AppTypography.body(
                                      color: AppTheme.hextechGold,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 4,
                                    children: [
                                      _miniMetric(Icons.visibility_outlined, _formatCompactCount(reel.viewsCount)),
                                      _miniMetric(Icons.favorite_border_rounded, _formatCompactCount(reel.likesCount)),
                                      _miniMetric(Icons.chat_bubble_outline_rounded, _formatCompactCount(reel.commentsCount)),
                                      _miniMetric(Icons.bookmark_border_rounded, _formatCompactCount(reel.savesCount)),
                                    ],
                                  ),
                                  if (reel.moderationReason.isNotEmpty &&
                                      reel.moderationStatus != 'approved' &&
                                      reel.moderationStatus != 'verified_safe') ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'Estado: ${reel.moderationReason}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.body(color: Colors.orangeAccent, fontSize: 10.5),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildKpiTile(String label, String value, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppTheme.hextechCyan, size: 16),
          const SizedBox(height: 4),
          Text(
            value,
            style: AppTypography.display(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.body(color: Colors.white54, fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _miniMetric(IconData icon, String value) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: Colors.white54),
        const SizedBox(width: 3),
        Text(
          value,
          style: AppTypography.body(color: Colors.white70, fontSize: 11),
        ),
      ],
    );
  }
}

