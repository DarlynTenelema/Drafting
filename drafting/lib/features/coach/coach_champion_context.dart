/// Contexto completo de un campeón enviado desde el Libro de conocimientos
/// hacia Chat Coach (Aureon) para abrir una conversación dedicada.
class CoachChampionContext {
  final String championName;
  final String role;
  final String roleDisplay;
  final String buildLabel;
  final String damageType;
  final List<int> powerCurve;
  final List<String> strengths;
  final String runes;
  final List<String> items;
  final String antiHealItem;
  final String antiShieldItem;
  final List<String> bestCombos;
  final List<String> strongAgainst;
  final List<String> weakAgainst;
  final String? v4ThreatLabel;
  final String? v4Boots;
  final List<String> v4Spells;
  final List<String> v4Items;
  final List<String> v4RuneSwaps;

  const CoachChampionContext({
    required this.championName,
    required this.role,
    required this.roleDisplay,
    required this.buildLabel,
    required this.damageType,
    required this.powerCurve,
    required this.strengths,
    required this.runes,
    required this.items,
    required this.antiHealItem,
    required this.antiShieldItem,
    required this.bestCombos,
    required this.strongAgainst,
    required this.weakAgainst,
    this.v4ThreatLabel,
    this.v4Boots,
    this.v4Spells = const [],
    this.v4Items = const [],
    this.v4RuneSwaps = const [],
  });

  String get conversationTitle => '$championName · $roleDisplay';

  static String _stageLabel(int level) {
    switch (level) {
      case 3:
        return 'Fuerte';
      case 2:
        return 'Medio';
      default:
        return 'Débil';
    }
  }

  /// Resumen compacto (< 1000 chars) para inyectar en el SystemInstruction de Aureon.
  String toPromptContext() {
    final stages = powerCurve.length == 3 ? powerCurve : const [2, 2, 2];
    final buf = StringBuffer()
      ..writeln('CAMPEÓN DEL LIBRO DE CONOCIMIENTOS: $championName ($roleDisplay · Build: $buildLabel)')
      ..writeln('Daño: $damageType | Etapas: Temprano ${_stageLabel(stages[0])}, Medio ${_stageLabel(stages[1])}, Tardío ${_stageLabel(stages[2])}')
      ..writeln('Runas: $runes')
      ..writeln('Objetos Core: ${items.join(' -> ')}')
      ..writeln('Situacionales: Cortacuras=$antiHealItem | Antiescudos=$antiShieldItem');

    if (strengths.isNotEmpty) {
      buf.writeln('Fortalezas: ${strengths.take(3).join(', ')}');
    }
    if (bestCombos.isNotEmpty) {
      buf.writeln('Mejores combos aliados: ${bestCombos.take(4).join(', ')}');
    }
    if (strongAgainst.isNotEmpty) {
      buf.writeln('Fuerte contra ($roleDisplay): ${strongAgainst.take(4).join(', ')}');
    }
    if (weakAgainst.isNotEmpty) {
      buf.writeln('Débil contra ($roleDisplay): ${weakAgainst.take(4).join(', ')}');
    }
    if (v4Items.isNotEmpty || (v4Boots != null && v4Boots!.isNotEmpty) || v4Spells.isNotEmpty) {
      final threat = (v4ThreatLabel != null && v4ThreatLabel!.isNotEmpty) ? ' ($v4ThreatLabel)' : '';
      final parts = <String>[
        if (v4Items.isNotEmpty) 'Items: ${v4Items.join(' -> ')}',
        if (v4Boots != null && v4Boots!.isNotEmpty) 'Bota Nv.3: $v4Boots',
        if (v4Spells.isNotEmpty) 'Hechizos: ${v4Spells.join('/')}',
        if (v4RuneSwaps.isNotEmpty) 'Swaps runas: ${v4RuneSwaps.join(', ')}',
      ];
      buf.writeln('Adaptación V4$threat: ${parts.join(' | ')}');
    }
    return buf.toString().trim();
  }

  Map<String, dynamic> toJson() => {
        'championName': championName,
        'role': role,
        'roleDisplay': roleDisplay,
        'buildLabel': buildLabel,
        'damageType': damageType,
        'powerCurve': powerCurve,
        'strengths': strengths,
        'runes': runes,
        'items': items,
        'antiHealItem': antiHealItem,
        'antiShieldItem': antiShieldItem,
        'bestCombos': bestCombos,
        'strongAgainst': strongAgainst,
        'weakAgainst': weakAgainst,
        if (v4ThreatLabel != null) 'v4ThreatLabel': v4ThreatLabel,
        if (v4Boots != null) 'v4Boots': v4Boots,
        if (v4Spells.isNotEmpty) 'v4Spells': v4Spells,
        if (v4Items.isNotEmpty) 'v4Items': v4Items,
        if (v4RuneSwaps.isNotEmpty) 'v4RuneSwaps': v4RuneSwaps,
      };

  factory CoachChampionContext.fromJson(Map<String, dynamic> j) {
    List<String> strList(dynamic v) =>
        v is List ? v.map((e) => e.toString()).toList() : const <String>[];
    final rawCurve = j['powerCurve'];
    final curve = rawCurve is List
        ? rawCurve.map((e) => (e as num?)?.toInt() ?? 2).toList()
        : const <int>[2, 2, 2];
    return CoachChampionContext(
      championName: j['championName']?.toString() ?? '',
      role: j['role']?.toString() ?? 'Mid',
      roleDisplay: j['roleDisplay']?.toString() ?? 'Mid',
      buildLabel: j['buildLabel']?.toString() ?? 'Estándar',
      damageType: j['damageType']?.toString() ?? '',
      powerCurve: curve.length == 3 ? curve : const [2, 2, 2],
      strengths: strList(j['strengths']),
      runes: j['runes']?.toString() ?? '',
      items: strList(j['items']),
      antiHealItem: j['antiHealItem']?.toString() ?? '',
      antiShieldItem: j['antiShieldItem']?.toString() ?? '',
      bestCombos: strList(j['bestCombos']),
      strongAgainst: strList(j['strongAgainst']),
      weakAgainst: strList(j['weakAgainst']),
      v4ThreatLabel: j['v4ThreatLabel']?.toString(),
      v4Boots: j['v4Boots']?.toString(),
      v4Spells: strList(j['v4Spells']),
      v4Items: strList(j['v4Items']),
      v4RuneSwaps: strList(j['v4RuneSwaps']),
    );
  }
}
