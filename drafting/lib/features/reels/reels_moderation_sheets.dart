part of '../../screens/reels_screen.dart';

// ==============================================================================
// MODAL LISTA DE USUARIOS BLOQUEADOS (VER Y DESBLOQUEAR — REQUISITO UGC)
// ==============================================================================

class _BlockedUsersBottomSheet extends StatefulWidget {
  const _BlockedUsersBottomSheet();

  @override
  State<_BlockedUsersBottomSheet> createState() => _BlockedUsersBottomSheetState();
}

class _BlockedUsersBottomSheetState extends State<_BlockedUsersBottomSheet> {
  List<BlockedUserModel> _blocked = [];
  bool _isLoading = true;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await ReelsService.getBlockedUsers();
      if (mounted) {
        setState(() {
          _blocked = list;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo cargar la lista de bloqueados',
        );
      }
    }
  }

  Future<void> _unblock(BlockedUserModel user) async {
    try {
      await ReelsService.toggleBlockUser(user.id);
      if (mounted) {
        setState(() {
          _blocked.removeWhere((u) => u.id == user.id);
          _changed = true;
        });
        AppSnackBar.showSuccess(context, '@${user.username} fue desbloqueado');
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'No se pudo desbloquear al usuario',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Container(
        height: MediaQuery.of(context).size.height * 0.68,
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
                    const Icon(Icons.block_rounded, color: Colors.orangeAccent, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      'Usuarios bloqueados',
                      style: AppTypography.display(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(_changed),
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
              ],
            ),
            Text(
              'Los videos y comentarios de estos usuarios permanecen ocultos en tu feed.',
              style: AppTypography.body(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.hextechCyan))
                  : _blocked.isEmpty
                      ? Center(
                          child: Text(
                            'No tienes usuarios bloqueados.',
                            style: AppTypography.body(color: Colors.white54, fontSize: 13.5),
                          ),
                        )
                      : ListView.separated(
                          itemCount: _blocked.length,
                          separatorBuilder: (_, _) => const Divider(color: Colors.white12, height: 1),
                          itemBuilder: (_, idx) {
                            final u = _blocked[idx];
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(vertical: 4),
                              leading: CircleAvatar(
                                backgroundColor: Colors.white12,
                                backgroundImage: u.profilePic.isNotEmpty
                                    ? NetworkImage(u.profilePic)
                                    : null,
                                child: u.profilePic.isEmpty
                                    ? const Icon(Icons.person_rounded, color: Colors.white70)
                                    : null,
                              ),
                              title: Text(
                                '@${u.username}',
                                style: AppTypography.display(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                              trailing: OutlinedButton(
                                onPressed: () => _unblock(u),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.hextechCyan,
                                  side: const BorderSide(color: AppTheme.hextechCyan),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: const Text('Desbloquear', style: TextStyle(fontSize: 12)),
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
// PANEL EXCLUSIVO DE ADMINISTRADOR (MODERACIÓN + RETIROS DE CREADORES)
// Visible solo para el correo autorizado y protegido en backend con 403 Forbidden
// ==============================================================================

class _ReelsAdminBottomSheet extends StatefulWidget {
  final VoidCallback onFeedChanged;

  const _ReelsAdminBottomSheet({required this.onFeedChanged});

  @override
  State<_ReelsAdminBottomSheet> createState() => _ReelsAdminBottomSheetState();
}

class _ReelsAdminBottomSheetState extends State<_ReelsAdminBottomSheet>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  List<ReelModel> _reportedReels = [];
  List<AdminPayoutModel> _payouts = [];
  bool _loadingReels = true;
  bool _loadingPayouts = true;
  bool _busyAction = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _loadReported();
    _loadPayouts();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadReported() async {
    setState(() => _loadingReels = true);
    try {
      final list = await ReelsService.adminGetReportedReels();
      if (mounted) {
        setState(() {
          _reportedReels = list;
          _loadingReels = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingReels = false);
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'Error cargando cola de moderación',
        );
      }
    }
  }

  Future<void> _loadPayouts() async {
    setState(() => _loadingPayouts = true);
    try {
      final list = await ReelsService.adminGetPayouts();
      if (mounted) {
        setState(() {
          _payouts = list;
          _loadingPayouts = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingPayouts = false);
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'Error cargando solicitudes de retiro',
        );
      }
    }
  }

  Future<void> _moderate(ReelModel reel, String action, String confirmLabel) async {
    if (_busyAction) return;
    final confirmed = await HextechDialog.confirm(
      context: context,
      backgroundColor: AppTheme.cardDark,
      borderRadius: AppRadii.xxl,
      title: confirmLabel,
      message: 'Video: "${reel.title}" (@${reel.creatorUsername})\n¿Confirmas aplicar esta acción?',
      cancelLabel: 'Cancelar',
      confirmLabel: 'Confirmar',
      confirmColor: action == 'restore' ? AppTheme.hextechEmerald : AppTheme.hextechCrimson,
      confirmTextColor: action == 'restore' ? Colors.black : Colors.white,
      filledConfirmButton: true,
    );
    if (!confirmed) return;

    setState(() => _busyAction = true);
    try {
      await ReelsService.adminModerateReel(reel.id, action);
      if (mounted) {
        AppSnackBar.showSuccess(context, 'Acción "$confirmLabel" aplicada');
        widget.onFeedChanged();
        await _loadReported();
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'Error aplicando moderación',
        );
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _reviewPayout(AdminPayoutModel payout, String status) async {
    if (_busyAction) return;
    final notesCtrl = TextEditingController(text: payout.adminNotes);
    final confirmed = await HextechDialog.show<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppTheme.cardDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Marcar retiro como ${status.toUpperCase()}',
          style: AppTypography.display(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '@${payout.username} • \$${payout.amountUsd.toStringAsFixed(2)} USD (${payout.payoutMethod.toUpperCase()})',
              style: AppTypography.body(color: AppTheme.hextechGold, fontSize: 12.5, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              'Destino: ${payout.payoutDestination}',
              style: AppTypography.body(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: notesCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: const InputDecoration(
                labelText: 'Nota interna / comprobante (opcional)',
                labelStyle: TextStyle(color: Colors.white60),
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancelar', style: TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: status == 'rejected' ? AppTheme.hextechCrimson : AppTheme.hextechEmerald,
              foregroundColor: status == 'rejected' ? Colors.white : Colors.black,
            ),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    final notes = notesCtrl.text.trim();
    notesCtrl.dispose();
    if (confirmed != true) return;

    setState(() => _busyAction = true);
    try {
      await ReelsService.adminReviewPayout(payout.id, status, adminNotes: notes);
      if (mounted) {
        AppSnackBar.showSuccess(context, 'Retiro actualizado a ${status.toUpperCase()}');
        await _loadPayouts();
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : 'Error actualizando retiro',
        );
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 10, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.admin_panel_settings_rounded, color: AppTheme.hextechGold, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      'Panel Admin Brief',
                      style: AppTypography.display(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    IconButton(
                      onPressed: () {
                        _loadReported();
                        _loadPayouts();
                      },
                      icon: const Icon(Icons.refresh_rounded, color: AppTheme.hextechCyan, size: 20),
                      tooltip: 'Actualizar',
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    ),
                  ],
                ),
              ],
            ),
          ),
          TabBar(
            controller: _tabCtrl,
            indicatorColor: AppTheme.hextechGold,
            labelColor: AppTheme.hextechGold,
            unselectedLabelColor: Colors.white60,
            tabs: [
              Tab(text: 'Moderación (${_reportedReels.length})'),
              Tab(text: 'Retiros (${_payouts.length})'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                _buildModerationTab(),
                _buildPayoutsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModerationTab() {
    if (_loadingReels) {
      return const Center(child: CircularProgressIndicator(color: AppTheme.hextechGold));
    }
    if (_reportedReels.isEmpty) {
      return Center(
        child: Text(
          'Cola limpia. No hay videos reportados ni en cuarentena.',
          style: AppTypography.body(color: Colors.white60, fontSize: 13.5),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: _reportedReels.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final reel = _reportedReels[idx];
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: reel.silencedByReports
                  ? AppTheme.hextechCrimson.withValues(alpha: 0.6)
                  : Colors.white12,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: () {
                      HextechModalSheet.show(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.black,
                        builder: (_) => _SingleReelPlayerSheet(reel: reel),
                      );
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 58,
                        height: 78,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (reel.thumbnailUrl.isNotEmpty)
                              Image.network(
                                reel.thumbnailUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Container(color: Colors.black45),
                              )
                            else
                              Container(color: Colors.black45),
                            const Center(
                              child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 26),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          reel.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.display(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '@${reel.creatorUsername} • Estado: ${reel.moderationStatus}',
                          style: AppTypography.body(color: Colors.white70, fontSize: 11.5),
                        ),
                        Text(
                          'Reportes: ${reel.reportsCount} (peso ${reel.weightedReportsScore.toStringAsFixed(2)}) • Vistas: ${reel.viewsCount}',
                          style: AppTypography.body(color: AppTheme.hextechGold, fontSize: 11),
                        ),
                        if (reel.moderationReason.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              'Motivo: ${reel.moderationReason}',
                              style: AppTypography.body(color: Colors.orangeAccent, fontSize: 11),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _adminActionChip('Restaurar', AppTheme.hextechEmerald, Colors.black, () => _moderate(reel, 'restore', 'Restaurar y aprobar video')),
                  _adminActionChip('Silenciar', AppTheme.hextechGold, Colors.black, () => _moderate(reel, 'silence', 'Silenciar video')),
                  _adminActionChip('Eliminar', Colors.white24, Colors.white, () => _moderate(reel, 'delete', 'Eliminar video')),
                  _adminActionChip('Strike + Elim.', Colors.deepOrangeAccent, Colors.white, () => _moderate(reel, 'strike_delete', 'Aplicar Strike y Eliminar')),
                  _adminActionChip('Ban +18/Gore', AppTheme.hextechCrimson, Colors.white, () => _moderate(reel, 'ban_nsfw', 'Ban permanente +18/Gore')),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPayoutsTab() {
    if (_loadingPayouts) {
      return const Center(child: CircularProgressIndicator(color: AppTheme.hextechGold));
    }
    if (_payouts.isEmpty) {
      return Center(
        child: Text(
          'No hay solicitudes de retiro registradas.',
          style: AppTypography.body(color: Colors.white60, fontSize: 13.5),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: _payouts.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final p = _payouts[idx];
        final statusColor = p.status == 'paid'
            ? AppTheme.hextechEmerald
            : p.status == 'rejected'
                ? AppTheme.hextechCrimson
                : p.status == 'approved'
                    ? AppTheme.hextechCyan
                    : AppTheme.hextechGold;

        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: statusColor.withValues(alpha: 0.45)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '\$${p.amountUsd.toStringAsFixed(2)} USD • ${p.payoutMethod.toUpperCase()}',
                    style: AppTypography.display(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      p.status.toUpperCase(),
                      style: AppTypography.body(
                        color: statusColor,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '@${p.username}${p.userEmail.isNotEmpty ? ' (${p.userEmail})' : ''}',
                style: AppTypography.body(color: Colors.white70, fontSize: 12),
              ),
              Text(
                'Destino: ${p.payoutDestination}',
                style: AppTypography.body(color: AppTheme.hextechCyan, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              Text(
                'Vistas verificadas snapshot: ${_formatCompactCount(p.verifiedViewsSnapshot)}',
                style: AppTypography.body(color: Colors.white54, fontSize: 11),
              ),
              if (p.adminNotes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    'Nota: ${p.adminNotes}',
                    style: AppTypography.body(color: Colors.white60, fontSize: 11),
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (p.status != 'approved' && p.status != 'paid')
                    _adminActionChip('Aprobar', AppTheme.hextechCyan, Colors.black, () => _reviewPayout(p, 'approved')),
                  if (p.status != 'paid')
                    _adminActionChip('Marcar Pagado', AppTheme.hextechEmerald, Colors.black, () => _reviewPayout(p, 'paid')),
                  if (p.status != 'rejected' && p.status != 'paid')
                    _adminActionChip('Rechazar', AppTheme.hextechCrimson, Colors.white, () => _reviewPayout(p, 'rejected')),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _adminActionChip(String label, Color bg, Color fg, VoidCallback onTap) {
    return InkWell(
      onTap: _busyAction ? null : onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: AppTypography.body(
            color: fg,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
