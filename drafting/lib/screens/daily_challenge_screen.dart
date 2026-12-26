import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/api_client.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/notification_permission_dialog.dart';
import '../theme/app_theme.dart';

/// Pantalla MVP ultra-sencilla del Reto Diario:
/// 1 pregunta al día para todos -> el usuario toca su campeón -> ve los % de votación de la comunidad y su racha.
class DailyChallengeScreen extends StatefulWidget {
  const DailyChallengeScreen({super.key});

  @override
  State<DailyChallengeScreen> createState() => _DailyChallengeScreenState();
}

class _DailyChallengeScreenState extends State<DailyChallengeScreen> {
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  Map<String, dynamic>? _challenge;
  bool _hasVoted = false;
  String _selectedOption = '';
  String _correctOption = '';
  bool _isCorrect = false;
  String _explanation = '';
  List<Map<String, dynamic>> _results = [];
  int? _totalVotes;
  int _currentStreak = 0;
  int _bestStreak = 0;

  @override
  void initState() {
    super.initState();
    _loadChallenge();
  }

  Future<void> _loadChallenge() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiClient.get('/daily-challenge', authenticated: true);
      if (res.statusCode != 200) {
        throw ApiException(ApiClient.extractErrorMessage(res));
      }
      final data = ApiClient.decodeJsonMap(res);
      if (!mounted) return;
      _applyResponse(data);
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'No pudimos cargar el reto de hoy.';
        _loading = false;
      });
    }
  }

  void _applyResponse(Map<String, dynamic> data) {
    if (data['challenge'] is Map) {
      _challenge = Map<String, dynamic>.from(data['challenge'] as Map);
    }
    _hasVoted = data['has_voted'] == true;
    _currentStreak = (data['current_streak'] as num?)?.toInt() ?? _currentStreak;
    _bestStreak = (data['best_streak'] as num?)?.toInt() ?? _bestStreak;
    if (_hasVoted) {
      _selectedOption = (data['selected_option'] ?? '').toString();
      _correctOption = (data['correct_option'] ?? '').toString();
      _isCorrect = data['is_correct'] == true;
      _explanation = (data['explanation'] ?? '').toString();
      _totalVotes = (data['total_votes'] as num?)?.toInt();
      if (data['results'] is List) {
        _results = (data['results'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    }
  }

  Future<void> _vote(String optionName) async {
    if (_submitting || _hasVoted) return;
    HapticFeedback.selectionClick();
    setState(() => _submitting = true);
    try {
      final res = await ApiClient.post(
        '/daily-challenge/vote',
        authenticated: true,
        body: {'option': optionName},
      );
      if (res.statusCode != 200) {
        throw ApiException(ApiClient.extractErrorMessage(res));
      }
      final data = ApiClient.decodeJsonMap(res);
      if (!mounted) return;
      setState(() {
        _applyResponse(data);
        _submitting = false;
      });

      // Momento ideal para activar notificaciones del Reto Diario
      Future.delayed(const Duration(milliseconds: 900), () {
        if (mounted) {
          NotificationPermissionDialog.maybePrompt(context);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      AppSnackBar.showError(
        context,
        e is ApiException ? e.message : 'No se pudo enviar tu voto.',
      );
    }
  }

  int _percentFor(String name) {
    for (final r in _results) {
      if ((r['name'] ?? '').toString().toLowerCase() == name.toLowerCase()) {
        return (r['percent'] as num?)?.toInt() ?? 0;
      }
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.deepDarkBg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Reto Diario',
          style: AppTypography.display(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        actions: [
          if (!_loading)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppTheme.hextechGold.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppTheme.hextechGold.withValues(alpha: 0.55),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.local_fire_department_rounded,
                        color: AppTheme.hextechGold,
                        size: 16,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$_currentStreak días',
                        style: AppTypography.display(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.hextechGold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: AppTheme.screenBackgroundGradient,
        ),
        child: SafeArea(
          child: _loading
              ? const Center(
                  child: CircularProgressIndicator(color: AppTheme.hextechGold),
                )
              : (_error != null ? _buildError() : _buildBody()),
        ),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: AppTypography.body(fontSize: 14.5, color: Colors.white70),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadChallenge,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechGold,
                foregroundColor: AppTheme.deepDarkBg,
              ),
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    final c = _challenge!;
    final lane = (c['lane'] ?? 'Mid').toString();
    final question = (c['question'] ?? '').toString();
    final enemies = (c['enemy_team'] is List)
        ? (c['enemy_team'] as List).whereType<Map>().toList()
        : <Map>[];
    final options = (c['options'] is List)
        ? (c['options'] as List).whereType<Map>().toList()
        : <Map>[];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Carril + Enemigos
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.cardDark.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.hextechCyan.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'TU CARRIL: ${lane.toUpperCase()}',
                    style: AppTypography.display(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.hextechCyan,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Equipo enemigo:',
                  style: AppTypography.body(fontSize: 12.5, color: Colors.white60),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    for (final enemy in enemies) ...[
                      Expanded(
                        child: Column(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: SizedBox(
                                width: 58,
                                height: 58,
                                child: Image.asset(
                                  'assets/champions/${enemy['slug']}.webp',
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Container(
                                    color: Colors.white10,
                                    child: const Icon(Icons.shield_rounded, color: Colors.white54),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              (enemy['name'] ?? '').toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.body(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          Text(
            question,
            style: AppTypography.display(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 14),

          // 4 opciones simples (se transforman en barras de % al votar)
          for (final opt in options) ...[
            _buildOptionTile(
              name: (opt['name'] ?? '').toString(),
              slug: (opt['slug'] ?? '').toString(),
            ),
            const SizedBox(height: 10),
          ],

          if (_hasVoted) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: (_isCorrect ? AppTheme.hextechEmerald : AppTheme.hextechGold)
                    .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: (_isCorrect ? AppTheme.hextechEmerald : AppTheme.hextechGold)
                      .withValues(alpha: 0.55),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _isCorrect
                        ? '¡Acertaste! Mejor pick: $_correctOption'
                        : 'Mejor pick de hoy: $_correctOption',
                    style: AppTypography.display(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: _isCorrect ? AppTheme.hextechEmerald : AppTheme.hextechGold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _explanation,
                    style: AppTypography.body(
                      fontSize: 13.5,
                      color: Colors.white,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _totalVotes != null
                        ? '$_totalVotes jugadores votaron hoy · Mejor racha: $_bestStreak días'
                        : 'Vuelve mañana por un nuevo reto · Mejor racha: $_bestStreak días',
                    style: AppTypography.body(
                      fontSize: 12,
                      color: Colors.white60,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOptionTile({required String name, required String slug}) {
    final bool isSelected = _hasVoted && _selectedOption.toLowerCase() == name.toLowerCase();
    final bool isRight = _hasVoted && _correctOption.toLowerCase() == name.toLowerCase();
    final int pct = _hasVoted ? _percentFor(name) : 0;

    Color borderColor = Colors.white.withValues(alpha: 0.16);
    if (_hasVoted) {
      if (isRight) {
        borderColor = AppTheme.hextechEmerald;
      } else if (isSelected) {
        borderColor = AppTheme.hextechCrimson;
      }
    }

    return InkWell(
      onTap: (_hasVoted || _submitting) ? null : () => _vote(name),
      borderRadius: BorderRadius.circular(16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            color: AppTheme.cardDark.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor, width: isRight || isSelected ? 1.8 : 1.1),
          ),
          child: Stack(
            children: [
              if (_hasVoted)
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: (pct / 100.0).clamp(0.0, 1.0),
                    child: Container(
                      color: (isRight ? AppTheme.hextechEmerald : AppTheme.hextechCyan)
                          .withValues(alpha: 0.18),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Image.asset(
                          'assets/champions/$slug.webp',
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: Colors.white10,
                            child: const Icon(Icons.person_rounded, color: Colors.white54),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        name,
                        style: AppTypography.display(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (_hasVoted)
                      Text(
                        '$pct%',
                        style: AppTypography.display(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: isRight ? AppTheme.hextechEmerald : Colors.white,
                        ),
                      )
                    else
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: Colors.white54,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
