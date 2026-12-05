import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../screens/dodge_simulator_screen.dart';
import '../multiplayer/wombo_room_client.dart';
import 'champion_select_screen.dart';

/// Pantalla de preselección de modo (Hub en vertical, ultraliviano, sin motor ni catálogo en RAM).
/// Permite elegir entre:
/// 1. Simulador de Esquivos (Solo) - conserva intacto el modo original.
/// 2. Arena de Wombo Combos (52 Campeones • Q/W/E/R + Pasiva + Maniquí) - Local o Sala Online de 5 amigos.
class SimulatorHubScreen extends StatefulWidget {
  final String userName;
  final String? userPhotoUrl;

  const SimulatorHubScreen({
    super.key,
    required this.userName,
    this.userPhotoUrl,
  });

  @override
  State<SimulatorHubScreen> createState() => _SimulatorHubScreenState();
}

class _SimulatorHubScreenState extends State<SimulatorHubScreen> {
  final TextEditingController _roomCodeController = TextEditingController();
  bool _creatingRoom = false;

  @override
  void dispose() {
    _roomCodeController.dispose();
    super.dispose();
  }

  void _openDodgeSimulator() {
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
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChampionSelectScreen(
          userName: widget.userName,
          roomCode: roomCode,
        ),
      ),
    );
  }

  Future<void> _createOnlineRoom() async {
    if (_creatingRoom) return;
    setState(() => _creatingRoom = true);
    try {
      final String code = await WomboRoomClient.createRoom();
      if (!mounted) return;
      _openChampionSelect(roomCode: code);
    } catch (e) {
      if (!mounted) return;
      final cleanMsg = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo crear la sala online: $cleanMsg'),
          backgroundColor: const Color(0xFFEF4444),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _creatingRoom = false);
      }
    }
  }

  void _joinOnlineRoom() {
    final String code = _roomCodeController.text.trim().toUpperCase();
    if (code.length < 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ingresa un código de sala válido (mínimo 4 caracteres).'),
          backgroundColor: Color(0xFFF59E0B),
        ),
      );
      return;
    }
    _openChampionSelect(roomCode: code);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF090D16),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00E5FF).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFF00E5FF).withValues(alpha: 0.4),
                      ),
                    ),
                    child: const Icon(
                      Icons.sports_esports_rounded,
                      color: Color(0xFF00E5FF),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'CENTRO DE ENTRENAMIENTO',
                          style: GoogleFonts.outfit(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.4,
                          ),
                        ),
                        Text(
                          'Elige el modo de simulación que deseas practicar',
                          style: GoogleFonts.inter(
                            color: Colors.white60,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              // MODO 1: SIMULADOR DE ESQUIVOS (ORIGINAL INTACTO)
              _buildModeCard(
                badge: 'MODO CLÁSICO • SOLO',
                badgeColor: const Color(0xFF00E5FF),
                title: 'Simulador de Esquivos',
                description:
                    'Entrena tus reflejos esquivando skillshots de Lux, Ezreal, Malphite, Cho\'Gath y Ziggs con Flash y Sprint.',
                icon: Icons.shield_rounded,
                buttonLabel: 'Jugar Esquivos',
                buttonColor: const Color(0xFF00E5FF),
                onPressed: _openDodgeSimulator,
              ),

              const SizedBox(height: 16),

              // MODO 2: ARENA DE WOMBO COMBOS (52 CAMPEONES • Q/W/E/R + PASIVA + MANIQUÍ)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFFC89B3C).withValues(alpha: 0.55),
                    width: 1.4,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFC89B3C).withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFC89B3C)),
                      ),
                      child: Text(
                        '52 CAMPEONES • Q/W/E/R + PASIVA + MANIQUÍ',
                        style: GoogleFonts.outfit(
                          color: const Color(0xFFFACC15),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Arena de Wombo Combos',
                      style: GoogleFonts.outfit(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Primero eliges tus 5 campeones estilo LoL; el sistema libera memoria, carga solo esos 5 kits completos y abre la Arena del Maniquí con métricas reales de CC y daño.',
                      style: GoogleFonts.inter(
                        color: Colors.white70,
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 14),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () => _openChampionSelect(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFC89B3C),
                          foregroundColor: const Color(0xFF090D16),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.grid_view_rounded, size: 19),
                        label: Text(
                          'Elegir 5 Campeones (Práctica Local)',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.w900,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // SALA ONLINE GRATUITA (HASTA 5 AMIGOS)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF090D16).withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: const Color(0xFF00E5FF).withValues(alpha: 0.28),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.groups_rounded,
                                color: Color(0xFF00E5FF),
                                size: 17,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'SALA ONLINE GRATUITA (HASTA 5 AMIGOS)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.outfit(
                                    color: const Color(0xFF00E5FF),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _creatingRoom ? null : _createOnlineRoom,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF00E5FF),
                                side: const BorderSide(color: Color(0xFF00E5FF)),
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: _creatingRoom
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFF00E5FF),
                                      ),
                                    )
                                  : const Icon(
                                      Icons.add_circle_outline_rounded,
                                      size: 18,
                                    ),
                              label: Text(
                                _creatingRoom
                                    ? 'Creando sala...'
                                    : 'Crear Sala y Elegir Campeón',
                                style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _roomCodeController,
                                  textCapitalization: TextCapitalization.characters,
                                  maxLength: 8,
                                  style: GoogleFonts.outfit(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    letterSpacing: 1.4,
                                  ),
                                  decoration: InputDecoration(
                                    counterText: '',
                                    hintText: 'Código de sala (ej. WR4829)',
                                    hintStyle: GoogleFonts.inter(
                                      color: Colors.white38,
                                      fontSize: 12,
                                    ),
                                    filled: true,
                                    fillColor: const Color(0xFF0F172A),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(
                                        color: Colors.white12,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(
                                        color: Colors.white12,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(
                                        color: Color(0xFF00E5FF),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: _joinOnlineRoom,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF10B981),
                                  foregroundColor: const Color(0xFF090D16),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: Text(
                                  'Unirse',
                                  style: GoogleFonts.outfit(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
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

  Widget _buildModeCard({
    required String badge,
    required Color badgeColor,
    required String title,
    required String description,
    required IconData icon,
    required String buttonLabel,
    required Color buttonColor,
    required VoidCallback onPressed,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: badgeColor, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  badge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.outfit(
                    color: badgeColor,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            title,
            style: GoogleFonts.outfit(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            description,
            style: GoogleFonts.inter(
              color: Colors.white70,
              fontSize: 12.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: buttonColor,
                foregroundColor: const Color(0xFF090D16),
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 20),
              label: Text(
                buttonLabel,
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
