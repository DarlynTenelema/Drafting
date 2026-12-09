part of '../../screens/reels_screen.dart';

// Modal de Subida de Brief (con retos diarios, tráfico a redes y cámara/galería)
class _UploadReelBottomSheet extends StatefulWidget {
  final VoidCallback onSuccess;
  final BriefChallenge? initialChallenge;

  const _UploadReelBottomSheet({
    required this.onSuccess,
    this.initialChallenge,
  });

  @override
  State<_UploadReelBottomSheet> createState() => _UploadReelBottomSheetState();
}

class _UploadReelBottomSheetState extends State<_UploadReelBottomSheet> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _tagCtrl = TextEditingController();
  final TextEditingController _socialInputCtrl = TextEditingController();

  File? _videoFile;
  int _videoDurationSeconds = 0;
  int _videoWidth = 0;
  int _videoHeight = 0;
  bool _isUploading = false;
  String _uploadStageText = '';

  CreatorSocialProfile? _mySocial;
  bool _loadingSocial = true;
  String _selectedSocialPlatform = 'tiktok';

  static const int _minDurationSec = 5;
  static const int _maxDurationSec = 60;
  static const int _maxCompressedBytes = 20 * 1024 * 1024; // 20 MB máx. en 720p
  static const int _maxTags = 6;

  final List<String> _selectedTags = [];
  static const List<String> _suggestedTags = [
    'robodebaron',
    'remontada',
    'undiacomololero',
    'pentakill',
    'outplay',
    'combo',
    'ranked',
    'meme',
    'wildrift',
    'lolpc',
  ];

  String _tr(String key, [Map<String, String>? params]) => LanguageService.instance.tr(key, params);

  @override
  void initState() {
    super.initState();
    final challenge = widget.initialChallenge;
    if (challenge != null) {
      _titleCtrl.text = challenge.suggestedTitle;
      final cleanTag = challenge.hashtag.trim().toLowerCase().replaceAll('#', '');
      if (cleanTag.isNotEmpty) {
        _selectedTags.add(cleanTag);
      }
    }
    _loadCreatorSocial();
  }

  Future<void> _loadCreatorSocial() async {
    try {
      final data = await ReelsService.getMyUploadedReels();
      if (mounted) {
        setState(() {
          _mySocial = data['user'] as CreatorSocialProfile?;
          _loadingSocial = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingSocial = false);
      }
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _tagCtrl.dispose();
    _socialInputCtrl.dispose();
    super.dispose();
  }

  /// Detecta automáticamente el idioma del contenido según la región/país del dispositivo.
  String _detectLanguageByRegion() {
    final locale = PlatformDispatcher.instance.locale;
    final country = (locale.countryCode ?? '').toUpperCase();
    final lang = locale.languageCode.toLowerCase();

    const spanishCountries = {
      'ES', 'MX', 'CO', 'AR', 'CL', 'PE', 'EC', 'VE', 'UY', 'PY',
      'BO', 'CR', 'PA', 'DO', 'GT', 'HN', 'SV', 'NI', 'PR', 'CU',
    };
    const portugueseCountries = {'BR', 'PT', 'AO', 'MZ'};
    const englishCountries = {'US', 'GB', 'AU', 'NZ', 'IE'};
    const frenchCountries = {'FR', 'MC'};

    if (portugueseCountries.contains(country)) return 'pt';
    if (frenchCountries.contains(country)) return 'fr';
    if (spanishCountries.contains(country)) return 'es';
    if (englishCountries.contains(country)) return 'en';
    if (country == 'CA' || country == 'BE' || country == 'CH') {
      return lang == 'fr' ? 'fr' : 'en';
    }
    return LanguageService.normalizeCode(
      lang.isNotEmpty ? lang : LanguageService.instance.currentLanguage,
    );
  }

  String _normalizeSocialUrl(String platform, String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final cleanHandle = trimmed.replaceAll('@', '').replaceAll(' ', '');
    switch (platform) {
      case 'tiktok':
        return 'https://tiktok.com/@$cleanHandle';
      case 'twitch':
        return 'https://twitch.tv/$cleanHandle';
      case 'youtube':
        return 'https://youtube.com/@$cleanHandle';
      case 'kick':
        return 'https://kick.com/$cleanHandle';
      case 'instagram':
        return 'https://instagram.com/$cleanHandle';
      default:
        return 'https://$trimmed';
    }
  }

  void _addTag(String raw) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll('#', '')
        .replaceAll(RegExp(r'[^a-z0-9áéíóúñç_]'), '');
    if (cleaned.isEmpty) return;
    if (_selectedTags.contains(cleaned)) {
      _tagCtrl.clear();
      return;
    }
    if (_selectedTags.length >= _maxTags) {
      AppSnackBar.showInfo(context, _tr('breif_tags_max', {'max': '$_maxTags'}));
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _selectedTags.add(cleaned);
      _tagCtrl.clear();
    });
  }

  void _toggleSuggestedTag(String tag) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedTags.contains(tag)) {
        _selectedTags.remove(tag);
      } else if (_selectedTags.length < _maxTags) {
        _selectedTags.add(tag);
      } else {
        AppSnackBar.showInfo(context, _tr('breif_tags_max', {'max': '$_maxTags'}));
      }
    });
  }

  Future<void> _pickVideo(ImageSource source) async {
    final picker = ImagePicker();
    final picked = await picker.pickVideo(
      source: source,
      maxDuration: const Duration(seconds: _maxDurationSec),
    );
    if (picked == null) return;

    try {
      final info = await VideoCompress.getMediaInfo(picked.path);
      final durationSec = ((info.duration ?? 0) / 1000).round();

      if (durationSec < _minDurationSec || durationSec > _maxDurationSec) {
        if (mounted) {
          AppSnackBar.showError(
            context,
            'El video debe durar entre $_minDurationSec y $_maxDurationSec segundos (el tuyo dura ${durationSec}s).',
          );
        }
        return;
      }

      if (mounted) {
        final rawW = info.width ?? 0;
        final rawH = info.height ?? 0;
        final rot = (info.orientation ?? 0).abs() % 360;
        final isRotated90 = rot == 90 || rot == 270;
        setState(() {
          _videoFile = File(picked.path);
          _videoDurationSeconds = durationSec;
          _videoWidth = isRotated90 ? rawH : rawW;
          _videoHeight = isRotated90 ? rawW : rawH;
        });
      }
    } catch (_) {
      if (mounted) {
        AppSnackBar.showError(context, _tr('breif_upload_read_err'));
      }
    }
  }

  Future<void> _saveQuickSocialIfProvided() async {
    final rawSocial = _socialInputCtrl.text.trim();
    if (rawSocial.isEmpty) return;
    final normalized = _normalizeSocialUrl(_selectedSocialPlatform, rawSocial);
    if (normalized.isEmpty) return;

    try {
      final current = _mySocial ?? const CreatorSocialProfile();
      await ReelsService.updateCreatorProfile(
        bio: current.bio,
        twitchUrl: _selectedSocialPlatform == 'twitch' ? normalized : current.twitchUrl,
        tiktokUrl: _selectedSocialPlatform == 'tiktok' ? normalized : current.tiktokUrl,
        youtubeUrl: _selectedSocialPlatform == 'youtube' ? normalized : current.youtubeUrl,
        kickUrl: _selectedSocialPlatform == 'kick' ? normalized : current.kickUrl,
        instagramUrl: _selectedSocialPlatform == 'instagram' ? normalized : current.instagramUrl,
      );
    } catch (e) {
      debugPrint('⚠️ No se pudo guardar link social rápido: $e');
    }
  }

  Future<void> _publishReel() async {
    final title = _titleCtrl.text.trim();
    if (title.length < 3) {
      AppSnackBar.showError(context, _tr('breif_upload_title_err'));
      return;
    }
    if (_videoFile == null) {
      AppSnackBar.showError(context, _tr('breif_upload_video_err'));
      return;
    }
    if (_videoDurationSeconds < _minDurationSec || _videoDurationSeconds > _maxDurationSec) {
      AppSnackBar.showError(
        context,
        'El video debe durar entre $_minDurationSec y $_maxDurationSec segundos.',
      );
      return;
    }

    setState(() {
      _isUploading = true;
      _uploadStageText = _tr('breif_upload_stage_compress');
    });

    File? compressedFile;
    File? thumbFile;

    try {
      // 0. Si el usuario vinculó su red social aquí mismo, guardarla primero para activar el botón CTA
      await _saveQuickSocialIfProvided();

      // 1. Compresión obligatoria en el dispositivo a 720p H.264
      final compressedInfo = await VideoCompress.compressVideo(
        _videoFile!.path,
        quality: VideoQuality.Res1280x720Quality,
        deleteOrigin: false,
        includeAudio: true,
        frameRate: 30,
      );

      compressedFile = compressedInfo?.file ?? _videoFile!;
      final compressedBytes = await compressedFile.length();
      if (compressedBytes > _maxCompressedBytes) {
        throw ApiException(_tr('breif_upload_size_err'));
      }

      // 2. Generar thumbnail ligero automáticamente
      try {
        thumbFile = await VideoCompress.getFileThumbnail(
          compressedFile.path,
          quality: 70,
          position: 1,
        );
      } catch (_) {}

      if (mounted) {
        setState(() => _uploadStageText = _tr('breif_upload_stage_upload'));
      }

      // 3. Subida directa prefirmada a Cloudflare R2 / S3 (con fallback local)
      final uploadRes = await ReelsService.uploadMedia(
        videoFile: compressedFile,
        thumbnailFile: thumbFile,
        durationSeconds: _videoDurationSeconds,
      );
      final videoUrl = uploadRes['video_url']?.toString() ?? '';
      final videoKey = uploadRes['video_key']?.toString() ?? '';
      final thumbnailUrl = uploadRes['thumbnail_url']?.toString() ?? '';
      final fileSizeBytes = (uploadRes['file_size_bytes'] as num?)?.toInt() ?? compressedBytes;

      if (mounted) {
        setState(() => _uploadStageText = _tr('breif_upload_stage_publish'));
      }

      // 4. Registrar Brief en el backend (idioma detectado por región, orientación real y etiquetas SEO)
      final detectedLang = _detectLanguageByRegion();
      final tagsText = _selectedTags.map((t) => '#$t').join(' ');
      final compW = compressedInfo?.width ?? 0;
      final compH = compressedInfo?.height ?? 0;
      final compRot = (compressedInfo?.orientation ?? 0).abs() % 360;
      final compRotated90 = compRot == 90 || compRot == 270;
      final finalWidth = compW > 0 ? (compRotated90 ? compH : compW) : _videoWidth;
      final finalHeight = compH > 0 ? (compRotated90 ? compW : compH) : _videoHeight;
      final detectedOrientation =
          (finalWidth > 0 && finalHeight > 0 && finalWidth > finalHeight * 1.05)
              ? 'landscape'
              : 'portrait';
      final isLifestyle = widget.initialChallenge?.category == BriefChallengeCategory.lifestyle;

      await ReelsService.createReel({
        'title': title,
        'description': tagsText,
        'tags': _selectedTags,
        'video_url': videoUrl,
        'video_key': videoKey,
        'thumbnail_url': thumbnailUrl,
        'game_mode': 'wild_rift',
        'category': isLifestyle ? 'comunidad' : 'jugadas',
        'language': detectedLang,
        'champion_name': _selectedTags.isNotEmpty ? _selectedTags.first : '',
        'duration_seconds': _videoDurationSeconds,
        'file_size_bytes': fileSizeBytes,
        'width': finalWidth,
        'height': finalHeight,
        'orientation': detectedOrientation,
      });

      if (mounted) {
        Navigator.pop(context);
        AppSnackBar.showSuccess(context, _tr('breif_upload_success'));
        widget.onSuccess();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isUploading = false);
        AppSnackBar.showError(
          context,
          e is ApiException ? e.message : _tr('breif_upload_error'),
        );
      }
    } finally {
      try {
        await VideoCompress.deleteAllCache();
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final challenge = widget.initialChallenge;
    final hasSocialLinked = _mySocial?.hasAnySocialLink == true;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.88,
        padding: const EdgeInsets.all(20),
        decoration: const BoxDecoration(
          color: AppTheme.cardDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _tr('breif_upload_title'),
                  style: AppTypography.display(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white70),
                ),
              ],
            ),
            const SizedBox(height: 8),

            Expanded(
              child: ListView(
                children: [
                  // Banner psicológico de incentivos (Viralidad + Redes + $1.00 / 1,000 vistas)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          AppTheme.hextechCyan.withValues(alpha: 0.16),
                          AppTheme.hextechPurple.withValues(alpha: 0.18),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.hextechCyan.withValues(alpha: 0.45)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.trending_up_rounded, color: AppTheme.hextechCyan, size: 18),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Hazte viral y aumenta tus seguidores en redes',
                                style: AppTypography.display(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '• Mostramos un botón directo a tu TikTok, Twitch o YouTube en tu video.\n'
                          '• Gana \$1.00 USD por cada 1,000 visualizaciones verificadas en Brief.',
                          style: AppTypography.body(color: Colors.white70, fontSize: 11.5, height: 1.4),
                        ),
                      ],
                    ),
                  ),

                  // Tarjeta del Reto Activo si entró desde un reto o notificación
                  if (challenge != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.hextechGold.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.5)),
                      ),
                      child: Row(
                        children: [
                          Text(challenge.emoji, style: const TextStyle(fontSize: 22)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'RETO ACTIVO · #${challenge.hashtag}',
                                  style: AppTypography.display(
                                    color: AppTheme.hextechGold,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  challenge.title,
                                  style: AppTypography.display(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 12),

                  // Selector de video: Galería o Grabar con Cámara (5s - 60s)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: _videoFile != null ? AppTheme.hextechCyan : Colors.white24,
                        width: 1.5,
                      ),
                    ),
                    child: _videoFile == null
                        ? Column(
                            children: [
                              Text(
                                'Elige un clip o graba un momento ($_minDurationSec–$_maxDurationSec seg)',
                                style: AppTypography.display(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () => _pickVideo(ImageSource.gallery),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: AppTheme.hextechCyan,
                                        side: const BorderSide(color: AppTheme.hextechCyan),
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                      ),
                                      icon: const Icon(Icons.video_library_rounded, size: 19),
                                      label: const Text('Galería', style: TextStyle(fontWeight: FontWeight.bold)),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      onPressed: () => _pickVideo(ImageSource.camera),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.hextechCyan.withValues(alpha: 0.2),
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        side: BorderSide(color: AppTheme.hextechCyan.withValues(alpha: 0.65)),
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                      ),
                                      icon: const Icon(Icons.videocam_rounded, size: 19, color: AppTheme.hextechCyan),
                                      label: const Text('Grabar', style: TextStyle(fontWeight: FontWeight.bold)),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              const Icon(Icons.check_circle_rounded, color: AppTheme.hextechCyan, size: 34),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _tr('breif_upload_ready', {'sec': '$_videoDurationSeconds'}),
                                      style: AppTypography.display(
                                        color: Colors.white,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Listo para comprimir y publicar en 720p',
                                      style: AppTypography.body(color: Colors.white60, fontSize: 11.5),
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: () => _pickVideo(ImageSource.gallery),
                                child: const Text('Cambiar', style: TextStyle(color: AppTheme.hextechCyan)),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 14),

                  // Título
                  TextField(
                    controller: _titleCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: _tr('breif_upload_title_label'),
                      labelStyle: const TextStyle(color: Colors.white70),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Conector rápido de Red Social para tráfico directo
                  if (!_loadingSocial) ...[
                    if (hasSocialLinked)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechEmerald.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.hextechEmerald.withValues(alpha: 0.5)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.verified_rounded, color: AppTheme.hextechEmerald, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Botón a tu canal activo: quienes vean tu Brief podrán seguirte en tus redes.',
                                style: AppTypography.body(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Promociona tu canal en este video (opcional)',
                              style: AppTypography.display(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: const [
                                ('tiktok', 'TikTok'),
                                ('twitch', 'Twitch'),
                                ('youtube', 'YouTube'),
                                ('kick', 'Kick'),
                                ('instagram', 'Instagram'),
                              ].map((entry) {
                                final isSelected = _selectedSocialPlatform == entry.$1;
                                return ChoiceChip(
                                  label: Text(entry.$2, style: const TextStyle(fontSize: 11.5)),
                                  selected: isSelected,
                                  selectedColor: AppTheme.hextechCyan.withValues(alpha: 0.25),
                                  backgroundColor: Colors.white.withValues(alpha: 0.06),
                                  labelStyle: TextStyle(
                                    color: isSelected ? AppTheme.hextechCyan : Colors.white70,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  side: BorderSide(
                                    color: isSelected ? AppTheme.hextechCyan : Colors.white24,
                                  ),
                                  onSelected: (_) => setState(() => _selectedSocialPlatform = entry.$1),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _socialInputCtrl,
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                              decoration: InputDecoration(
                                hintText: 'Tu @usuario o link de $_selectedSocialPlatform',
                                hintStyle: const TextStyle(color: Colors.white38, fontSize: 12.5),
                                prefixIcon: const Icon(Icons.link_rounded, color: AppTheme.hextechCyan, size: 18),
                                isDense: true,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 14),
                  ],

                  // Sistema de Etiquetas (SEO y recomendaciones)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _tr('breif_tags_title'),
                        style: AppTypography.display(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${_selectedTags.length}/$_maxTags',
                        style: AppTypography.body(
                          color: Colors.white54,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _tr('breif_tags_subtitle'),
                    style: AppTypography.body(color: Colors.white54, fontSize: 11.5),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _tagCtrl,
                    style: const TextStyle(color: Colors.white),
                    textInputAction: TextInputAction.done,
                    onSubmitted: _addTag,
                    onChanged: (val) {
                      if (val.endsWith(' ') || val.endsWith(',')) {
                        _addTag(val);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: _tr('breif_tags_hint'),
                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                      prefixText: '# ',
                      prefixStyle: const TextStyle(
                        color: AppTheme.hextechCyan,
                        fontWeight: FontWeight.bold,
                      ),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () => _addTag(_tagCtrl.text),
                        icon: const Icon(Icons.add_circle_outline_rounded, color: AppTheme.hextechCyan),
                      ),
                    ),
                  ),
                  if (_selectedTags.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _selectedTags.map((tag) {
                        return Chip(
                          label: Text(
                            '#$tag',
                            style: AppTypography.body(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          backgroundColor: AppTheme.hextechCyan.withValues(alpha: 0.2),
                          side: BorderSide(color: AppTheme.hextechCyan.withValues(alpha: 0.7)),
                          deleteIcon: const Icon(Icons.close_rounded, size: 16, color: Colors.white70),
                          onDeleted: () {
                            HapticFeedback.selectionClick();
                            setState(() => _selectedTags.remove(tag));
                          },
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    _tr('breif_tags_suggested'),
                    style: AppTypography.body(color: Colors.white54, fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _suggestedTags.map((tag) {
                      final isSelected = _selectedTags.contains(tag);
                      return InkWell(
                        onTap: () => _toggleSuggestedTag(tag),
                        borderRadius: BorderRadius.circular(16),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTheme.hextechCyan.withValues(alpha: 0.25)
                                : Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isSelected ? AppTheme.hextechCyan : Colors.white24,
                            ),
                          ),
                          child: Text(
                            '#$tag',
                            style: AppTypography.body(
                              color: isSelected ? Colors.white : Colors.white70,
                              fontSize: 12,
                              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            // Botón Publicar
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _isUploading ? null : _publishReel,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.hextechCyan,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: _isUploading
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(color: Colors.black, strokeWidth: 2),
                          ),
                          const SizedBox(width: 12),
                          Text(_uploadStageText, style: const TextStyle(fontWeight: FontWeight.bold)),
                        ],
                      )
                    : Text(
                        _tr('breif_upload_btn'),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
