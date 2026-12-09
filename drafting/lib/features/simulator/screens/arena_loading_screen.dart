import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../theme/app_theme.dart';

import '../models/wombo_models.dart';
import 'wombo_arena_screen.dart';

/// Pantalla de carga estilo LoL que:
/// 1. Libera el caché de imágenes del selector de 52 campeones.
/// 2. Precarga en memoria (`ui.Image`) ÚNICAMENTE los campeones seleccionados (máx 5).
/// 3. Lanza la Arena del Maniquí con `pushReplacement` para máxima fluidez (60 FPS).
class ArenaLoadingScreen extends StatefulWidget {
  final String userName;
  final List<WomboChampionDef> selectedSquad;
  final String? roomCode;

  const ArenaLoadingScreen({
    super.key,
    required this.userName,
    required this.selectedSquad,
    this.roomCode,
  });

  @override
  State<ArenaLoadingScreen> createState() => _ArenaLoadingScreenState();
}

class _ArenaLoadingScreenState extends State<ArenaLoadingScreen> {
  double _progress = 0.0;
  String _statusText = 'Liberando memoria del selector...';
  final Set<String> _loadedIds = {};

  @override
  void initState() {
    super.initState();
    _prepareAndLaunchArena();
  }

  Future<void> _prepareAndLaunchArena() async {
    // 1. Esperar 1 frame para que ChampionSelectScreen termine de desmontarse
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!mounted) return;

    // 2. Limpiar el caché de miniaturas de los 52 campeones para dejar RAM libre
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    setState(() {
      _progress = 0.22;
      _statusText = 'Cargando los ${widget.selectedSquad.length} campeones elegidos...';
    });

    // 3. Decodificar ÚNICAMENTE los campeones seleccionados en ui.Image (112x112)
    final Map<String, ui.Image> preloaded = {};
    final int total = widget.selectedSquad.length;

    for (int i = 0; i < total; i++) {
      final champ = widget.selectedSquad[i];
      if (!preloaded.containsKey(champ.id)) {
        try {
          final ByteData data = await rootBundle.load(champ.assetPath);
          final ui.Codec codec = await ui.instantiateImageCodec(
            data.buffer.asUint8List(),
            targetWidth: 112,
            targetHeight: 112,
          );
          final ui.FrameInfo frame = await codec.getNextFrame();
          preloaded[champ.id] = frame.image;
        } catch (e) {
          debugPrint('No se pudo precargar ${champ.assetPath}: $e');
        }
      }

      if (!mounted) {
        for (final img in preloaded.values) {
          img.dispose();
        }
        return;
      }

      setState(() {
        _loadedIds.add(champ.id);
        _progress = 0.22 + ((i + 1) / total) * 0.68;
        _statusText = 'Preparando ${champ.name} (Q, W, E, R + Pasiva)...';
      });
      await Future<void>.delayed(const Duration(milliseconds: 85));
    }

    if (!mounted) return;
    setState(() {
      _progress = 1.0;
      _statusText = 'Generando Arena del Maniquí...';
    });
    await Future<void>.delayed(const Duration(milliseconds: 180));
    if (!mounted) return;

    // 4. Reemplazar la pantalla de carga por la Arena con las texturas ya listas
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => WomboArenaScreen(
          userName: widget.userName,
          initialSquad: widget.selectedSquad,
          roomCode: widget.roomCode,
          preloadedImages: preloaded,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF070B14),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.memory_rounded,
                color: AppColors.hextechCyan,
                size: 36,
              ),
              const SizedBox(height: 10),
              Text(
                widget.roomCode != null
                    ? 'CARGANDO SALA ${widget.roomCode!.toUpperCase()}'
                    : 'PREPARANDO ARENA DEL MANIQUÍ',
                textAlign: TextAlign.center,
                style: AppTypography.display(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Optimizando memoria: solo tus campeones + sus 4 habilidades, pasivas y el maniquí.',
                textAlign: TextAlign.center,
                style: AppTypography.body(
                  color: Colors.white60,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 28),

              // Tarjetas estilo pantalla de carga de LoL
              Wrap(
                spacing: 10,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: widget.selectedSquad.map((champ) {
                  final bool ready = _loadedIds.contains(champ.id);
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: 96,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: ready ? champ.themeColor : Colors.white12,
                        width: ready ? 1.8 : 1.0,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipOval(
                          child: Image.asset(
                            champ.assetPath,
                            width: 50,
                            height: 50,
                            cacheWidth: 96,
                            cacheHeight: 96,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              width: 50,
                              height: 50,
                              color: champ.themeColor,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          champ.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.display(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          ready ? 'LISTO' : '...',
                          style: AppTypography.display(
                            color: ready
                                ? AppColors.hextechEmerald
                                : Colors.white38,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),

              const SizedBox(height: 30),

              // Barra de progreso real
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: LinearProgressIndicator(
                  value: _progress,
                  minHeight: 10,
                  backgroundColor: AppColors.surface,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    AppColors.hextechCyan,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '$_statusText (${(_progress * 100).round()}%)',
                style: AppTypography.display(
                  color: AppColors.hextechCyan,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
