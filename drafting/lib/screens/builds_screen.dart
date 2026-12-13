import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/services/wr_icon_service.dart';
import '../core/services/wr_math_engine_service.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/champion_avatar.dart';
import '../theme/app_theme.dart';

/// Pantalla de Builds, Runas, Counters y Combos para los 143 campeones de Wild Rift.
/// 100% offline, instantánea (< 1 ms) y sin anuncios invasivos.
class BuildsScreen extends StatefulWidget {
  final String? initialRole;

  const BuildsScreen({
    super.key,
    this.initialRole,
  });

  @override
  State<BuildsScreen> createState() => _BuildsScreenState();
}

class _BuildsScreenState extends State<BuildsScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _loading = true;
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

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<WrChampionData> get _filteredChampions {
    final base = WrMathEngineService.instance.championsForLane(_selectedLane);
    if (_query.trim().isEmpty) return base;
    final q = _query.trim().toLowerCase();
    return base.where((c) => c.name.toLowerCase().contains(q)).toList();
  }

  void _openChampionDetail(String champName) {
    HapticFeedback.selectionClick();
    final profile = WrMathEngineService.instance.getChampionProfile(champName);
    if (profile == null) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ChampionBuildSheet(
        profile: profile,
        onSelectChampion: (otherName) {
          Navigator.of(ctx).pop();
          _openChampionDetail(otherName);
        },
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
                          'Runas, objetos y sinergias de los 143 campeones',
                          style: AppTypography.body(
                            fontSize: 12,
                            color: Colors.white60,
                          ),
                        ),
                      ],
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
  final VoidCallback onTap;

  const _ChampionCardTile({
    required this.champ,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final rolesText = champ.roles.map(WrMathEngineService.laneShortName).join(' · ');
    final coreBuild = champ.items.take(3).join(' → ');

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

class _ChampionBuildSheet extends StatelessWidget {
  final WrChampionProfile profile;
  final ValueChanged<String> onSelectChampion;

  const _ChampionBuildSheet({
    required this.profile,
    required this.onSelectChampion,
  });

  void _copyBuild(BuildContext context) {
    final c = profile.data;
    final text = StringBuffer()
      ..writeln('⚡ BUILD & RUNAS · ${c.name.toUpperCase()} (Wild Rift)')
      ..writeln('🎯 Líneas: ${c.roles.map(WrMathEngineService.laneShortName).join(', ')}')
      ..writeln('✨ Runas: ${c.runes}')
      ..writeln('🛡️ Objetos Core: ${c.items.join(' → ')}')
      ..writeln('🩸 Cortacuras: ${profile.antiHealItem} | 🔰 Antiescudos: ${profile.antiShieldItem}')
      ..writeln('🤝 Mejores Combos: ${profile.bestCombos.take(4).join(', ')}')
      ..writeln('💪 Fuerte contra: ${profile.strongAgainst.take(4).join(', ')}')
      ..writeln('📱 Drafting (Play Store · 100% Seguro)');

    Clipboard.setData(ClipboardData(text: text.toString()));
    HapticFeedback.mediumImpact();
    AppSnackBar.showSuccess(context, 'Build y Runas de ${c.name} copiadas para compartir');
  }

  @override
  Widget build(BuildContext context) {
    final c = profile.data;

    return DraggableScrollableSheet(
      initialChildSize: 0.84,
      minChildSize: 0.55,
      maxChildSize: 0.94,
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
                        IconButton(
                          tooltip: 'Copiar build y runas',
                          onPressed: () => _copyBuild(context),
                          icon: const Icon(Icons.share_rounded, color: AppTheme.hextechGold),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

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

                    const SizedBox(height: 18),

                    // Runas recomendadas (visual con íconos)
                    _SectionBox(
                      title: 'Runas Recomendadas',
                      icon: Icons.auto_awesome_rounded,
                      accent: AppTheme.hextechGold,
                      child: Builder(
                        builder: (_) {
                          final runeNames = WrIconService.parseRuneNames(c.runes);
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: runeNames.asMap().entries.map((entry) {
                              final isKeystone = entry.key == 0;
                              final name = entry.value;
                              final assetPath = WrIconService.instance.runeAssetPath(name);
                              return Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 2),
                                  child: Column(
                                    children: [
                                      Container(
                                        width: isKeystone ? 50 : 42,
                                        height: isKeystone ? 50 : 42,
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: const Color(0xFF1B2434),
                                          border: Border.all(
                                            color: isKeystone
                                                ? AppTheme.hextechGold
                                                : AppTheme.hextechGold.withValues(alpha: 0.45),
                                            width: isKeystone ? 2 : 1.2,
                                          ),
                                        ),
                                        child: ClipOval(
                                          child: assetPath != null
                                              ? Image.asset(assetPath, fit: BoxFit.cover)
                                              : Icon(
                                                  isKeystone ? Icons.star_rounded : Icons.auto_awesome,
                                                  color: AppTheme.hextechGold,
                                                  size: 20,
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
                                          fontSize: isKeystone ? 10.5 : 9.5,
                                          fontWeight: isKeystone ? FontWeight.w700 : FontWeight.w500,
                                          color: isKeystone ? Colors.white : Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          );
                        },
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
                            children: c.items.asMap().entries.map((e) {
                              final itemName = e.value;
                              final assetPath = WrIconService.instance.itemAssetPath(itemName);
                              return SizedBox(
                                width: 64,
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
                                        child: assetPath != null
                                            ? Image.asset(assetPath, fit: BoxFit.cover)
                                            : Center(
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
                            itemName: profile.antiHealItem,
                            accent: AppTheme.hextechCrimson,
                          ),
                          const SizedBox(height: 8),
                          _SituationalItemRow(
                            label: 'Si tienen muchos escudos',
                            itemName: profile.antiShieldItem,
                            accent: AppTheme.hextechPurple,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Mejores Combos (Sinergias)
                    if (profile.bestCombos.isNotEmpty)
                      _ChampionChipRowSection(
                        title: 'Mejores Combos (Sinergias)',
                        subtitle: 'Campeones aliados que potencian a ${c.name}',
                        accent: AppTheme.hextechEmerald,
                        champions: profile.bestCombos,
                        onTapChampion: onSelectChampion,
                      ),

                    const SizedBox(height: 14),

                    // Fuerte contra
                    if (profile.strongAgainst.isNotEmpty)
                      _ChampionChipRowSection(
                        title: 'Fuerte contra (Counters)',
                        subtitle: '${c.name} tiene ventaja contra estos rivales',
                        accent: AppTheme.hextechCyan,
                        champions: profile.strongAgainst,
                        onTapChampion: onSelectChampion,
                      ),

                    const SizedBox(height: 14),

                    // Débil contra
                    if (profile.weakAgainst.isNotEmpty)
                      _ChampionChipRowSection(
                        title: 'Débil contra (Cuidado con)',
                        subtitle: 'Evita elegirlo si el rival ya tiene alguno de estos',
                        accent: AppTheme.hextechCrimson,
                        champions: profile.weakAgainst,
                        onTapChampion: onSelectChampion,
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
            child: assetPath != null
                ? Image.asset(assetPath, fit: BoxFit.cover)
                : Icon(Icons.shield_outlined, color: accent, size: 18),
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
