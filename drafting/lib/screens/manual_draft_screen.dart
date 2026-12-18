import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/services/wr_icon_service.dart';
import '../core/services/wr_math_engine_service.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/champion_avatar.dart';
import '../shared/widgets/champion_picker_sheet.dart';
import '../shared/widgets/hextech_ui.dart';
import '../theme/app_theme.dart';

/// Laboratorio de Draft:
/// El usuario elige su rol, los 5 enemigos, los 4 aliados y finalmente el campeón
/// que desea consultar para ver su métrica de compatibilidad, explicación del por qué
/// y mejores alternativas con mayor sinergia o utilidad para el equipo.
class ManualDraftScreen extends StatefulWidget {
  final String initialRole;
  final String initialOtp;
  final ValueChanged<String>? onRoleChanged;

  const ManualDraftScreen({
    super.key,
    required this.initialRole,
    required this.initialOtp,
    this.onRoleChanged,
  });

  @override
  State<ManualDraftScreen> createState() => _ManualDraftScreenState();
}

class _ManualDraftScreenState extends State<ManualDraftScreen> {
  bool _loading = true;
  late String _selectedRole;
  final List<String> _enemies = [];
  final List<String> _allies = [];
  String _selectedCandidate = '';
  DraftLabEvaluation? _evaluation;

  @override
  void initState() {
    super.initState();
    _selectedRole = WrMathEngineService.orderedLanes.contains(widget.initialRole)
        ? widget.initialRole
        : 'Mid';
    _init();
    WrMathEngineService.instance.otaRevision.addListener(_onOtaUpdated);
  }

  void _onOtaUpdated() {
    if (mounted) {
      _recompute();
      setState(() {});
    }
  }

  @override
  void dispose() {
    WrMathEngineService.instance.otaRevision.removeListener(_onOtaUpdated);
    super.dispose();
  }

  Future<void> _init() async {
    await Future.wait([
      WrMathEngineService.instance.ensureLoaded(),
      WrIconService.instance.ensureLoaded(),
    ]);
    if (mounted) {
      setState(() => _loading = false);
      _recompute();
    }
  }

  void _recompute() {
    if (_loading) return;
    if (_selectedCandidate.trim().isEmpty) {
      setState(() => _evaluation = null);
      return;
    }
    final eval = WrMathEngineService.instance.evaluateChampionInLab(
      role: _selectedRole,
      allies: _allies,
      enemies: _enemies,
      candidateChampion: _selectedCandidate,
    );
    setState(() => _evaluation = eval);
  }

  void _pickChampionFor({
    required String title,
    required Color accent,
    required ValueChanged<String> onPicked,
    String current = '',
  }) {
    HapticFeedback.selectionClick();
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ChampionPickerSheet(
        title: title,
        selectedChampion: current,
        searchHint: 'Buscar campeón de Wild Rift...',
        heightFactor: 0.74,
        leadingHeaderIcon: Icon(Icons.person_search_rounded, color: accent, size: 22),
        onSelected: (champ) {
          Navigator.of(ctx).pop();
          onPicked(champ);
        },
      ),
    );
  }

  void _addEnemy() {
    if (_enemies.length >= 5) {
      AppSnackBar.showError(context, 'Ya agregaste los 5 campeones enemigos.');
      return;
    }
    _pickChampionFor(
      title: 'Agregar Enemigo (${_enemies.length + 1}/5)',
      accent: AppTheme.hextechCrimson,
      onPicked: (champ) {
        if (_enemies.contains(champ) || _allies.contains(champ) || _selectedCandidate == champ) return;
        setState(() => _enemies.add(champ));
        _recompute();
      },
    );
  }

  void _addAlly() {
    if (_allies.length >= 4) {
      AppSnackBar.showError(context, 'Máximo 4 aliados (el 5.º eres tú).');
      return;
    }
    _pickChampionFor(
      title: 'Agregar Aliado (${_allies.length + 1}/4)',
      accent: AppTheme.hextechCyan,
      onPicked: (champ) {
        if (_allies.contains(champ) || _enemies.contains(champ) || _selectedCandidate == champ) return;
        setState(() => _allies.add(champ));
        _recompute();
      },
    );
  }

  void _pickCandidate() {
    _pickChampionFor(
      title: 'Campeón a evaluar (${WrMathEngineService.laneShortName(_selectedRole)})',
      accent: AppTheme.hextechGold,
      current: _selectedCandidate,
      onPicked: (champ) {
        setState(() {
          _allies.remove(champ);
          _enemies.remove(champ);
          _selectedCandidate = champ;
        });
        _recompute();
      },
    );
  }

  void _clearLab() {
    HapticFeedback.lightImpact();
    setState(() {
      _enemies.clear();
      _allies.clear();
      _selectedCandidate = '';
      _evaluation = null;
    });
  }

  Color _colorForPct(int pct) {
    if (pct >= 80) return AppTheme.hextechGold;
    if (pct >= 65) return AppTheme.hextechCyan;
    if (pct >= 48) return AppTheme.hextechEmerald;
    return AppTheme.hextechCrimson;
  }

  @override
  Widget build(BuildContext context) {
    final eval = _evaluation;

    return Container(
      decoration: const BoxDecoration(
        gradient: AppTheme.screenBackgroundGradient,
      ),
      child: SafeArea(
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppTheme.hextechCyan),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
                children: [
                  // Header
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechEmerald.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppTheme.hextechEmerald.withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Icon(
                          Icons.science_rounded,
                          color: AppTheme.hextechEmerald,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Laboratorio de Draft',
                              style: AppTypography.display(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              'Prueba la compatibilidad de tu campeón en 5v5',
                              style: AppTypography.body(
                                fontSize: 12,
                                color: Colors.white60,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_enemies.isNotEmpty || _allies.isNotEmpty || _selectedCandidate.isNotEmpty)
                        IconButton(
                          tooltip: 'Limpiar laboratorio',
                          onPressed: _clearLab,
                          icon: const Icon(Icons.refresh_rounded, color: Colors.white60, size: 20),
                        ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // 1. Selector de Rol
                  _LabSectionTitle(
                    step: '1',
                    title: 'Elige tu rol',
                    accent: AppTheme.hextechCyan,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: WrMathEngineService.orderedLanes.map((lane) {
                      final selected = _selectedRole == lane;
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2.5),
                          child: InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedRole = lane);
                              widget.onRoleChanged?.call(lane);
                              _recompute();
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: selected
                                    ? AppTheme.hextechCyan.withValues(alpha: 0.22)
                                    : AppTheme.cardDark,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: selected
                                      ? AppTheme.hextechCyan
                                      : Colors.white.withValues(alpha: 0.1),
                                ),
                              ),
                              child: Text(
                                WrMathEngineService.laneShortName(lane),
                                style: AppTypography.display(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: selected ? Colors.white : Colors.white60,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),

                  const SizedBox(height: 16),

                  // 2. 5 Campeones Enemigos
                  _LabSectionTitle(
                    step: '2',
                    title: 'Equipo Enemigo (${_enemies.length}/5)',
                    accent: AppTheme.hextechCrimson,
                  ),
                  const SizedBox(height: 8),
                  _ChampionSlotsRow(
                    maxSlots: 5,
                    champions: _enemies,
                    accent: AppTheme.hextechCrimson,
                    onAdd: _addEnemy,
                    onRemove: (c) {
                      setState(() => _enemies.remove(c));
                      _recompute();
                    },
                  ),

                  const SizedBox(height: 16),

                  // 3. 4 Campeones Aliados
                  _LabSectionTitle(
                    step: '3',
                    title: 'Tus 4 Aliados (${_allies.length}/4)',
                    accent: AppTheme.hextechCyan,
                  ),
                  const SizedBox(height: 8),
                  _ChampionSlotsRow(
                    maxSlots: 4,
                    champions: _allies,
                    accent: AppTheme.hextechCyan,
                    onAdd: _addAlly,
                    onRemove: (c) {
                      setState(() => _allies.remove(c));
                      _recompute();
                    },
                  ),

                  const SizedBox(height: 16),

                  // 4. Último campo: Campeón que deseas consultar
                  _LabSectionTitle(
                    step: '4',
                    title: 'Tu campeón a consultar (${WrMathEngineService.laneShortName(_selectedRole)})',
                    accent: AppTheme.hextechGold,
                  ),
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: _pickCandidate,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.hextechGold.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppTheme.hextechGold.withValues(alpha: 0.6),
                          width: 1.4,
                        ),
                      ),
                      child: Row(
                        children: [
                          if (_selectedCandidate.isNotEmpty)
                            ChampionAvatar(
                              championName: _selectedCandidate,
                              size: 46,
                              borderColor: AppTheme.hextechGold,
                              borderWidth: 2,
                            )
                          else
                            Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppTheme.cardDark,
                                border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.5)),
                              ),
                              child: const Icon(Icons.add_rounded, color: AppTheme.hextechGold, size: 24),
                            ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _selectedCandidate.isNotEmpty
                                      ? _selectedCandidate
                                      : 'Toca para elegir el campeón a evaluar',
                                  style: AppTypography.display(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(
                                  _selectedCandidate.isNotEmpty
                                      ? 'Toca para cambiar de campeón'
                                      : 'El sistema medirá su compatibilidad con tu equipo',
                                  style: AppTypography.body(fontSize: 11.5, color: Colors.white60),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, color: AppTheme.hextechGold),
                        ],
                      ),
                    ),
                  ),

                  // === RESULTADO DE COMPATIBILIDAD ===
                  if (eval != null) ...[
                    const SizedBox(height: 20),

                    // Métrica de Compatibilidad + Tier PNG
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.cardDark.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _colorForPct(eval.compatibilityPct).withValues(alpha: 0.55),
                          width: 1.4,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ChampionAvatar(
                                championName: eval.champion,
                                size: 54,
                                borderColor: _colorForPct(eval.compatibilityPct),
                                borderWidth: 2,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      eval.verdict,
                                      style: AppTypography.display(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: _colorForPct(eval.compatibilityPct),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Compatibilidad en ${WrMathEngineService.laneDisplayName(eval.role)}',
                                      style: AppTypography.body(fontSize: 11.5, color: Colors.white60),
                                    ),
                                  ],
                                ),
                              ),
                              Image.asset(
                                WrIconService.instance.tierAssetPath(eval.tier),
                                width: 38,
                                height: 38,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${eval.compatibilityPct}%',
                                style: AppTypography.display(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: eval.compatibilityPct / 100.0,
                              minHeight: 9,
                              backgroundColor: Colors.white12,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                _colorForPct(eval.compatibilityPct),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            '¿POR QUÉ ESTA PUNTUACIÓN?',
                            style: AppTypography.display(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.hextechCyan,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...eval.explanations.map((exp) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Padding(
                                    padding: EdgeInsets.only(top: 5),
                                    child: Icon(Icons.circle, size: 6, color: AppTheme.hextechCyan),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      exp,
                                      style: AppTypography.body(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.9)),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                          const Divider(color: Colors.white12, height: 20),
                          // Vista rápida con íconos de Runas y Objetos para ese campeón
                          Text(
                            'RUNAS Y OBJETOS SUGERIDOS',
                            style: AppTypography.display(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.hextechGold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ...WrIconService.parseRuneNames(eval.runes).map((r) {
                                final p = WrIconService.instance.runeAssetPath(r);
                                return Tooltip(
                                  message: r,
                                  child: Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(color: AppTheme.hextechGold, width: 1.2),
                                    ),
                                    child: ClipOval(
                                      child: WrIconService.buildIconWidget(
                                        p,
                                        fallback: const Icon(Icons.auto_awesome, size: 16, color: AppTheme.hextechGold),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                              const SizedBox(width: 4),
                              ...eval.items.take(3).map((it) {
                                final p = WrIconService.instance.itemAssetPath(it);
                                return Tooltip(
                                  message: it,
                                  child: Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(7),
                                      border: Border.all(color: AppTheme.hextechCyan, width: 1.2),
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: WrIconService.buildIconWidget(
                                        p,
                                        fallback: const Icon(Icons.shield_outlined, size: 16, color: AppTheme.hextechCyan),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Más sugerencias con mayor sinergia o utilidad aparte del elegido
                    if (eval.suggestions.isNotEmpty) ...[
                      Text(
                        'OTRAS OPCIONES CON ALTA SINERGIA / UTILIDAD',
                        style: AppTypography.display(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.hextechEmerald,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ...eval.suggestions.map((s) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedCandidate = s.name);
                              _recompute();
                            },
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: AppTheme.cardDark.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.1),
                                ),
                              ),
                              child: Row(
                                children: [
                                  ChampionAvatar(
                                    championName: s.name,
                                    size: 44,
                                    borderColor: _colorForPct(s.compatibilityPct),
                                    borderWidth: 1.6,
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.name,
                                          style: AppTypography.display(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          s.reason,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTypography.body(fontSize: 11.5, color: Colors.white70),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    children: [
                                      Image.asset(
                                        WrIconService.instance.tierAssetPath(s.tier),
                                        width: 28,
                                        height: 28,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${s.compatibilityPct}%',
                                        style: AppTypography.display(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: _colorForPct(s.compatibilityPct),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ],
                ],
              ),
      ),
    );
  }
}

class _LabSectionTitle extends StatelessWidget {
  final String step;
  final String title;
  final Color accent;

  const _LabSectionTitle({
    required this.step,
    required this.title,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.2),
            shape: BoxShape.circle,
            border: Border.all(color: accent.withValues(alpha: 0.7)),
          ),
          child: Text(
            step,
            style: AppTypography.display(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: AppTypography.display(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ],
    );
  }
}

class _ChampionSlotsRow extends StatelessWidget {
  final int maxSlots;
  final List<String> champions;
  final Color accent;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  const _ChampionSlotsRow({
    required this.maxSlots,
    required this.champions,
    required this.accent,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: List.generate(maxSlots, (idx) {
        final hasChamp = idx < champions.length;
        final name = hasChamp ? champions[idx] : null;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: InkWell(
              onTap: hasChamp ? () => onRemove(name!) : onAdd,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                height: 66,
                decoration: BoxDecoration(
                  color: hasChamp ? accent.withValues(alpha: 0.12) : AppTheme.cardDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: hasChamp
                        ? accent.withValues(alpha: 0.7)
                        : Colors.white.withValues(alpha: 0.1),
                  ),
                ),
                child: hasChamp
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ChampionAvatar(
                            championName: name!,
                            size: 36,
                            borderColor: accent,
                            borderWidth: 1.5,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.body(fontSize: 9.5, color: Colors.white),
                          ),
                        ],
                      )
                    : Icon(Icons.add_rounded, color: accent.withValues(alpha: 0.6), size: 22),
              ),
            ),
          ),
        );
      }),
    );
  }
}
