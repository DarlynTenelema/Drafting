import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../core/config/app_config.dart';
import '../core/services/api_client.dart';
import '../shared/utils/app_snackbar.dart';
import '../theme/app_theme.dart';

/// Pantalla sencilla para que cualquier usuario envíe capturas cuando el sistema
/// se equivocó o mostró algo inesperado, y buzón integrado para el administrador.
class BugReportScreen extends StatefulWidget {
  final String? userEmail;

  const BugReportScreen({
    super.key,
    this.userEmail,
  });

  @override
  State<BugReportScreen> createState() => _BugReportScreenState();
}

class _BugReportScreenState extends State<BugReportScreen> {
  static const int _maxImages = 3;
  static const List<String> _phaseOptions = [
    'Selección / Tier List',
    'Runas y Core',
    'Estrategia',
    'Situacionales',
    'Pantalla de carga 5v5',
    'Otro',
  ];

  final ImagePicker _picker = ImagePicker();
  final TextEditingController _descriptionController = TextEditingController();
  final List<File> _selectedImages = [];

  String _selectedPhase = _phaseOptions.first;
  bool _isSubmitting = false;
  bool _submittedSuccessfully = false;

  bool get _isAdmin => AppConfig.isAuthorizedAdmin(widget.userEmail);

  @override
  void dispose() {
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickImages() async {
    final remaining = _maxImages - _selectedImages.length;
    if (remaining <= 0) {
      AppSnackBar.showInfo(context, 'Puedes adjuntar un máximo de $_maxImages capturas.');
      return;
    }

    HapticFeedback.selectionClick();
    try {
      if (remaining == 1) {
        final picked = await _picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: 1280,
          imageQuality: 72,
        );
        if (picked != null && mounted) {
          setState(() {
            _selectedImages.add(File(picked.path));
            _submittedSuccessfully = false;
          });
        }
        return;
      }

      final pickedList = await _picker.pickMultiImage(
        maxWidth: 1280,
        imageQuality: 72,
      );
      if (pickedList.isEmpty || !mounted) return;

      setState(() {
        for (final xFile in pickedList.take(remaining)) {
          _selectedImages.add(File(xFile.path));
        }
        _submittedSuccessfully = false;
      });
    } catch (_) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          'No se pudo abrir la galería. Verifica el permiso de fotos.',
        );
      }
    }
  }

  void _removeImageAt(int index) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedImages.removeAt(index);
    });
  }

  Future<void> _submitReport() async {
    if (_selectedImages.isEmpty) {
      AppSnackBar.showInfo(context, 'Adjunta al menos una captura antes de enviar.');
      return;
    }
    if (_isSubmitting) return;

    HapticFeedback.lightImpact();
    setState(() => _isSubmitting = true);

    try {
      final base64Images = <String>[];
      for (final file in _selectedImages) {
        final bytes = await file.readAsBytes();
        base64Images.add(base64Encode(bytes));
      }

      final response = await ApiClient.post(
        '/api/v1/reports/bug',
        authenticated: true,
        body: {
          'phase': _selectedPhase,
          'description': _descriptionController.text.trim(),
          'images': base64Images,
          'app_version': '1.0.11+54',
        },
      );

      if (!mounted) return;

      if (response.statusCode == 200 || response.statusCode == 201) {
        setState(() {
          _selectedImages.clear();
          _descriptionController.clear();
          _submittedSuccessfully = true;
        });
        AppSnackBar.showSuccess(
          context,
          '¡Capturas enviadas! Gracias por ayudarnos a mejorar Drafting.',
        );
      } else {
        final errMsg = ApiClient.extractErrorMessage(
          response,
          fallback: 'No se pudo enviar el reporte. Intenta de nuevo.',
        );
        AppSnackBar.showError(context, errMsg);
      }
    } on ApiException catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, e.message);
      }
    } catch (_) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          'Error de conexión al enviar tus capturas. Intenta de nuevo.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  void _openAdminInbox() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const _AdminBugReportsInboxScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.deepDarkBg,
      appBar: AppBar(
        backgroundColor: AppTheme.background,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reportar fallo del sistema',
              style: AppTypography.display(
                fontSize: 17.5,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            Text(
              'Envía tus capturas para corregirlo',
              style: AppTypography.body(
                fontSize: 11,
                color: Colors.white60,
              ),
            ),
          ],
        ),
        actions: [
          if (_isAdmin)
            IconButton(
              tooltip: 'Ver reportes recibidos',
              onPressed: _openAdminInbox,
              icon: const Icon(
                Icons.inbox_rounded,
                color: AppTheme.hextechGold,
              ),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildInfoBanner(),
            const SizedBox(height: 16),
            if (_submittedSuccessfully) ...[
              _buildSuccessCard(),
              const SizedBox(height: 16),
            ],
            _buildPhotoPickerSection(),
            const SizedBox(height: 18),
            _buildPhaseSelector(),
            const SizedBox(height: 18),
            _buildDescriptionInput(),
            const SizedBox(height: 22),
            _buildSubmitButton(),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoBanner() {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppTheme.hextechGold.withValues(alpha: 0.14),
            AppTheme.cardDark,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppTheme.hextechGold.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              Icons.bug_report_rounded,
              color: AppColors.hextechYellowLight,
              size: 22,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              'Si el sistema detectó mal un campeón, no cuadró la Tier List, o ocurrió algo inesperado, sube hasta 3 capturas. Nos ayuda muchísimo a pulir la app.',
              style: AppTypography.body(
                fontSize: 12.4,
                color: Colors.white.withValues(alpha: 0.86),
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.hextechEmerald.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppTheme.hextechEmerald.withValues(alpha: 0.55),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle_rounded,
            color: AppTheme.hextechEmerald,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '¡Reporte recibido! Ya tenemos tus capturas para revisarlo. Puedes enviar otro si lo necesitas.',
              style: AppTypography.body(
                fontSize: 12.3,
                color: Colors.white,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPhotoPickerSection() {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.photo_library_rounded,
                color: AppTheme.hextechCyan,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                'Tus capturas (${_selectedImages.length}/$_maxImages)',
                style: AppTypography.display(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Sube la captura del momento donde algo no cuadró.',
            style: AppTypography.body(
              fontSize: 12,
              color: Colors.white60,
            ),
          ),
          const SizedBox(height: 14),
          if (_selectedImages.isEmpty)
            InkWell(
              onTap: _isSubmitting ? null : _pickImages,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                height: 132,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: AppTheme.hextechCyan.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppTheme.hextechCyan.withValues(alpha: 0.45),
                    width: 1.2,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.add_photo_alternate_rounded,
                      color: AppTheme.hextechCyan,
                      size: 36,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Toca aquí para elegir capturas',
                      style: AppTypography.display(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Hasta 3 imágenes de tu galería',
                      style: AppTypography.body(
                        fontSize: 11.5,
                        color: Colors.white60,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _selectedImages.length < _maxImages
                  ? _selectedImages.length + 1
                  : _selectedImages.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1,
              ),
              itemBuilder: (context, index) {
                if (index == _selectedImages.length) {
                  return InkWell(
                    onTap: _isSubmitting ? null : _pickImages,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTheme.hextechCyan.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.hextechCyan.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.add_rounded,
                            color: AppTheme.hextechCyan,
                            size: 28,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Agregar',
                            style: AppTypography.display(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.hextechCyan,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final file = _selectedImages[index];
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(file, fit: BoxFit.cover),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: InkWell(
                        onTap: _isSubmitting ? null : () => _removeImageAt(index),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.75),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white24),
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            color: Colors.white,
                            size: 14,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildPhaseSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '¿En qué fase pasó?',
          style: AppTypography.display(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _phaseOptions.map((phase) {
            final selected = _selectedPhase == phase;
            return ChoiceChip(
              label: Text(
                phase,
                style: AppTypography.display(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? AppTheme.deepDarkBg : Colors.white70,
                ),
              ),
              selected: selected,
              selectedColor: AppTheme.hextechCyan,
              backgroundColor: AppTheme.cardDark,
              side: BorderSide(
                color: selected
                    ? AppTheme.hextechCyan
                    : Colors.white.withValues(alpha: 0.16),
              ),
              onSelected: _isSubmitting
                  ? null
                  : (_) {
                      HapticFeedback.selectionClick();
                      setState(() => _selectedPhase = phase);
                    },
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildDescriptionInput() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '¿Qué salió mal? (opcional)',
          style: AppTypography.display(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _descriptionController,
          enabled: !_isSubmitting,
          maxLines: 3,
          maxLength: 500,
          style: AppTypography.body(fontSize: 13, color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Ej: Detectó Sett en vez de Darius, o no me mostró la Tier List...',
            hintStyle: AppTypography.body(fontSize: 12.5, color: Colors.white38),
            filled: true,
            fillColor: AppTheme.cardDark,
            counterStyle: AppTypography.body(fontSize: 11, color: Colors.white38),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: AppTheme.hextechCyan, width: 1.3),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSubmitButton() {
    final bool canSubmit = _selectedImages.isNotEmpty && !_isSubmitting;
    return ElevatedButton.icon(
      onPressed: canSubmit ? _submitReport : null,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppTheme.hextechCyan,
        disabledBackgroundColor: Colors.white12,
        foregroundColor: AppTheme.deepDarkBg,
        padding: const EdgeInsets.symmetric(vertical: 15),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
        ),
      ),
      icon: _isSubmitting
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: AppTheme.deepDarkBg,
              ),
            )
          : const Icon(Icons.send_rounded, size: 19),
      label: Text(
        _isSubmitting ? 'Enviando capturas...' : 'Enviar capturas',
        style: AppTypography.display(
          fontSize: 14.5,
          fontWeight: FontWeight.w900,
          color: canSubmit ? AppTheme.deepDarkBg : Colors.white38,
        ),
      ),
    );
  }
}

/// Buzón privado para el desarrollador (`AuthorizedAdminEmail`) donde puede revisar
/// todas las capturas enviadas por los usuarios, ampliarlas y cambiar su estado.
class _AdminBugReportsInboxScreen extends StatefulWidget {
  const _AdminBugReportsInboxScreen();

  @override
  State<_AdminBugReportsInboxScreen> createState() =>
      _AdminBugReportsInboxScreenState();
}

class _AdminBugReportsInboxScreenState
    extends State<_AdminBugReportsInboxScreen> {
  List<Map<String, dynamic>> _reports = [];
  bool _loading = true;
  String _statusFilter = 'all';

  @override
  void initState() {
    super.initState();
    _loadReports();
  }

  Future<void> _loadReports() async {
    setState(() => _loading = true);
    try {
      final path = _statusFilter == 'all'
          ? '/api/v1/reports/admin'
          : '/api/v1/reports/admin?status=$_statusFilter';
      final res = await ApiClient.get(path, authenticated: true);
      if (!mounted) return;
      if (res.statusCode == 200) {
        final decoded = ApiClient.decodeJsonMap(res);
        final list = (decoded['reports'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        setState(() => _reports = list);
      } else {
        AppSnackBar.showError(
          context,
          ApiClient.extractErrorMessage(res, fallback: 'No se pudieron cargar los reportes.'),
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Error cargando reportes: $e');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openReportDetail(String reportId) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _AdminBugReportDetailScreen(reportId: reportId),
      ),
    );
    if (changed == true && mounted) {
      _loadReports();
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'resolved':
        return AppTheme.hextechEmerald;
      case 'reviewed':
        return AppTheme.hextechCyan;
      default:
        return AppTheme.hextechGold;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'resolved':
        return 'RESUELTO';
      case 'reviewed':
        return 'REVISADO';
      default:
        return 'PENDIENTE';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.deepDarkBg,
      appBar: AppBar(
        backgroundColor: AppTheme.background,
        title: Text(
          'Reportes recibidos',
          style: AppTypography.display(
            fontSize: 17.5,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        actions: [
          IconButton(
            onPressed: _loadReports,
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
          ),
        ],
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Row(
              children: [
                for (final entry in const [
                  ('all', 'Todos'),
                  ('pending', 'Pendientes'),
                  ('reviewed', 'Revisados'),
                  ('resolved', 'Resueltos'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(
                        entry.$2,
                        style: AppTypography.display(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _statusFilter == entry.$1
                              ? AppTheme.deepDarkBg
                              : Colors.white70,
                        ),
                      ),
                      selected: _statusFilter == entry.$1,
                      selectedColor: AppTheme.hextechGold,
                      backgroundColor: AppTheme.cardDark,
                      onSelected: (_) {
                        setState(() => _statusFilter = entry.$1);
                        _loadReports();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AppTheme.hextechCyan),
                  )
                : _reports.isEmpty
                    ? Center(
                        child: Text(
                          'No hay reportes en esta categoría.',
                          style: AppTypography.body(color: Colors.white54),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                        itemCount: _reports.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, idx) {
                          final rep = _reports[idx];
                          final id = (rep['id'] ?? '').toString();
                          final phase = (rep['phase'] ?? 'Otro').toString();
                          final userName = (rep['user_name'] ?? '').toString();
                          final userEmail = (rep['user_email'] ?? '').toString();
                          final desc = (rep['description'] ?? '').toString();
                          final imgCount = (rep['image_count'] as num?)?.toInt() ?? 0;
                          final status = (rep['status'] ?? 'pending').toString();
                          final statusColor = _statusColor(status);

                          return InkWell(
                            onTap: () => _openReportDetail(id),
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppTheme.cardDark,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: statusColor.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: statusColor.withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(7),
                                        ),
                                        child: Text(
                                          _statusLabel(status),
                                          style: AppTypography.display(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w900,
                                            color: statusColor,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          phase,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTypography.display(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const Icon(
                                        Icons.photo_outlined,
                                        size: 15,
                                        color: AppTheme.hextechCyan,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '$imgCount',
                                        style: AppTypography.display(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.hextechCyan,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    userName.isNotEmpty
                                        ? '$userName ($userEmail)'
                                        : userEmail,
                                    style: AppTypography.body(
                                      fontSize: 11.5,
                                      color: Colors.white60,
                                    ),
                                  ),
                                  if (desc.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      desc,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.body(
                                        fontSize: 12.5,
                                        color: Colors.white.withValues(alpha: 0.9),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _AdminBugReportDetailScreen extends StatefulWidget {
  final String reportId;

  const _AdminBugReportDetailScreen({required this.reportId});

  @override
  State<_AdminBugReportDetailScreen> createState() =>
      _AdminBugReportDetailScreenState();
}

class _AdminBugReportDetailScreenState
    extends State<_AdminBugReportDetailScreen> {
  Map<String, dynamic>? _detail;
  bool _loading = true;
  bool _updating = false;
  bool _hasChanges = false;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    setState(() => _loading = true);
    try {
      final res = await ApiClient.get(
        '/api/v1/reports/admin/${widget.reportId}',
        authenticated: true,
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() => _detail = ApiClient.decodeJsonMap(res));
      } else {
        AppSnackBar.showError(
          context,
          ApiClient.extractErrorMessage(res, fallback: 'No se pudo cargar el reporte.'),
        );
      }
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _updateStatus(String newStatus) async {
    setState(() => _updating = true);
    try {
      final res = await ApiClient.put(
        '/api/v1/reports/admin/${widget.reportId}/status',
        authenticated: true,
        body: {'status': newStatus},
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() {
          _detail?['status'] = newStatus;
          _hasChanges = true;
        });
        AppSnackBar.showSuccess(context, 'Estado actualizado.');
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _deleteReport() async {
    setState(() => _updating = true);
    try {
      final res = await ApiClient.delete(
        '/api/v1/reports/admin/${widget.reportId}',
        authenticated: true,
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        AppSnackBar.showSuccess(context, 'Reporte eliminado.');
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  void _openZoomBytes(Uint8List bytes) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.94),
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: SafeArea(
          child: Stack(
            children: [
              Center(
                child: InteractiveViewer(
                  minScale: 1.0,
                  maxScale: 4.5,
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final images = (detail?['images'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_hasChanges);
      },
      child: Scaffold(
        backgroundColor: AppTheme.deepDarkBg,
        appBar: AppBar(
          backgroundColor: AppTheme.background,
          title: Text(
            'Detalle del reporte',
            style: AppTypography.display(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          actions: [
            if (!_loading && detail != null)
              IconButton(
                tooltip: 'Eliminar reporte',
                onPressed: _updating ? null : _deleteReport,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppTheme.hextechCrimson,
                ),
              ),
          ],
        ),
        body: _loading || detail == null
            ? const Center(
                child: CircularProgressIndicator(color: AppTheme.hextechCyan),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardDark,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (detail['phase'] ?? 'Otro').toString(),
                          style: AppTypography.display(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.hextechCyan,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Usuario: ${detail['user_name'] ?? ''} (${detail['user_email'] ?? ''})',
                          style: AppTypography.body(
                            fontSize: 12.2,
                            color: Colors.white70,
                          ),
                        ),
                        if ((detail['description'] ?? '').toString().isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            (detail['description'] ?? '').toString(),
                            style: AppTypography.body(
                              fontSize: 13,
                              color: Colors.white,
                              height: 1.4,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final st in const [
                              ('pending', 'Pendiente'),
                              ('reviewed', 'Revisado'),
                              ('resolved', 'Resuelto'),
                            ])
                              ChoiceChip(
                                label: Text(
                                  st.$2,
                                  style: AppTypography.display(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: detail['status'] == st.$1
                                        ? AppTheme.deepDarkBg
                                        : Colors.white70,
                                  ),
                                ),
                                selected: detail['status'] == st.$1,
                                selectedColor: AppTheme.hextechEmerald,
                                backgroundColor: AppTheme.surface,
                                onSelected: _updating
                                    ? null
                                    : (_) => _updateStatus(st.$1),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Capturas adjuntas (${images.length})',
                    style: AppTypography.display(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final b64 in images)
                    Builder(
                      builder: (context) {
                        try {
                          final bytes = base64Decode(b64);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: InkWell(
                              onTap: () => _openZoomBytes(bytes),
                              borderRadius: BorderRadius.circular(14),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Image.memory(
                                  bytes,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                          );
                        } catch (_) {
                          return const SizedBox.shrink();
                        }
                      },
                    ),
                ],
              ),
      ),
    );
  }
}
