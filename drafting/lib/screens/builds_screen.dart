import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../core/services/v4_knowledge_sync_service.dart';
import '../core/services/wr_icon_service.dart';
import '../core/services/wr_math_engine_service.dart';
import '../features/coach/coach_champion_context.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/champion_avatar.dart';
import '../theme/app_theme.dart';

/// Pantalla de Builds, Runas, Counters y Combos para los 143 campeones de Wild Rift.
/// 100% offline, instantánea (< 1 ms) y sin anuncios invasivos.
class BuildsScreen extends StatefulWidget {
  final String? initialRole;
  final ValueChanged<CoachChampionContext>? onSendToCoach;

  const BuildsScreen({
    super.key,
    this.initialRole,
    this.onSendToCoach,
  });

  @override
  State<BuildsScreen> createState() => _BuildsScreenState();
}

class _BuildsScreenState extends State<BuildsScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _loading = true;
  bool _syncingOta = false;
  String _selectedLane = 'Todos';
  String _query = '';

  static const List<String> _laneFilters = [
    'Todos',
    'Baron',
    'Jungle',
    'Mid',
    'Dragon',
    'Support',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialRole != null && _laneFilters.contains(widget.initialRole)) {
      _selectedLane = widget.initialRole!;
    }
    _initData();
    WrMathEngineService.instance.otaRevision.addListener(_onOtaUpdated);
  }

  void _onOtaUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _initData() async {
    await Future.wait([
      WrMathEngineService.instance.ensureLoaded(),
      WrIconService.instance.ensureLoaded(),
    ]);
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _forceSyncV4() async {
    if (_syncingOta) return;
    HapticFeedback.lightImpact();
    setState(() => _syncingOta = true);
    final updated = await V4KnowledgeSyncService.instance.syncIfDue(force: true);
    if (!mounted) return;
    setState(() => _syncingOta = false);
    final patch = V4KnowledgeSyncService.instance.activePatch;
    if (updated) {
      AppSnackBar.showSuccess(
        context,
        'Datos V4 actualizados${patch.isNotEmpty ? ' (Parche $patch)' : ''}',
      );
    } else {
      AppSnackBar.showSuccess(
        context,
        'Datos V4 al día${patch.isNotEmpty ? ' (Parche $patch)' : ''}',
      );
    }
  }

  @override
  void dispose() {
    WrMathEngineService.instance.otaRevision.removeListener(_onOtaUpdated);
    _searchCtrl.dispose();
    super.dispose();
  }

  List<WrChampionData> get _filteredChampions {
    final base = WrMathEngineService.instance.championsForLane(_selectedLane);
    if (_query.trim().isEmpty) return base;
    final q = _query.trim().toLowerCase();
    return base.where((c) => c.name.toLowerCase().contains(q)).toList();
  }

  void _openChampionDetail(String champName, {String? role}) {
    HapticFeedback.selectionClick();
    final targetRole = role ?? (_selectedLane != 'Todos' ? _selectedLane : null);
    final profile = WrMathEngineService.instance.getChampionProfile(
      champName,
      role: targetRole,
    );
    if (profile == null) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ChampionBuildSheet(
        initialProfile: profile,
        onSelectChampion: (otherName) {
          Navigator.of(ctx).pop();
          _openChampionDetail(otherName);
        },
        onSendToCoach: widget.onSendToCoach != null
            ? (champCtx) {
                Navigator.of(ctx).pop();
                widget.onSendToCoach!(champCtx);
              }
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final champions = _loading ? <WrChampionData>[] : _filteredChampions;

    return Container(
      decoration: const BoxDecoration(
        gradient: AppTheme.screenBackgroundGradient,
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppTheme.hextechGold.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.hextechGold.withValues(alpha: 0.4),
                      ),
                    ),
                    child: const Icon(
                      Icons.auto_stories_rounded,
                      color: AppTheme.hextechGold,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Libro de conocimiento',
                          style: AppTypography.display(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          _loading
                              ? 'Runas, objetos y sinergias de Wild Rift'
                              : 'Runas, objetos y sinergias de los ${WrMathEngineService.instance.allChampions.length} campeones',
                          style: AppTypography.body(
                            fontSize: 12,
                            color: Colors.white60,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Sincronizar datos V4 ahora',
                    onPressed: _syncingOta ? null : _forceSyncV4,
                    icon: _syncingOta
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.hextechCyan,
                            ),
                          )
                        : const Icon(
                            Icons.sync_rounded,
                            color: AppTheme.hextechCyan,
                            size: 22,
                          ),
                  ),
                ],
              ),
            ),

            // Buscador
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                style: AppTypography.body(color: Colors.white, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Buscar campeón (ej. Yasuo, Lux, Lee Sin)...',
                  hintStyle: AppTypography.body(color: Colors.white38, fontSize: 13.5),
                  prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.hextechCyan, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: AppTheme.cardDark.withValues(alpha: 0.85),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppTheme.hextechCyan, width: 1.3),
                  ),
                ),
              ),
            ),

            // Filtros de línea
            SizedBox(
              height: 42,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                scrollDirection: Axis.horizontal,
                itemCount: _laneFilters.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, idx) {
                  final lane = _laneFilters[idx];
                  final selected = _selectedLane == lane;
                  final label = lane == 'Todos'
                      ? 'Todos'
                      : WrMathEngineService.laneShortName(lane);
                  return ChoiceChip(
                    label: Text(
                      label,
                      style: AppTypography.display(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected ? Colors.black : Colors.white70,
                      ),
                    ),
                    selected: selected,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() => _selectedLane = lane);
                    },
                    selectedColor: AppTheme.hextechCyan,
                    backgroundColor: AppTheme.cardDark,
                    side: BorderSide(
                      color: selected
                          ? AppTheme.hextechCyan
                          : Colors.white.withValues(alpha: 0.12),
                    ),
                    showCheckmark: false,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  );
                },
              ),
            ),

            const SizedBox(height: 6),

            // Lista de campeones
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: AppTheme.hextechCyan),
                    )
                  : champions.isEmpty
                      ? Center(
                          child: Text(
                            'No se encontraron campeones para "$_query"',
                            style: AppTypography.body(color: Colors.white54),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
                          itemCount: champions.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final champ = champions[index];
                            return _ChampionCardTile(
                              champ: champ,
                              activeLaneFilter: _selectedLane == 'Todos' ? null : _selectedLane,
                              onTap: () => _openChampionDetail(champ.name),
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

class _ChampionCardTile extends StatelessWidget {
  final WrChampionData champ;
  final String? activeLaneFilter;
  final VoidCallback onTap;

  const _ChampionCardTile({
    required this.champ,
    this.activeLaneFilter,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final rolesText = champ.roles.map(WrMathEngineService.laneShortName).join(' · ');
    final activeOpt = champ.optionsForRole(activeLaneFilter).first;
    final coreBuild = activeOpt.items.take(3).join(' → ');

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.cardDark.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Row(
          children: [
            ChampionAvatar(
              championName: champ.name,
              size: 52,
              borderColor: AppTheme.hextechCyan.withValues(alpha: 0.65),
              borderWidth: 1.6,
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
                          champ.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.display(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechCyan.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          rolesText,
                          style: AppTypography.body(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.hextechCyan,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      _CompactPowerCurveDots(curve: champ.powerCurve),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    coreBuild,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.body(
                      fontSize: 12,
                      color: AppTheme.hextechGold.withValues(alpha: 0.9),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    champ.plainStrengths.first,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.body(
                      fontSize: 11.5,
                      color: Colors.white54,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: Colors.white38,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}

Color _powerStageColor(int level) {
  switch (level) {
    case 3:
      return const Color(0xFF22C55E); // Verde: Fuerte
    case 2:
      return const Color(0xFFFACC15); // Amarillo: Medio
    default:
      return const Color(0xFFEF4444); // Rojo: Débil
  }
}

String _powerStageLabel(int level) {
  switch (level) {
    case 3:
      return 'Fuerte';
    case 2:
      return 'Medio';
    default:
      return 'Débil';
  }
}

Color _runeTreeColor(String treeName) {
  final t = WrIconService.normalizeKey(treeName);
  if (t.contains('precision')) return const Color(0xFFF5C542); // Amarillo
  if (t.contains('valor')) return const Color(0xFF4ADE80); // Verde
  if (t.contains('dominacion')) return const Color(0xFFF87171); // Rojo
  if (t.contains('inspiracion')) return const Color(0xFF38BDF8); // Azul
  return AppTheme.hextechGold;
}

class _CompactPowerCurveDots extends StatelessWidget {
  final List<int> curve;

  const _CompactPowerCurveDots({required this.curve});

  @override
  Widget build(BuildContext context) {
    final stages = curve.length == 3 ? curve : const [2, 2, 2];
    return Tooltip(
      message:
          'Temprano: ${_powerStageLabel(stages[0])} · Medio: ${_powerStageLabel(stages[1])} · Tardío: ${_powerStageLabel(stages[2])}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final c = _powerStageColor(stages[i]);
            return Container(
              width: 6,
              height: 6,
              margin: EdgeInsets.only(right: i < 2 ? 3 : 0),
              decoration: BoxDecoration(
                color: c,
                shape: BoxShape.circle,
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _PowerCurveCard extends StatelessWidget {
  final List<int> curve;

  const _PowerCurveCard({required this.curve});

  @override
  Widget build(BuildContext context) {
    final stages = curve.length == 3 ? curve : const [2, 2, 2];
    const labels = ['Temprano', 'Medio', 'Tardío'];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.cardDark.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.timeline_rounded, color: AppTheme.hextechCyan, size: 16),
              const SizedBox(width: 6),
              Text(
                'Relevancia por Etapa de la Partida',
                style: AppTypography.display(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: List.generate(3, (i) {
              final lvl = stages[i];
              final color = _powerStageColor(lvl);
              final text = _powerStageLabel(lvl);
              return Expanded(
                child: Container(
                  margin: EdgeInsets.only(right: i < 2 ? 8 : 0),
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: color.withValues(alpha: 0.45)),
                  ),
                  child: Column(
                    children: [
                      Text(
                        labels[i],
                        style: AppTypography.body(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white70,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            text,
                            style: AppTypography.display(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: color,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _ChampionBuildSheet extends StatefulWidget {
  final WrChampionProfile initialProfile;
  final ValueChanged<String> onSelectChampion;
  final ValueChanged<CoachChampionContext>? onSendToCoach;

  const _ChampionBuildSheet({
    required this.initialProfile,
    required this.onSelectChampion,
    this.onSendToCoach,
  });

  @override
  State<_ChampionBuildSheet> createState() => _ChampionBuildSheetState();
}

class _ChampionBuildSheetState extends State<_ChampionBuildSheet> {
  late WrChampionProfile _profile;
  int _selectedOptionIndex = 0;

  static const List<MapEntry<String, String>> _v4ThreatScenarios = [
    MapEntry('', 'Estándar'),
    MapEntry('heavy_tank', 'Vs Tanques'),
    MapEntry('heavy_heal', 'Vs Curas'),
    MapEntry('heavy_shield', 'Vs Escudos'),
    MapEntry('heavy_ap', 'Vs AP'),
    MapEntry('heavy_ad', 'Vs AD'),
    MapEntry('heavy_cc', 'Vs CC'),
    MapEntry('heavy_burst', 'Vs Burst'),
  ];

  String _selectedThreat = '';
  Map<String, dynamic>? _v4BookAnalysis;
  bool _v4BookAiLoading = false;
  int _v4BookSeq = 0;

  @override
  void initState() {
    super.initState();
    _profile = widget.initialProfile;
    _fetchV4BookAnalysis(includeAi: false);
  }

  Future<void> _fetchV4BookAnalysis({required bool includeAi}) async {
    final seq = ++_v4BookSeq;
    if (includeAi && mounted) {
      setState(() => _v4BookAiLoading = true);
    }
    final res = await NativeService.analyzeWithV4(
      mode: 'LIBRO',
      champion: _profile.data.name,
      role: _profile.selectedRole,
      focusThreat: _selectedThreat.isEmpty ? null : _selectedThreat,
      includeAiExplanation: includeAi,
      language: LanguageService.instance.currentLanguage,
    );
    if (!mounted || seq != _v4BookSeq) return;
    setState(() {
      if (res != null) {
        _v4BookAnalysis = res;
      }
      _v4BookAiLoading = false;
    });
  }

  void _switchRole(String newRole) {
    if (newRole == _profile.selectedRole) return;
    HapticFeedback.selectionClick();
    final updated = WrMathEngineService.instance.getChampionProfile(
      _profile.data.name,
      role: newRole,
    );
    if (updated != null) {
      setState(() {
        _profile = updated;
        _selectedOptionIndex = 0;
        _v4BookAiLoading = false;
      });
      _fetchV4BookAnalysis(includeAi: false);
    }
  }

  WrBuildOption get _activeOption {
    final opts = _profile.buildOptions;
    if (opts.isEmpty) {
      return WrBuildOption(
        label: 'Estándar',
        runes: _profile.data.runes,
        items: _profile.data.items,
      );
    }
    final safeIdx = _selectedOptionIndex.clamp(0, opts.length - 1);
    return opts[safeIdx];
  }

  void _copyBuild(BuildContext context) {
    final c = _profile.data;
    final opt = _activeOption;
    final roleLabel = WrMathEngineService.laneDisplayName(_profile.selectedRole);
    final curve = c.powerCurve;
    final curveText =
        'Temprano: ${_powerStageLabel(curve[0])} | Medio: ${_powerStageLabel(curve[1])} | Tardío: ${_powerStageLabel(curve[2])}';
    final text = StringBuffer()
      ..writeln('⚡ BUILD & RUNAS · ${c.name.toUpperCase()} ($roleLabel · ${opt.label})')
      ..writeln('📈 Etapas: $curveText')
      ..writeln('✨ Runas: ${opt.runes}')
      ..writeln('🛡️ Objetos Core: ${opt.items.join(' → ')}')
      ..writeln('🩸 Cortacuras: ${_profile.antiHealItem} | 🔰 Antiescudos: ${_profile.antiShieldItem}')
      ..writeln('🤝 Mejores Combos: ${_profile.bestCombos.take(4).join(', ')}')
      ..writeln('💪 Fuerte contra ($roleLabel): ${_profile.strongAgainst.take(4).join(', ')}')
      ..writeln('⚠️ Débil contra ($roleLabel): ${_profile.weakAgainst.take(4).join(', ')}')
      ..writeln('📱 Drafting (Play Store · 100% Seguro)');

    Clipboard.setData(ClipboardData(text: text.toString()));
    HapticFeedback.mediumImpact();
    AppSnackBar.showSuccess(context, 'Build y Runas de ${c.name} ($roleLabel) copiadas');
  }

  void _sendToCoach() {
    final callback = widget.onSendToCoach;
    if (callback == null) return;
    HapticFeedback.mediumImpact();
    final c = _profile.data;
    final opt = _activeOption;
    final roleDisplay = WrMathEngineService.laneDisplayName(_profile.selectedRole);

    String? threatLabel;
    if (_selectedThreat.isNotEmpty) {
      for (final entry in _v4ThreatScenarios) {
        if (entry.key == _selectedThreat) {
          threatLabel = entry.value;
          break;
        }
      }
    }

    final v4 = _v4BookAnalysis;
    final v4Boots = (v4?['bootsTier3'] ?? '').toString().trim();
    final v4Spells = (v4?['spells'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    final v4RuneSwaps = (v4?['runeSwaps'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    final v4Items = ((v4?['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => (m['name'] ?? '').toString().trim())
        .where((name) => name.isNotEmpty)
        .toList();

    final champCtx = CoachChampionContext(
      championName: c.name,
      role: _profile.selectedRole,
      roleDisplay: roleDisplay,
      buildLabel: opt.label,
      damageType: c.damageTypeLabel,
      powerCurve: List<int>.from(c.powerCurve),
      strengths: List<String>.from(c.plainStrengths),
      runes: opt.runes,
      items: List<String>.from(opt.items),
      antiHealItem: _profile.antiHealItem,
      antiShieldItem: _profile.antiShieldItem,
      bestCombos: List<String>.from(_profile.bestCombos),
      strongAgainst: List<String>.from(_profile.strongAgainst),
      weakAgainst: List<String>.from(_profile.weakAgainst),
      v4ThreatLabel: threatLabel,
      v4Boots: v4Boots.isNotEmpty ? v4Boots : null,
      v4Spells: v4Spells,
      v4Items: v4Items,
      v4RuneSwaps: v4RuneSwaps,
    );

    callback(champCtx);
  }

  @override
  Widget build(BuildContext context) {
    final c = _profile.data;
    final roleDisplay = WrMathEngineService.laneDisplayName(_profile.selectedRole);
    final opts = _profile.buildOptions;
    final activeOpt = _activeOption;
    final parsedRunes = WrIconService.parseRunePage(activeOpt.runes);
    final primaryColor = _runeTreeColor(parsedRunes.primaryTree);
    final secondaryColor = _runeTreeColor(parsedRunes.secondaryTree);

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      minChildSize: 0.55,
      maxChildSize: 0.95,
      builder: (context, scrollCtrl) {
        return Container(
          decoration: BoxDecoration(
            color: AppTheme.deepDarkBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(
              top: BorderSide(
                color: AppTheme.hextechCyan.withValues(alpha: 0.4),
                width: 1.4,
              ),
            ),
          ),
          child: Column(
            children: [
              // Handle
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 6),
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  children: [
                    // Encabezado del campeón
                    Row(
                      children: [
                        ChampionAvatar(
                          championName: c.name,
                          size: 66,
                          borderColor: AppTheme.hextechGold,
                          borderWidth: 2.2,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.name,
                                style: AppTypography.display(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                c.roles.map(WrMathEngineService.laneDisplayName).join(' · '),
                                style: AppTypography.body(
                                  fontSize: 12.5,
                                  color: AppTheme.hextechCyan,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                c.damageTypeLabel,
                                style: AppTypography.body(
                                  fontSize: 12,
                                  color: Colors.white60,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.onSendToCoach != null)
                          Tooltip(
                            message: 'Consultar con Aureon (Chat Coach)',
                            child: InkWell(
                              onTap: _sendToCoach,
                              borderRadius: BorderRadius.circular(11),
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [AppTheme.hextechPurple, AppTheme.hextechCyan],
                                  ),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: const Icon(
                                  Icons.auto_awesome,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ),
                            ),
                          ),
                        IconButton(
                          tooltip: 'Copiar build y runas',
                          onPressed: () => _copyBuild(context),
                          icon: const Icon(Icons.share_rounded, color: AppTheme.hextechGold),
                        ),
                      ],
                    ),

                    // Selector de Rol (solo si el campeón se juega en múltiples líneas)
                    if (c.roles.length > 1) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Text(
                            'Rol:',
                            style: AppTypography.body(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.white60,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: c.roles.map((r) {
                                  final isSelected = r == _profile.selectedRole;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(
                                        WrMathEngineService.laneDisplayName(r),
                                        style: AppTypography.display(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: isSelected ? Colors.black : Colors.white70,
                                        ),
                                      ),
                                      selected: isSelected,
                                      onSelected: (_) => _switchRole(r),
                                      selectedColor: AppTheme.hextechCyan,
                                      backgroundColor: AppTheme.cardDark,
                                      side: BorderSide(
                                        color: isSelected
                                            ? AppTheme.hextechCyan
                                            : Colors.white.withValues(alpha: 0.14),
                                      ),
                                      showCheckmark: false,
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 14),

                    // Semáforo de Etapas de la Partida (Temprano / Medio / Tardío)
                    _PowerCurveCard(curve: c.powerCurve),

                    const SizedBox(height: 12),

                    // Fortalezas en español sencillo
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: c.plainStrengths.map((s) {
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: AppTheme.hextechCyan.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppTheme.hextechCyan.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            s,
                            style: AppTypography.body(
                              fontSize: 11.5,
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        );
                      }).toList(),
                    ),

                    // Selector de variante de Runas / Build dentro del rol
                    if (opts.length > 1) ...[
                      const SizedBox(height: 16),
                      Text(
                        'Opciones para $roleDisplay:',
                        style: AppTypography.body(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white60,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: opts.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final opt = entry.value;
                            final selected = idx == _selectedOptionIndex;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(
                                  opt.label,
                                  style: AppTypography.body(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: selected ? Colors.black : Colors.white70,
                                  ),
                                ),
                                selected: selected,
                                onSelected: (_) {
                                  HapticFeedback.selectionClick();
                                  setState(() => _selectedOptionIndex = idx);
                                },
                                selectedColor: AppTheme.hextechGold,
                                backgroundColor: AppTheme.cardDark,
                                side: BorderSide(
                                  color: selected
                                      ? AppTheme.hextechGold
                                      : Colors.white.withValues(alpha: 0.14),
                                ),
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),

                    // Runas recomendadas (5 runas completas + color de rama)
                    _SectionBox(
                      title: 'Runas Recomendadas',
                      icon: Icons.auto_awesome_rounded,
                      accent: AppTheme.hextechGold,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (parsedRunes.primaryTree.isNotEmpty || parsedRunes.secondaryTree.isNotEmpty) ...[
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (parsedRunes.primaryTree.isNotEmpty)
                                  _TreeBadge(
                                    prefix: 'Principal:',
                                    treeName: parsedRunes.primaryTree,
                                    color: primaryColor,
                                  ),
                                if (parsedRunes.secondaryTree.isNotEmpty)
                                  _TreeBadge(
                                    prefix: 'Secundaria:',
                                    treeName: parsedRunes.secondaryTree,
                                    color: secondaryColor,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: parsedRunes.allRunes.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final isKeystone = idx == 0;
                              final isSecondary = idx == parsedRunes.allRunes.length - 1 && idx >= 4;
                              final name = entry.value;
                              final assetPath = WrIconService.instance.runeAssetPath(name);
                              final ringColor = isKeystone
                                  ? AppTheme.hextechGold
                                  : (isSecondary ? secondaryColor : primaryColor);
                              return Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 2),
                                  child: Column(
                                    children: [
                                      Container(
                                        width: isKeystone ? 46 : 38,
                                        height: isKeystone ? 46 : 38,
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: const Color(0xFF1B2434),
                                          border: Border.all(
                                            color: isKeystone
                                                ? ringColor
                                                : ringColor.withValues(alpha: 0.75),
                                            width: isKeystone ? 2 : 1.4,
                                          ),
                                        ),
                                        child: ClipOval(
                                          child: WrIconService.buildIconWidget(
                                            assetPath,
                                            fallback: Icon(
                                              isKeystone ? Icons.star_rounded : Icons.auto_awesome,
                                              color: ringColor,
                                              size: 18,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: AppTypography.body(
                                          fontSize: isKeystone ? 10 : 9,
                                          fontWeight: isKeystone ? FontWeight.w700 : FontWeight.w500,
                                          color: isKeystone ? Colors.white : Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Build de Objetos (visual con íconos)
                    _SectionBox(
                      title: 'Objetos Recomendados',
                      icon: Icons.shield_rounded,
                      accent: AppTheme.hextechCyan,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 10,
                            runSpacing: 12,
                            children: activeOpt.items.asMap().entries.map((e) {
                              final itemName = e.value;
                              final assetPath = WrIconService.instance.itemAssetPath(itemName);
                              return SizedBox(
                                width: 68,
                                child: Column(
                                  children: [
                                    Container(
                                      width: 52,
                                      height: 52,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1B2434),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: AppTheme.hextechCyan.withValues(alpha: 0.55),
                                          width: 1.4,
                                        ),
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(8.5),
                                        child: WrIconService.buildIconWidget(
                                          assetPath,
                                          fallback: Center(
                                            child: Text(
                                              '${e.key + 1}',
                                              style: AppTypography.display(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.hextechCyan,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      itemName,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: AppTypography.body(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                          const Divider(color: Colors.white12, height: 22),
                          Text(
                            'Objetos Situacionales:',
                            style: AppTypography.body(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white60,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _SituationalItemRow(
                            label: 'Si se curan mucho',
                            itemName: _profile.antiHealItem,
                            accent: AppTheme.hextechCrimson,
                          ),
                          const SizedBox(height: 8),
                          _SituationalItemRow(
                            label: 'Si tienen muchos escudos',
                            itemName: _profile.antiShieldItem,
                            accent: AppTheme.hextechPurple,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Adaptación V4 por Amenaza + Explicación IA Local V4.1 (modo LIBRO)
                    _buildV4BookAdaptiveCard(),

                    const SizedBox(height: 14),

                    // Mejores Combos (Sinergias)
                    if (_profile.bestCombos.isNotEmpty)
                      _ChampionChipRowSection(
                        title: 'Mejores Combos (Sinergias)',
                        subtitle: 'Campeones aliados que potencian a ${c.name}',
                        accent: AppTheme.hextechEmerald,
                        champions: _profile.bestCombos,
                        onTapChampion: widget.onSelectChampion,
                      ),

                    const SizedBox(height: 14),

                    // Fuerte contra (filtrado al rol activo)
                    if (_profile.strongAgainst.isNotEmpty)
                      _ChampionChipRowSection(
                        title: 'Fuerte contra ($roleDisplay)',
                        subtitle: 'Matchups favorables para ${c.name} en $roleDisplay',
                        accent: AppTheme.hextechCyan,
                        champions: _profile.strongAgainst,
                        onTapChampion: widget.onSelectChampion,
                      ),

                    const SizedBox(height: 14),

                    // Débil contra (filtrado al rol activo)
                    if (_profile.weakAgainst.isNotEmpty)
                      _ChampionChipRowSection(
                        title: 'Débil contra ($roleDisplay)',
                        subtitle: 'Matchups difíciles en $roleDisplay: juega con cuidado',
                        accent: AppTheme.hextechCrimson,
                        champions: _profile.weakAgainst,
                        onTapChampion: widget.onSelectChampion,
                      ),

                    const SizedBox(height: 18),

                    // Botón de compartir
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () => _copyBuild(context),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('Copiar Build y Runas para compartir'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.hextechGold,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildV4BookAdaptiveCard() {
    final v4 = _v4BookAnalysis;
    final patch = (v4?['patch'] ?? '').toString();
    final boots = (v4?['bootsTier3'] ?? '').toString();
    final spells = (v4?['spells'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    final runeSwaps = (v4?['runeSwaps'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    final items = ((v4?['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    final aiText = (v4?['aiExplanation'] ?? '').toString().trim();
    final engineMode = (v4?['engineMode'] ?? '').toString();

    return _SectionBox(
      title: patch.isNotEmpty ? 'Adaptación V4 (Parche $patch)' : 'Adaptación V4 por Amenaza',
      icon: Icons.psychology_rounded,
      accent: AppTheme.hextechGold,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _v4ThreatScenarios.map((entry) {
                final selected = _selectedThreat == entry.key;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      entry.value,
                      style: AppTypography.display(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: selected ? Colors.black : Colors.white70,
                      ),
                    ),
                    selected: selected,
                    onSelected: (_) {
                      if (_selectedThreat == entry.key) return;
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selectedThreat = entry.key;
                        _v4BookAiLoading = false;
                      });
                      _fetchV4BookAnalysis(includeAi: false);
                    },
                    selectedColor: AppTheme.hextechGold,
                    backgroundColor: AppTheme.cardDark,
                    side: BorderSide(
                      color: selected
                          ? AppTheme.hextechGold
                          : Colors.white.withValues(alpha: 0.14),
                    ),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                  ),
                );
              }).toList(),
            ),
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 10,
              children: items.map((it) {
                final name = (it['name'] ?? '').toString();
                final isNew = it['isNewDiscovery'] == true;
                final isSit = (it['roleInBuild'] ?? '') == 'situational';
                final assetPath = WrIconService.instance.itemAssetPath(name);
                return SizedBox(
                  width: 58,
                  child: Column(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: const Color(0xFF1B2434),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: isNew
                                    ? AppTheme.hextechEmerald
                                    : (isSit ? AppTheme.hextechGold : AppTheme.hextechCyan),
                                width: isNew ? 1.8 : 1.3,
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(7.5),
                              child: WrIconService.buildIconWidget(
                                assetPath,
                                fallback: const Icon(
                                  Icons.shield_outlined,
                                  color: AppTheme.hextechCyan,
                                  size: 18,
                                ),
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
                      const SizedBox(height: 4),
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppTypography.body(
                          fontSize: 9.2,
                          fontWeight: isSit || isNew ? FontWeight.w700 : FontWeight.w500,
                          color: isNew
                              ? AppTheme.hextechEmerald
                              : (isSit ? AppTheme.hextechGold : Colors.white70),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
          if (boots.isNotEmpty || spells.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              [
                if (boots.isNotEmpty) 'Bota Nv.3: $boots',
                if (spells.isNotEmpty) 'Hechizos: ${spells.join(' · ')}',
              ].join('   |   '),
              style: AppTypography.body(fontSize: 11.5, color: Colors.white70),
            ),
          ],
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
                    'Swap de runa: $sw',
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
          ...items
              .where((it) =>
                  (it['roleInBuild'] == 'situational' || it['isNewDiscovery'] == true) &&
                  (it['reason'] ?? '').toString().trim().isNotEmpty)
              .take(2)
              .map((it) => Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '• ${it['name']}: ${it['reason']}',
                      style: AppTypography.body(
                        fontSize: 11.2,
                        color: it['isNewDiscovery'] == true
                            ? AppTheme.hextechEmerald
                            : Colors.white.withValues(alpha: 0.85),
                      ),
                    ),
                  )),
          const SizedBox(height: 12),
          if (aiText.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.hextechGold.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    engineMode == 'v4_symbolic_plus_slm'
                        ? 'EXPLICACIÓN IA LOCAL V4.1'
                        : 'GUÍA ADAPTATIVA V4',
                    style: AppTypography.display(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.hextechGold,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    aiText,
                    style: AppTypography.body(
                      fontSize: 12,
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
                onPressed: _v4BookAiLoading
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        _fetchV4BookAnalysis(includeAi: true);
                      },
                icon: _v4BookAiLoading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.hextechGold,
                        ),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 15, color: AppTheme.hextechGold),
                label: Text(
                  _v4BookAiLoading
                      ? 'Razonando con IA Local V4...'
                      : 'Explicar adaptación con IA Local V4',
                  style: AppTypography.display(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.hextechGold,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: AppTheme.hextechGold.withValues(alpha: 0.55)),
                  backgroundColor: AppTheme.hextechGold.withValues(alpha: 0.08),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TreeBadge extends StatelessWidget {
  final String prefix;
  final String treeName;
  final Color color;

  const _TreeBadge({
    required this.prefix,
    required this.treeName,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            '$prefix $treeName',
            style: AppTypography.body(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionBox extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color accent;
  final Widget child;

  const _SectionBox({
    required this.title,
    required this.icon,
    required this.accent,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.cardDark.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 18),
              const SizedBox(width: 8),
              Text(
                title,
                style: AppTypography.display(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _ChampionChipRowSection extends StatelessWidget {
  final String title;
  final String subtitle;
  final Color accent;
  final List<String> champions;
  final ValueChanged<String> onTapChampion;

  const _ChampionChipRowSection({
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.champions,
    required this.onTapChampion,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.cardDark.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTypography.display(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: AppTypography.body(fontSize: 11.5, color: Colors.white54),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: champions.map((name) {
              return InkWell(
                onTap: () => onTapChampion(name),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: accent.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ChampionAvatar(
                        championName: name,
                        size: 24,
                        borderColor: accent,
                        borderWidth: 1.2,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        name,
                        style: AppTypography.body(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class _SituationalItemRow extends StatelessWidget {
  final String label;
  final String itemName;
  final Color accent;

  const _SituationalItemRow({
    required this.label,
    required this.itemName,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final assetPath = WrIconService.instance.itemAssetPath(itemName);
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: const Color(0xFF1B2434),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: accent.withValues(alpha: 0.65), width: 1.2),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6.5),
            child: WrIconService.buildIconWidget(
              assetPath,
              fallback: Icon(Icons.shield_outlined, color: accent, size: 18),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppTypography.body(fontSize: 11, color: Colors.white60),
              ),
              Text(
                itemName,
                style: AppTypography.body(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
