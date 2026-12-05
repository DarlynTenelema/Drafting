import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../data/wombo_champion_catalog.dart';
import '../models/wombo_models.dart';
import 'arena_loading_screen.dart';

/// Pantalla de Selección de Campeones estilo LoL / Wild Rift (52 campeones).
/// Al confirmar, se desmonta (`pushReplacement`) y cede el paso a `ArenaLoadingScreen`
/// para liberar memoria y cargar únicamente los campeones seleccionados.
class ChampionSelectScreen extends StatefulWidget {
  final String userName;
  final String? roomCode;

  const ChampionSelectScreen({
    super.key,
    required this.userName,
    this.roomCode,
  });

  @override
  State<ChampionSelectScreen> createState() => _ChampionSelectScreenState();
}

class _ChampionSelectScreenState extends State<ChampionSelectScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedRole = 'Todos';
  String _searchQuery = '';

  late final List<String> _selectedIds;
  late WomboChampionDef _inspectedChamp;

  bool get _isOnline => widget.roomCode != null && widget.roomCode!.trim().isNotEmpty;
  int get _maxPicks => _isOnline ? 1 : 5;

  @override
  void initState() {
    super.initState();
    _selectedIds = _isOnline
        ? ['malphite']
        : ['malphite', 'amumu', 'yasuo', 'orianna', 'missfortune'];
    _inspectedChamp = WomboChampionCatalog.byId(_selectedIds.first);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<WomboChampionDef> get _filteredChampions {
    final q = _searchQuery.trim().toLowerCase();
    return WomboChampionCatalog.champions.where((c) {
      final bool roleMatch = _selectedRole == 'Todos' || c.role == _selectedRole;
      final bool textMatch = q.isEmpty || c.name.toLowerCase().contains(q);
      return roleMatch && textMatch;
    }).toList();
  }

  void _onTapChampion(WomboChampionDef champ) {
    HapticFeedback.selectionClick();
    setState(() {
      _inspectedChamp = champ;
      if (_isOnline) {
        _selectedIds
          ..clear()
          ..add(champ.id);
        return;
      }

      if (_selectedIds.contains(champ.id)) {
        if (_selectedIds.length > 1) {
          _selectedIds.remove(champ.id);
        }
      } else if (_selectedIds.length < _maxPicks) {
        _selectedIds.add(champ.id);
      } else {
        // Reemplaza el último slot si ya hay 5 seleccionados
        _selectedIds[_selectedIds.length - 1] = champ.id;
      }
    });
  }

  void _applyPreset(List<String> ids) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedIds
        ..clear()
        ..addAll(ids.take(_maxPicks));
      _inspectedChamp = WomboChampionCatalog.byId(_selectedIds.first);
    });
  }

  void _confirmAndLoad() {
    HapticFeedback.mediumImpact();
    final List<WomboChampionDef> squad =
        _selectedIds.map(WomboChampionCatalog.byId).toList();

    // `pushReplacement` desmonta esta pantalla de 52 campeones antes de cargar la Arena
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => ArenaLoadingScreen(
          userName: widget.userName,
          selectedSquad: squad,
          roomCode: widget.roomCode,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredChampions;

    return Scaffold(
      backgroundColor: const Color(0xFF090D16),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _isOnline
                  ? 'SELECCIÓN • SALA ${widget.roomCode!.toUpperCase()}'
                  : 'SELECCIÓN DE CAMPEONES (52)',
              style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 15.5,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              _isOnline
                  ? 'Elige tu campeón para entrar con tus amigos'
                  : 'Escoge hasta 5 campeones para tu Wombo Combo',
              style: GoogleFonts.inter(color: Colors.white60, fontSize: 11),
            ),
          ],
        ),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF00E5FF).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF00E5FF)),
                ),
                child: Text(
                  '${_selectedIds.length}/$_maxPicks',
                  style: GoogleFonts.outfit(
                    color: const Color(0xFF00E5FF),
                    fontWeight: FontWeight.w900,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. SLOTS DEL EQUIPO ELEGIDO (ARRIBA)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            color: const Color(0xFF0F172A),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_maxPicks, (idx) {
                      final bool hasPick = idx < _selectedIds.length;
                      final WomboChampionDef? champ = hasPick
                          ? WomboChampionCatalog.byId(_selectedIds[idx])
                          : null;
                      return GestureDetector(
                        onTap: champ == null
                            ? null
                            : () => setState(() => _inspectedChamp = champ),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 5),
                          child: Column(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: const Color(0xFF1E293B),
                                  border: Border.all(
                                    color: champ != null
                                        ? champ.themeColor
                                        : Colors.white24,
                                    width: 2.2,
                                  ),
                                ),
                                child: champ != null
                                    ? ClipOval(
                                        child: Image.asset(
                                          champ.assetPath,
                                          cacheWidth: 96,
                                          cacheHeight: 96,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => Container(
                                            color: champ.themeColor,
                                          ),
                                        ),
                                      )
                                    : const Icon(
                                        Icons.add_rounded,
                                        color: Colors.white24,
                                      ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                champ?.name ?? 'Vacío',
                                style: GoogleFonts.outfit(
                                  color: champ != null
                                      ? Colors.white
                                      : Colors.white38,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                if (!_isOnline) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: WomboChampionCatalog.squadPresets.entries.map((e) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            onTap: () => _applyPreset(e.value),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: Colors.white12),
                              ),
                              child: Text(
                                e.key,
                                style: GoogleFonts.outfit(
                                  color: const Color(0xFFFACC15),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // 2. BUSCADOR + FILTROS POR ROL
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _searchQuery = v),
                  style: GoogleFonts.inter(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Buscar entre 52 campeones...',
                    hintStyle: GoogleFonts.inter(
                      color: Colors.white38,
                      fontSize: 13,
                    ),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: Colors.white54,
                      size: 19,
                    ),
                    filled: true,
                    fillColor: const Color(0xFF0F172A),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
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
                      borderSide: const BorderSide(color: Color(0xFF00E5FF)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: WomboChampionCatalog.roles.map((role) {
                      final bool active = _selectedRole == role;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(role),
                          selected: active,
                          onSelected: (_) => setState(() => _selectedRole = role),
                          selectedColor:
                              const Color(0xFF00E5FF).withValues(alpha: 0.22),
                          backgroundColor: const Color(0xFF0F172A),
                          side: BorderSide(
                            color: active
                                ? const Color(0xFF00E5FF)
                                : Colors.white12,
                          ),
                          labelStyle: GoogleFonts.outfit(
                            color: active ? Colors.white : Colors.white60,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),

          // 3. GRID LIVIANO DE 52 CAMPEONES
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 0.72,
              ),
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final champ = filtered[index];
                final bool selected = _selectedIds.contains(champ.id);
                return GestureDetector(
                  onTap: () => _onTapChampion(champ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: selected
                          ? champ.themeColor.withValues(alpha: 0.20)
                          : const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected ? champ.themeColor : Colors.white12,
                        width: selected ? 2.0 : 1.0,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ClipOval(
                          child: Image.asset(
                            champ.assetPath,
                            width: 42,
                            height: 42,
                            cacheWidth: 96,
                            cacheHeight: 96,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              width: 42,
                              height: 42,
                              color: champ.themeColor,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          champ.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight:
                                selected ? FontWeight.w900 : FontWeight.w700,
                          ),
                        ),
                        Text(
                          champ.role,
                          style: GoogleFonts.outfit(
                            color: Colors.white54,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // 4. INSPECTOR DE KIT (PASIVA + Q, W, E, R) + BOTÓN CONFIRMAR
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
            decoration: const BoxDecoration(
              color: Color(0xFF0F172A),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        '${_inspectedChamp.name} (${_inspectedChamp.role})',
                        style: GoogleFonts.outfit(
                          color: _inspectedChamp.themeColor,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'P: ${_inspectedChamp.passive.name} — ${_inspectedChamp.passive.shortDesc}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: _inspectedChamp.abilities.map((ab) {
                      return Expanded(
                        child: Container(
                          margin: const EdgeInsets.only(right: 5),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF090D16),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: ab.primaryColor.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${ab.keyLabel} • ${ab.damage.round()}',
                                style: GoogleFonts.outfit(
                                  color: ab.primaryColor,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                ab.ccType.isHardCc
                                    ? '${ab.ccDuration}s CC'
                                    : ab.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  color: Colors.white60,
                                  fontSize: 9,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _confirmAndLoad,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFC89B3C),
                        foregroundColor: const Color(0xFF090D16),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.bolt_rounded, size: 20),
                      label: Text(
                        _isOnline
                            ? 'Confirmar Campeón y Entrar a la Sala'
                            : 'Confirmar Equipo (${_selectedIds.length}) y Cargar Arena',
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.w900,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
