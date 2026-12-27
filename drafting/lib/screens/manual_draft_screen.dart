import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../core/services/wr_icon_service.dart';
import '../core/services/wr_math_engine_service.dart';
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
  final ScrollController _scrollCtrl = ScrollController();
  bool _loading = true;
  late String _selectedRole;
  final Map<String, String> _enemiesByLane = {};
  final Map<String, String> _alliesByLane = {};
  String _selectedCandidate = '';
  DraftLabEvaluation? _evaluation;
  Map<String, dynamic>? _v4Analysis;
  bool _v4AiLoading = false;
  int _v4RequestSeq = 0;
  bool _hasPendingChanges = false;
  int _analyzedEnemiesCount = 0;
  int _analyzedAlliesCount = 0;
  int _suggestionOffset = 0;
  bool _reachedEffectivenessFloor = false;

  static const int _suggestionsPageSize = 3;
  static const int _minEffectivePct = 50;
  static const List<String> _orderedLanes = WrMathEngineService.orderedLanes;

  static String _slotLaneLabel(String lane) {
    switch (lane) {
      case 'Baron':
        return 'Top';
      case 'Jungle':
        return 'Jg';
      case 'Mid':
        return 'Mid';
      case 'Dragon':
        return 'Adc';
      case 'Support':
        return 'Supp';
      default:
        return lane;
    }
  }

  List<String> get _enemiesList => [
        for (final lane in _orderedLanes)
          if ((_enemiesByLane[lane] ?? '').isNotEmpty) _enemiesByLane[lane]!,
      ];

  List<String> get _alliesList => [
        for (final lane in _orderedLanes)
          if (lane != _selectedRole && (_alliesByLane[lane] ?? '').isNotEmpty)
            _alliesByLane[lane]!,
      ];

  String? get _enemyLaneRival {
    final r = (_enemiesByLane[_selectedRole] ?? '').trim();
    return r.isEmpty ? null : r;
  }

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
      if (_evaluation != null && !_hasPendingChanges) {
        _analyzeDraft(scrollToResults: false);
      } else {
        setState(() {});
      }
    }
  }

  @override
  void dispose() {
    WrMathEngineService.instance.otaRevision.removeListener(_onOtaUpdated);
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await Future.wait([
      WrMathEngineService.instance.ensureLoaded(),
      WrIconService.instance.ensureLoaded(),
    ]);
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  bool get _canAnalyzeDraft =>
      !_loading &&
      _selectedCandidate.trim().isNotEmpty &&
      (_enemiesList.isNotEmpty || _alliesList.isNotEmpty);

  void _markDraftModified() {
    _v4RequestSeq++;
    _hasPendingChanges = true;
    _evaluation = null;
    _v4Analysis = null;
    _v4AiLoading = false;
    _suggestionOffset = 0;
    _reachedEffectivenessFloor = false;
  }

  List<DraftLabSuggestion> _effectiveSuggestionsFor(DraftLabEvaluation eval) {
    final source = eval.allRankedSuggestions.isNotEmpty
        ? eval.allRankedSuggestions
        : eval.suggestions;
    return source.where((s) => s.compatibilityPct >= _minEffectivePct).toList();
  }

  List<DraftLabSuggestion> _visibleSuggestionsFor(DraftLabEvaluation eval) {
    final effective = _effectiveSuggestionsFor(eval);
    if (effective.isEmpty || _suggestionOffset >= effective.length) {
      return const [];
    }
    final end = (_suggestionOffset + _suggestionsPageSize).clamp(0, effective.length);
    return effective.sublist(_suggestionOffset, end);
  }

  void _consultNextDraftBatch() {
    final eval = _evaluation;
    if (eval == null) {
      _analyzeDraft();
      return;
    }
    HapticFeedback.selectionClick();
    final effective = _effectiveSuggestionsFor(eval);
    final nextOffset = _suggestionOffset + _suggestionsPageSize;
    if (nextOffset >= effective.length) {
      setState(() {
        _reachedEffectivenessFloor = true;
      });
    } else {
      setState(() {
        _suggestionOffset = nextOffset;
        _reachedEffectivenessFloor = false;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _resetSuggestionsToTop() {
    HapticFeedback.selectionClick();
    setState(() {
      _suggestionOffset = 0;
      _reachedEffectivenessFloor = false;
    });
  }

  void _analyzeDraft({bool scrollToResults = true}) {
    if (!_canAnalyzeDraft) return;
    HapticFeedback.mediumImpact();
    final enemiesSnapshot = _enemiesList;
    final alliesSnapshot = _alliesList;
    final eval = WrMathEngineService.instance.evaluateChampionInLab(
      role: _selectedRole,
      allies: alliesSnapshot,
      enemies: enemiesSnapshot,
      candidateChampion: _selectedCandidate,
      laneRival: _enemyLaneRival,
      alliesByLane: Map<String, String>.from(_alliesByLane),
    );
    final hasAnyEffective = eval != null && _effectiveSuggestionsFor(eval).isNotEmpty;
    setState(() {
      _evaluation = eval;
      _v4Analysis = null;
      _v4AiLoading = false;
      _hasPendingChanges = false;
      _analyzedEnemiesCount = enemiesSnapshot.length;
      _analyzedAlliesCount = alliesSnapshot.length;
      _suggestionOffset = 0;
      _reachedEffectivenessFloor = !hasAnyEffective;
    });
    _fetchV4Analysis(includeAi: false);
    if (scrollToResults) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollCtrl.hasClients) {
          _scrollCtrl.animateTo(
            (_scrollCtrl.position.maxScrollExtent * 0.55).clamp(
              0.0,
              _scrollCtrl.position.maxScrollExtent,
            ),
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  Future<void> _fetchV4Analysis({required bool includeAi}) async {
    if (_selectedCandidate.trim().isEmpty) return;
    final reqId = ++_v4RequestSeq;
    if (includeAi && mounted) {
      setState(() => _v4AiLoading = true);
    }
    final res = await NativeService.analyzeWithV4(
      mode: 'LABORATORIO',
      champion: _selectedCandidate,
      role: _selectedRole,
      allies: _alliesList,
      enemies: _enemiesList,
      laneRival: _enemyLaneRival,
      includeAiExplanation: includeAi,
      language: LanguageService.instance.currentLanguage,
    );
    if (!mounted || reqId != _v4RequestSeq) return;
    setState(() {
      if (res != null) {
        _v4Analysis = res;
      }
      _v4AiLoading = false;
    });
  }

  void _removeDuplicateEverywhere(String champ) {
    _enemiesByLane.removeWhere((_, v) => v == champ);
    _alliesByLane.removeWhere((_, v) => v == champ);
    if (_selectedCandidate == champ) {
      _selectedCandidate = '';
    }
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

  void _pickEnemyForLane(String lane) {
    final laneLabel = _slotLaneLabel(lane);
    _pickChampionFor(
      title: 'Enemigo en $laneLabel',
      accent: lane == _selectedRole ? AppTheme.hextechGold : AppTheme.hextechCrimson,
      current: _enemiesByLane[lane] ?? '',
      onPicked: (champ) {
        setState(() {
          _removeDuplicateEverywhere(champ);
          _enemiesByLane[lane] = champ;
          _markDraftModified();
        });
      },
    );
  }

  void _pickAllyForLane(String lane) {
    if (lane == _selectedRole) {
      _pickCandidate();
      return;
    }
    final laneLabel = _slotLaneLabel(lane);
    _pickChampionFor(
      title: 'Aliado en $laneLabel',
      accent: AppTheme.hextechCyan,
      current: _alliesByLane[lane] ?? '',
      onPicked: (champ) {
        setState(() {
          _removeDuplicateEverywhere(champ);
          _alliesByLane[lane] = champ;
          _markDraftModified();
        });
      },
    );
  }

  void _pickCandidate() {
    _pickChampionFor(
      title: 'Tu campeón (${_slotLaneLabel(_selectedRole)})',
      accent: AppTheme.hextechGold,
      current: _selectedCandidate,
      onPicked: (champ) {
        setState(() {
          _removeDuplicateEverywhere(champ);
          _selectedCandidate = champ;
          _markDraftModified();
        });
      },
    );
  }

  void _clearLab() {
    HapticFeedback.lightImpact();
    _v4RequestSeq++;
    setState(() {
      _enemiesByLane.clear();
      _alliesByLane.clear();
      _selectedCandidate = '';
      _evaluation = null;
      _v4Analysis = null;
      _v4AiLoading = false;
      _hasPendingChanges = false;
      _analyzedEnemiesCount = 0;
      _analyzedAlliesCount = 0;
      _suggestionOffset = 0;
      _reachedEffectivenessFloor = false;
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
                controller: _scrollCtrl,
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
                      if (_enemiesByLane.isNotEmpty || _alliesByLane.isNotEmpty || _selectedCandidate.isNotEmpty)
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
                              setState(() {
                                _selectedRole = lane;
                                _alliesByLane.remove(lane);
                                _markDraftModified();
                              });
                              widget.onRoleChanged?.call(lane);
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

                  // 2. 5 Campeones Enemigos ordenados por línea (Top · Jg · Mid · Adc · Supp)
                  _LabSectionTitle(
                    step: '2',
                    title: 'Equipo Enemigo (${_enemiesList.length}/5)',
                    accent: AppTheme.hextechCrimson,
                  ),
                  const SizedBox(height: 8),
                  _LaneOrderedSlotsRow(
                    lanes: _orderedLanes,
                    laneLabel: _slotLaneLabel,
                    championsByLane: _enemiesByLane,
                    highlightLane: _selectedRole,
                    isAllyRow: false,
                    accent: AppTheme.hextechCrimson,
                    onTapSlot: (lane) {
                      if ((_enemiesByLane[lane] ?? '').isNotEmpty) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _enemiesByLane.remove(lane);
                          _markDraftModified();
                        });
                      } else {
                        _pickEnemyForLane(lane);
                      }
                    },
                  ),

                  const SizedBox(height: 16),

                  // 3. Tu Equipo ordenado por línea (tu posición elegida brilla en dorado)
                  _LabSectionTitle(
                    step: '3',
                    title: 'Tu Equipo (${_alliesList.length + (_selectedCandidate.isNotEmpty ? 1 : 0)}/5)',
                    accent: AppTheme.hextechCyan,
                  ),
                  const SizedBox(height: 8),
                  _LaneOrderedSlotsRow(
                    lanes: _orderedLanes,
                    laneLabel: _slotLaneLabel,
                    championsByLane: {
                      ..._alliesByLane,
                      if (_selectedCandidate.isNotEmpty) _selectedRole: _selectedCandidate,
                    },
                    highlightLane: _selectedRole,
                    isAllyRow: true,
                    accent: AppTheme.hextechCyan,
                    onTapSlot: (lane) {
                      if (lane == _selectedRole) {
                        _pickCandidate();
                      } else if ((_alliesByLane[lane] ?? '').isNotEmpty) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _alliesByLane.remove(lane);
                          _markDraftModified();
                        });
                      } else {
                        _pickAllyForLane(lane);
                      }
                    },
                  ),

                  const SizedBox(height: 16),

                  // 4. Tu campeón a consultar (sincronizado con tu casilla dorada)
                  _LabSectionTitle(
                    step: '4',
                    title: _enemyLaneRival != null
                        ? 'Tu campeón (${_slotLaneLabel(_selectedRole)}) vs $_enemyLaneRival'
                        : 'Tu campeón a consultar (${_slotLaneLabel(_selectedRole)})',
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

                  const SizedBox(height: 16),

                  // Botón de análisis manual con ícono de búsqueda
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _canAnalyzeDraft
                            ? () {
                                if (_evaluation == null) {
                                  _analyzeDraft();
                                } else {
                                  _consultNextDraftBatch();
                                }
                              }
                            : null,
                        icon: Icon(
                          _evaluation == null
                              ? Icons.search_rounded
                              : Icons.refresh_rounded,
                          size: 20,
                        ),
                        label: Text(
                          _evaluation == null
                              ? 'Analizar Draft'
                              : 'Volver a consultar Draft',
                          style: AppTypography.display(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: _canAnalyzeDraft ? Colors.black : Colors.white38,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.hextechCyan,
                          disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
                          foregroundColor: Colors.black,
                          disabledForegroundColor: Colors.white38,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: _canAnalyzeDraft
                                  ? AppTheme.hextechCyan
                                  : Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _canAnalyzeDraft
                            ? 'Listo para analizar: ${_enemiesList.length} ${_enemiesList.length == 1 ? 'enemigo' : 'enemigos'} · ${_alliesList.length} ${_alliesList.length == 1 ? 'aliado' : 'aliados'} + $_selectedCandidate'
                            : (_selectedCandidate.isEmpty
                                ? 'Agrega los campeones que desees y elige tu campeón para analizar.'
                                : 'Agrega al menos 1 enemigo o aliado antes de presionar buscar.'),
                        textAlign: TextAlign.center,
                        style: AppTypography.body(
                          fontSize: 11.5,
                          color: _canAnalyzeDraft
                              ? AppTheme.hextechCyan.withValues(alpha: 0.85)
                              : Colors.white54,
                        ),
                      ),
                    ],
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
                                      'Compatibilidad en ${WrMathEngineService.laneDisplayName(eval.role)} · $_analyzedEnemiesCount enem. / $_analyzedAlliesCount aliad.',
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
                          // Build Adaptativa V4 (5 objetos + Botas Nv. 3 + Hechizos + Swaps + IA Local V4.1)
                          _buildV4AdaptiveSection(eval),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Más sugerencias con mayor sinergia o utilidad aparte del elegido
                    Builder(
                      builder: (context) {
                        final effectiveAll = _effectiveSuggestionsFor(eval);
                        final visibleSuggestions = _visibleSuggestionsFor(eval);
                        final rangeStart = visibleSuggestions.isEmpty ? 0 : _suggestionOffset + 1;
                        final rangeEnd = _suggestionOffset + visibleSuggestions.length;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    'OTRAS OPCIONES CON ALTA SINERGIA / UTILIDAD',
                                    style: AppTypography.display(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.hextechEmerald,
                                    ),
                                  ),
                                ),
                                if (effectiveAll.isNotEmpty && visibleSuggestions.isNotEmpty)
                                  Text(
                                    '$rangeStart–$rangeEnd de ${effectiveAll.length} (≥50%)',
                                    style: AppTypography.body(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white60,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (_reachedEffectivenessFloor) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(14),
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  color: AppTheme.hextechGold.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AppTheme.hextechGold.withValues(alpha: 0.50),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.info_outline_rounded,
                                          size: 18,
                                          color: AppTheme.hextechGold,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Los campeones restantes ya no son tan efectivos en este Draft',
                                            style: AppTypography.display(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.hextechGold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (effectiveAll.isNotEmpty && _suggestionOffset > 0) ...[
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton.icon(
                                          onPressed: _resetSuggestionsToTop,
                                          icon: const Icon(
                                            Icons.restart_alt_rounded,
                                            size: 16,
                                            color: AppTheme.hextechCyan,
                                          ),
                                          label: Text(
                                            'Volver a ver las mejores opciones',
                                            style: AppTypography.display(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.hextechCyan,
                                            ),
                                          ),
                                          style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            minimumSize: Size.zero,
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                            ...visibleSuggestions.map((s) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: InkWell(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _selectedCandidate = s.name);
                                    _analyzeDraft(scrollToResults: false);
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
                        );
                      },
                    ),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _buildV4AdaptiveSection(DraftLabEvaluation eval) {
    final v4 = _v4Analysis;
    final patch = (v4?['patch'] ?? '').toString();
    final spells = (v4?['spells'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    final boots = (v4?['bootsTier3'] ?? '').toString();
    final runesText = (v4?['runes'] ?? eval.runes).toString();
    final runeSwaps = (v4?['runeSwaps'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    final rawItems = (v4?['items'] as List?) ?? const [];
    final v4Items = rawItems
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    final displayItems = v4Items.isNotEmpty
        ? v4Items
        : eval.items
            .take(5)
            .map((name) => <String, dynamic>{
                  'name': name,
                  'roleInBuild': 'core',
                  'reason': '',
                  'isNewDiscovery': false,
                })
            .toList();
    final aiText = (v4?['aiExplanation'] ?? '').toString().trim();
    final engineMode = (v4?['engineMode'] ?? '').toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'BUILD ADAPTATIVA V4',
              style: AppTypography.display(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: AppTheme.hextechGold,
              ),
            ),
            if (patch.isNotEmpty) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.hextechCyan.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.hextechCyan.withValues(alpha: 0.4)),
                ),
                child: Text(
                  'Parche $patch',
                  style: AppTypography.body(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.hextechCyan,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        // Runas adaptadas (íconos)
        Wrap(
          spacing: 6,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: WrIconService.parseRuneNames(runesText).map((r) {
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
          }).toList(),
        ),
        if (runeSwaps.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: runeSwaps.map((sw) {
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.hextechGold.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.4)),
                ),
                child: Text(
                  'Swap: $sw',
                  style: AppTypography.body(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.hextechGold,
                  ),
                ),
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 10),
        // 5 Objetos adaptados + Bota Nv. 3 + Hechizos
        Wrap(
          spacing: 6,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: displayItems.map((it) {
            final name = (it['name'] ?? '').toString();
            final isNew = it['isNewDiscovery'] == true;
            final isSit = (it['roleInBuild'] ?? '') == 'situational';
            final p = WrIconService.instance.itemAssetPath(name);
            return Tooltip(
              message: isNew ? '$name (Nuevo en parche)' : name,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isNew
                            ? AppTheme.hextechEmerald
                            : (isSit ? AppTheme.hextechGold : AppTheme.hextechCyan),
                        width: isNew ? 1.8 : 1.2,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: WrIconService.buildIconWidget(
                        p,
                        fallback: const Icon(Icons.shield_outlined, size: 17, color: AppTheme.hextechCyan),
                      ),
                    ),
                  ),
                  if (isNew)
                    Positioned(
                      right: -4,
                      top: -5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechEmerald,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'NEW',
                          style: AppTypography.display(
                            fontSize: 7,
                            fontWeight: FontWeight.w900,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          }).toList(),
        ),
        if (boots.isNotEmpty || spells.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            [
              if (boots.isNotEmpty) 'Bota Nv.3: $boots',
              if (spells.isNotEmpty) 'Hechizos: ${spells.join(' · ')}',
            ].join('   |   '),
            style: AppTypography.body(fontSize: 11.5, color: Colors.white70),
          ),
        ],
        // Motivos de los objetos situacionales/nuevos
        ...displayItems
            .where((it) =>
                (it['roleInBuild'] == 'situational' || it['isNewDiscovery'] == true) &&
                (it['reason'] ?? '').toString().trim().isNotEmpty)
            .take(2)
            .map((it) => Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '• ${it['name']}: ${it['reason']}',
                    style: AppTypography.body(
                      fontSize: 11.5,
                      color: it['isNewDiscovery'] == true
                          ? AppTheme.hextechEmerald
                          : Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                )),
        const SizedBox(height: 12),
        // Explicación táctica con IA Local V4.1 (modo LABORATORIO)
        if (aiText.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: AppTheme.hextechCyan.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.hextechCyan.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.psychology_rounded, size: 15, color: AppTheme.hextechCyan),
                    const SizedBox(width: 6),
                    Text(
                      engineMode == 'v4_symbolic_plus_slm'
                          ? 'ANÁLISIS IA LOCAL V4.1'
                          : 'RESUMEN TÁCTICO V4',
                      style: AppTypography.display(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.hextechCyan,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  aiText,
                  style: AppTypography.body(
                    fontSize: 12.2,
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
              ],
            ),
          )
        else
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _v4AiLoading
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      _fetchV4Analysis(includeAi: true);
                    },
              icon: _v4AiLoading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.hextechCyan,
                      ),
                    )
                  : const Icon(Icons.psychology_rounded, size: 16, color: AppTheme.hextechCyan),
              label: Text(
                _v4AiLoading ? 'Razonando con IA Local V4...' : 'Explicar Draft con IA Local V4',
                style: AppTypography.display(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.hextechCyan,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppTheme.hextechCyan.withValues(alpha: 0.55)),
                backgroundColor: AppTheme.hextechCyan.withValues(alpha: 0.08),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
      ],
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

class _LaneOrderedSlotsRow extends StatelessWidget {
  final List<String> lanes;
  final String Function(String lane) laneLabel;
  final Map<String, String> championsByLane;
  final String highlightLane;
  final bool isAllyRow;
  final Color accent;
  final ValueChanged<String> onTapSlot;

  const _LaneOrderedSlotsRow({
    required this.lanes,
    required this.laneLabel,
    required this.championsByLane,
    required this.highlightLane,
    required this.isAllyRow,
    required this.accent,
    required this.onTapSlot,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: lanes.map((lane) {
        final name = championsByLane[lane] ?? '';
        final hasChamp = name.isNotEmpty;
        final isUserLane = lane == highlightLane;
        final isGoldSlot = isAllyRow && isUserLane;
        final slotAccent = isGoldSlot ? AppTheme.hextechGold : accent;
        final borderColor = isGoldSlot
            ? AppTheme.hextechGold.withValues(alpha: hasChamp ? 0.95 : 0.72)
            : (isUserLane && !isAllyRow
                ? AppTheme.hextechCrimson.withValues(alpha: hasChamp ? 0.95 : 0.65)
                : (hasChamp
                    ? slotAccent.withValues(alpha: 0.7)
                    : Colors.white.withValues(alpha: 0.12)));

        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: InkWell(
              onTap: () => onTapSlot(lane),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                height: 78,
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                decoration: BoxDecoration(
                  color: isGoldSlot
                      ? AppTheme.hextechGold.withValues(alpha: hasChamp ? 0.18 : 0.11)
                      : (hasChamp ? slotAccent.withValues(alpha: 0.12) : AppTheme.cardDark),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: borderColor,
                    width: isGoldSlot ? 1.5 : 1.0,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      isGoldSlot
                          ? '★ ${laneLabel(lane)}'
                          : (isUserLane && !isAllyRow ? 'vs ${laneLabel(lane)}' : laneLabel(lane)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.display(
                        fontSize: 9.2,
                        fontWeight: FontWeight.w800,
                        color: isGoldSlot
                            ? AppTheme.hextechGold
                            : (isUserLane && !isAllyRow
                                ? AppTheme.hextechCrimson
                                : Colors.white60),
                      ),
                    ),
                    if (hasChamp) ...[
                      ChampionAvatar(
                        championName: name,
                        size: 34,
                        borderColor: slotAccent,
                        borderWidth: isGoldSlot ? 1.8 : 1.4,
                      ),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.body(
                          fontSize: 9.2,
                          fontWeight: isGoldSlot ? FontWeight.w700 : FontWeight.w500,
                          color: Colors.white,
                        ),
                      ),
                    ] else ...[
                      Icon(
                        Icons.add_rounded,
                        color: slotAccent.withValues(alpha: isGoldSlot ? 0.9 : 0.6),
                        size: 22,
                      ),
                      Text(
                        isGoldSlot ? 'Tú' : 'Vacío',
                        maxLines: 1,
                        style: AppTypography.body(
                          fontSize: 8.8,
                          color: isGoldSlot
                              ? AppTheme.hextechGold.withValues(alpha: 0.85)
                              : Colors.white38,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}
