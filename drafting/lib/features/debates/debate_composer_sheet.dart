import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/debate_models.dart';
import '../../core/services/debates_service.dart';
import '../../shared/utils/app_snackbar.dart';
import '../../theme/app_theme.dart';
import 'debate_avatar.dart';

/// Modal limpio de solo texto para publicar un post o responder a otra publicación al compartir.
class DebateComposerSheet extends StatefulWidget {
  final DebatePost? quotedPost;

  const DebateComposerSheet({
    super.key,
    this.quotedPost,
  });

  static Future<DebatePost?> show(
    BuildContext context, {
    DebatePost? quotedPost,
  }) {
    return showModalBottomSheet<DebatePost>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DebateComposerSheet(quotedPost: quotedPost),
    );
  }

  @override
  State<DebateComposerSheet> createState() => _DebateComposerSheetState();
}

class _DebateComposerSheetState extends State<DebateComposerSheet> {
  final TextEditingController _controller = TextEditingController();
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.length < 3) {
      AppSnackBar.showWarning(
        context,
        'Escribe al menos 3 caracteres para publicar.',
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      final created = await DebatesService.createPost(
        content: text,
        quotedPostId: widget.quotedPost?.id,
      );
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(context, e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final remaining = 600 - _controller.text.length;
    final isQuoting = widget.quotedPost != null;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: const BoxDecoration(
          color: AppTheme.cardDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: AppTheme.surfaceBorder, width: 1),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isQuoting
                            ? 'Responder a publicación'
                            : 'Nueva publicación',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Campo de texto principal
                TextField(
                  controller: _controller,
                  autofocus: true,
                  maxLines: 6,
                  minLines: 4,
                  maxLength: 600,
                  style: const TextStyle(
                    color: AppTheme.textLight,
                    fontSize: 15,
                    height: 1.4,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: isQuoting
                        ? 'Agrega tu opinión sobre esta publicación...'
                        : '¿Qué opinión tienes hoy?',
                    hintStyle: TextStyle(
                      color: AppTheme.textMuted.withValues(alpha: 0.7),
                      fontSize: 14.5,
                    ),
                    filled: true,
                    fillColor: AppTheme.deepDarkBg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(
                        color: AppTheme.hextechCyan,
                        width: 1.4,
                      ),
                    ),
                  ),
                ),

                // Preview de la publicación citada al compartir
                if (isQuoting) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: AppTheme.deepDarkBg.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.hextechEmerald.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            DebateAvatar(
                              name: widget.quotedPost!.authorName,
                              photoUrl: widget.quotedPost!.authorAvatar,
                              size: 20,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              widget.quotedPost!.authorName,
                              style: const TextStyle(
                                color: AppTheme.textLight,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              widget.quotedPost!.authorHandle,
                              style: const TextStyle(
                                color: AppTheme.textMuted,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          widget.quotedPost!.content,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppTheme.textLight.withValues(alpha: 0.85),
                            fontSize: 12.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 14),

                // Fila inferior: contador + botón Publicar
                Row(
                  children: [
                    const Spacer(),
                    Text(
                      '$remaining',
                      style: TextStyle(
                        color: remaining < 50
                            ? AppTheme.hextechOrange
                            : AppTheme.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton(
                      onPressed: _submitting ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.hextechCyan,
                        foregroundColor: AppTheme.deepDarkBg,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _submitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppTheme.deepDarkBg,
                              ),
                            )
                          : Text(
                              isQuoting ? 'Responder' : 'Publicar',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
