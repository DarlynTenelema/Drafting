import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/services/trivia_service.dart';
import '../../../screens/dodge_simulator_screen.dart';
import '../../../screens/trivia_screen.dart';
import '../../../shared/utils/app_snackbar.dart';
import '../../../shared/widgets/hextech_ui.dart';
import '../../../theme/app_theme.dart';
import '../multiplayer/wombo_room_client.dart';
import 'champion_select_screen.dart';

enum _GameFilter { all, knowledge, reflexes, combos }

/// Descriptor POO de cada modo de juego disponible en la pestaña Games.
/// Agregar un nuevo juego a futuro solo requiere añadir una instancia aquí.
class _GameModeItem {
  final String id;
  final _GameFilter filter;
  final Color accentColor;
  final IconData icon;
  final String categoryTag;
  final String statusPill;
  final Color statusPillColor;
  final bool highlightLiveDot;
  final String title;
  final String description;
  final String primaryLabel;
  final IconData primaryIcon;
  final VoidCallback onPrimaryPressed;
  final String? secondaryLabel;
  final IconData? secondaryIcon;
  final VoidCallback? onSecondaryPressed;

  const _GameModeItem({
    required this.id,
    required this.filter,
    required this.accentColor,
    required this.icon,
    required this.categoryTag,
    required this.statusPill,
    required this.statusPillColor,
    required this.title,
    required this.description,
    required this.primaryLabel,
    required this.primaryIcon,
    required this.onPrimaryPressed,
    this.highlightLiveDot = false,
    this.secondaryLabel,
    this.secondaryIcon,
    this.onSecondaryPressed,
  });
}

/// Hub principal de la pestaña Games.
/// Reúne en un solo lugar ordenado:
/// 1. Trivia Invocador (Conocimiento diario + vidas/PRO)
/// 2. Simulador de Esquivos (Reflejos solo)
/// 3. Arena de Wombo Combos (52 Campeones • Práctica Local o Sala Online de 5 amigos)
class SimulatorHubScreen extends StatefulWidget {
  final String userName;
  final String? userPhotoUrl;
  final bool hasActivePass;
  final VoidCallback? onDataChanged;

  const SimulatorHubScreen({
    super.key,
    required this.userName,
    this.userPhotoUrl,
    this.hasActivePass = false,
    this.onDataChanged,
  });

  @override
  State<SimulatorHubScreen> createState() => _SimulatorHubScreenState();
}

class _SimulatorHubScreenState extends State<SimulatorHubScreen> {
  final TextEditingController _roomCodeController = TextEditingController();
  bool _creatingRoom = false;
  _GameFilter _selectedFilter = _GameFilter.all;

  int? _triviaLives;
  int _triviaMaxLives = 3;
  bool _triviaUnlimited = false;

  @override
  void initState() {
    super.initState();
    _triviaUnlimited = widget.hasActivePass;
    _fetchTriviaSummary();
  }

  @override
  void didUpdateWidget(covariant SimulatorHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hasActivePass != widget.hasActivePass) {
      setState(() => _triviaUnlimited = widget.hasActivePass);
    }
  }

  @override
  void dispose() {
    _roomCodeController.dispose();
    super.dispose();
  }

  Future<void> _fetchTriviaSummary() async {
    try {
      final status = await TriviaService.fetchStatus();
      if (status != null && mounted) {
        setState(() {
          _triviaLives = status.triviaLives;
          _triviaMaxLives = status.maxDailyLives;
          _triviaUnlimited = status.hasActivePass || widget.hasActivePass;
        });
      }
    } catch (_) {}
  }

  Future<void> _openTrivia() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TriviaScreen(
          isTab: false,
          onLivesChanged: () {
            _fetchTriviaSummary();
            widget.onDataChanged?.call();
          },
        ),
      ),
    );
    _fetchTriviaSummary();
  }

  void _openDodgeSimulator() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DodgeSimulatorScreen(
          userName: widget.userName,
          userPhotoUrl: widget.userPhotoUrl,
          isActive: true,
        ),
      ),
    );
  }

  void _openChampionSelect({String? roomCode}) {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChampionSelectScreen(
          userName: widget.userName,
          roomCode: roomCode,
        ),
      ),
    );
  }

  Future<void> _createOnlineRoom(StateSetter? setSheetState) async {
    if (_creatingRoom) return;
    setState(() => _creatingRoom = true);
    setSheetState?.call(() {});
    try {
      final String code = await WomboRoomClient.createRoom();
      if (!mounted) return;
      Navigator.of(context).pop();
      _openChampionSelect(roomCode: code);
    } catch (e) {
      if (!mounted) return;
      final cleanMsg = e.toString().replaceFirst('Exception: ', '');
      AppSnackBar.showError(
        context,
        'No se pudo crear la sala online: $cleanMsg',
      );
    } finally {
      if (mounted) {
        setState(() => _creatingRoom = false);
        setSheetState?.call(() {});
      }
    }
  }

  Future<void> _pasteRoomCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (data?.text ?? '').trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (raw.isEmpty) {
      if (mounted) {
        AppSnackBar.showInfo(context, 'No hay un código copiado en el portapapeles.');
      }
      return;
    }
    _roomCodeController.text = raw.length > 8 ? raw.substring(0, 8) : raw;
    HapticFeedback.selectionClick();
  }

  void _joinOnlineRoom() {
    final String code = _roomCodeController.text.trim().toUpperCase();
    if (code.length < 4) {
      AppSnackBar.showWarning(
        context,
        'Ingresa un código de sala válido (mínimo 4 caracteres).',
      );
      return;
    }
    Navigator.of(context).pop();
    _openChampionSelect(roomCode: code);
  }

  void _showOnlineRoomSheet() {
    HapticFeedback.selectionClick();
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: HextechBottomSheetContainer(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                borderAlpha: 0.35,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const HextechSheetHandle(),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const HextechIconBox(
                          icon: Icons.groups_rounded,
                          color: AppColors.hextechCyan,
                          iconSize: 20,
                          padding: 8,
                          borderRadius: 12,
                          showBorder: false,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Sala Online Wombo Combos',
                                style: AppTypography.display(
                                  color: Colors.white,
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                'Gratuita • Hasta 5 amigos en tiempo real',
                                style: AppTypography.body(
                                  color: Colors.white60,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close_rounded, color: Colors.white54),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    HextechPressableScale(
                      pressedScale: 0.96,
                      onTap: _creatingRoom
                          ? null
                          : () => _createOnlineRoom(setSheetState),
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _creatingRoom
                              ? null
                              : () => _createOnlineRoom(setSheetState),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.hextechCyan,
                            foregroundColor: AppColors.deepDarkBg,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: _creatingRoom
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.deepDarkBg,
                                  ),
                                )
                              : const Icon(Icons.add_circle_outline_rounded, size: 19),
                          label: Text(
                            _creatingRoom
                                ? 'Creando sala...'
                                : 'Crear Sala y Elegir Campeón',
                            style: AppTypography.display(
                              fontWeight: FontWeight.w900,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(child: Divider(color: Colors.white.withValues(alpha: 0.1))),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            'o únete con un código',
                            style: AppTypography.body(
                              color: Colors.white54,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                        Expanded(child: Divider(color: Colors.white.withValues(alpha: 0.1))),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _roomCodeController,
                            textCapitalization: TextCapitalization.characters,
                            maxLength: 8,
                            style: AppTypography.display(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                              letterSpacing: 1.4,
                            ),
                            decoration: InputDecoration(
                              counterText: '',
                              hintText: 'Código (ej. WR4829)',
                              hintStyle: AppTypography.body(
                                color: Colors.white38,
                                fontSize: 12.5,
                              ),
                              suffixIcon: IconButton(
                                tooltip: 'Pegar código',
                                icon: const Icon(
                                  Icons.content_paste_rounded,
                                  color: AppColors.hextechCyan,
                                  size: 18,
                                ),
                                onPressed: _pasteRoomCode,
                              ),
                              filled: true,
                              fillColor: AppColors.cardDark,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Colors.white12),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Colors.white12),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: AppColors.hextechCyan),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        HextechPressableScale(
                          pressedScale: 0.94,
                          onTap: _joinOnlineRoom,
                          child: ElevatedButton(
                            onPressed: _joinOnlineRoom,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.hextechEmerald,
                              foregroundColor: AppColors.deepDarkBg,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 13,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              'Unirse',
                              style: AppTypography.display(
                                fontWeight: FontWeight.w900,
                                fontSize: 13.5,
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
          },
        );
      },
    );
  }

  String _triviaStatusChipText() {
    if (_triviaUnlimited) return 'PRO • Ilimitado';
    if (_triviaLives != null) return '$_triviaLives/$_triviaMaxLives vidas hoy';
    return 'Vidas diarias';
  }

  List<_GameModeItem> _buildAllGameModes() {
    final bool hasLivesReady = _triviaUnlimited || (_triviaLives ?? 1) > 0;
    return [
      _GameModeItem(
        id: 'trivia',
        filter: _GameFilter.knowledge,
        accentColor: AppColors.hextechPurpleBright,
        icon: Icons.quiz_rounded,
        categoryTag: 'CONOCIMIENTO',
        statusPill: _triviaStatusChipText(),
        statusPillColor: _triviaUnlimited
            ? AppColors.hextechGold
            : AppColors.hextechPurpleLight,
        highlightLiveDot: hasLivesReady,
        title: 'Trivia Invocador',
        description:
            'Pon a prueba tu conocimiento de objetos, counters, runas y duelos de Wild Rift y LoL.',
        primaryLabel: 'Jugar Trivia',
        primaryIcon: Icons.play_arrow_rounded,
        onPrimaryPressed: _openTrivia,
      ),
      _GameModeItem(
        id: 'dodge',
        filter: _GameFilter.reflexes,
        accentColor: AppColors.hextechCyan,
        icon: Icons.shield_rounded,
        categoryTag: 'REFLEJOS • SOLO',
        statusPill: 'Clásico 2D',
        statusPillColor: AppColors.hextechCyan,
        title: 'Simulador de Esquivos',
        description:
            'Mejora tus reflejos esquivando skillshots de Lux, Ezreal, Malphite, Cho\'Gath y Ziggs con Flash y Sprint.',
        primaryLabel: 'Jugar Esquivos',
        primaryIcon: Icons.play_arrow_rounded,
        onPrimaryPressed: _openDodgeSimulator,
      ),
      _GameModeItem(
        id: 'wombo',
        filter: _GameFilter.combos,
        accentColor: AppColors.hextechGold,
        icon: Icons.grid_view_rounded,
        categoryTag: '52 CAMPEONES • COMBOS',
        statusPill: 'Local + Online',
        statusPillColor: AppColors.hextechGold,
        title: 'Arena de Wombo Combos',
        description:
            'Elige 5 campeones con kits completos (Q/W/E/R + Pasiva) y practica combos con métricas de CC y daño.',
        primaryLabel: 'Práctica Local',
        primaryIcon: Icons.play_arrow_rounded,
        onPrimaryPressed: () => _openChampionSelect(),
        secondaryLabel: 'Sala Online (5 amigos)',
        secondaryIcon: Icons.groups_rounded,
        onSecondaryPressed: _showOnlineRoomSheet,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final allModes = _buildAllGameModes();
    final visibleModes = _selectedFilter == _GameFilter.all
        ? allModes
        : allModes.where((m) => m.filter == _selectedFilter).toList();

    return HextechScreenScaffold(
      header: HextechScreenHeader(
        icon: Icons.sports_esports_rounded,
        iconColor: AppColors.hextechCyan,
        title: 'Games',
        subtitle: 'Entrena conocimiento, reflejos y combos',
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white12),
          ),
          child: Text(
            '${allModes.length} modos',
            style: AppTypography.display(
              color: Colors.white70,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          // Filtros rápidos animados
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              children: [
                _buildFilterPill(_GameFilter.all, 'Todos', AppColors.hextechCyan),
                const SizedBox(width: 8),
                _buildFilterPill(
                  _GameFilter.knowledge,
                  'Conocimiento',
                  AppColors.hextechPurpleBright,
                ),
                const SizedBox(width: 8),
                _buildFilterPill(
                  _GameFilter.reflexes,
                  'Reflejos',
                  AppColors.hextechCyan,
                ),
                const SizedBox(width: 8),
                _buildFilterPill(
                  _GameFilter.combos,
                  'Combos',
                  AppColors.hextechGold,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.hextechCyan,
              backgroundColor: AppColors.cardDark,
              onRefresh: _fetchTriviaSummary,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
                itemCount: visibleModes.length,
                separatorBuilder: (_, _) => const SizedBox(height: 14),
                itemBuilder: (context, index) {
                  final item = visibleModes[index];
                  return _AnimatedGameModeCard(
                    key: ValueKey('${_selectedFilter.name}_${item.id}'),
                    item: item,
                    index: index,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterPill(_GameFilter filter, String label, Color color) {
    final selected = _selectedFilter == filter;
    return HextechPressableScale(
      pressedScale: 0.92,
      haptic: true,
      onTap: () => setState(() => _selectedFilter = filter),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.2)
              : AppColors.cardDark.withValues(alpha: 0.75),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? color.withValues(alpha: 0.75)
                : Colors.white.withValues(alpha: 0.1),
            width: selected ? 1.2 : 1.0,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: AppTypography.display(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? color : Colors.white60,
          ),
        ),
      ),
    );
  }
}

/// Tarjeta animada de modo de juego con entrada escalonada suave y micro-rebote táctil.
class _AnimatedGameModeCard extends StatelessWidget {
  final _GameModeItem item;
  final int index;

  const _AnimatedGameModeCard({
    super.key,
    required this.item,
    required this.index,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 260 + (index * 70)),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, (1 - value) * 14),
            child: child,
          ),
        );
      },
      child: HextechPressableScale(
        pressedScale: 0.985,
        onTap: item.onPrimaryPressed,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.cardDark.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: item.accentColor.withValues(alpha: 0.35),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  HextechIconBox(
                    icon: item.icon,
                    color: item.accentColor,
                    iconSize: 20,
                    padding: 9,
                    borderRadius: 12,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item.categoryTag,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.display(
                        color: item.accentColor,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: item.statusPillColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: item.statusPillColor.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (item.highlightLiveDot) ...[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: item.statusPillColor,
                              boxShadow: [
                                BoxShadow(
                                  color: item.statusPillColor.withValues(alpha: 0.8),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Text(
                          item.statusPill,
                          style: AppTypography.display(
                            color: item.statusPillColor,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                item.title,
                style: AppTypography.display(
                  color: Colors.white,
                  fontSize: 17.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                item.description,
                style: AppTypography.body(
                  color: Colors.white70,
                  fontSize: 12.5,
                  height: 1.38,
                ),
              ),
              const SizedBox(height: 14),
              if (item.secondaryLabel != null && item.onSecondaryPressed != null)
                Row(
                  children: [
                    Expanded(
                      child: HextechPressableScale(
                        pressedScale: 0.95,
                        onTap: item.onPrimaryPressed,
                        child: ElevatedButton.icon(
                          onPressed: item.onPrimaryPressed,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: item.accentColor,
                            foregroundColor: AppColors.deepDarkBg,
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          icon: Icon(item.primaryIcon, size: 19),
                          label: Text(
                            item.primaryLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.display(
                              fontWeight: FontWeight.w900,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: HextechPressableScale(
                        pressedScale: 0.95,
                        onTap: item.onSecondaryPressed,
                        child: OutlinedButton.icon(
                          onPressed: item.onSecondaryPressed,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.hextechCyan,
                            side: BorderSide(
                              color: AppColors.hextechCyan.withValues(alpha: 0.55),
                            ),
                            backgroundColor:
                                AppColors.hextechCyan.withValues(alpha: 0.08),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          icon: Icon(
                            item.secondaryIcon ?? Icons.groups_rounded,
                            size: 18,
                          ),
                          label: Text(
                            item.secondaryLabel!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.display(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              else
                HextechPressableScale(
                  pressedScale: 0.96,
                  onTap: item.onPrimaryPressed,
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: item.onPrimaryPressed,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: item.accentColor,
                        foregroundColor: AppColors.deepDarkBg,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      icon: Icon(item.primaryIcon, size: 20),
                      label: Text(
                        item.primaryLabel,
                        style: AppTypography.display(
                          fontWeight: FontWeight.w900,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
