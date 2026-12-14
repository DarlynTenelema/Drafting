import 'dart:convert';
import '../shared/widgets/hextech_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../core/services/api_client.dart';
import '../core/services/language_service.dart';
import '../core/services/session_service.dart';
import '../core/services/update_service.dart';
import '../theme/app_theme.dart';
import 'index_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _initGoogleSignInSafely();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        UpdateService.instance.checkAndPromptIfNeeded(
          context,
          langCode: LanguageService.instance.currentLanguage,
        );
      }
    });
  }

  Future<void> _initGoogleSignInSafely() async {
    try {
      await _googleSignIn.initialize(
        serverClientId: '373092520666-e4ltfq0ed1b3scgcc2v3hj7aqno7rkut.apps.googleusercontent.com',
      );
    } catch (_) {}
  }

  Future<void> _handleGoogleSignIn() async {
    setState(() {
      _isLoading = true;
    });

    try {
      await _googleSignIn.initialize(
        serverClientId: '373092520666-e4ltfq0ed1b3scgcc2v3hj7aqno7rkut.apps.googleusercontent.com',
      );

      final googleUser = await _googleSignIn.authenticate();
      final GoogleSignInAuthentication googleAuth = googleUser.authentication;
      final String? idToken = googleAuth.idToken;

      if (idToken != null) {
        final deviceId = await SessionService.getDeviceId();
        final response = await ApiClient.post(
          '/api/v1/auth/google',
          body: {
            'google_token': idToken,
            'device_id': deviceId,
          },
        );

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          final sessionToken = data['session_token'] as String;

          await SessionService.saveSessionToken(sessionToken);

          if (!mounted) return;
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => IndexScreen(sessionToken: sessionToken),
            ),
          );
        } else {
          _showError('${LanguageService.instance.tr('login_err_auth')} (${response.statusCode})');
          debugPrint('Backend auth error: ${response.statusCode} - ${response.body}');
        }
      } else {
        _showError(LanguageService.instance.tr('login_err_token'));
      }
    } on PlatformException catch (e) {
      if (e.code == 'network_error') {
        _showError(LanguageService.instance.tr('login_err_net'));
      } else {
        _showError('${LanguageService.instance.tr('login_err_auth')} [${e.code}]');
      }
      debugPrint('PlatformException: ${e.toString()}');
    } on ApiException catch (e) {
      _showError(e.message);
      debugPrint('ApiException: ${e.message}');
    } catch (error) {
      _showError(LanguageService.instance.tr('login_err_net'));
      debugPrint('Unexpected error: ${error.toString()}');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    final lang = LanguageService.instance;
    HextechDialog.show(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.error_outline, color: AppTheme.accent),
            const SizedBox(width: 8),
            Text(lang.tr('login_oops'), style: AppTypography.display(color: Colors.white, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          message,
          style: AppTypography.body(color: AppTheme.textMuted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(lang.tr('login_understood'), style: AppTypography.body(color: AppTheme.primary, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: LanguageService.instance.languageNotifier,
      builder: (context, _, _) {
        final lang = LanguageService.instance;
        final opt = lang.currentOption;
        return Scaffold(
          body: Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppTheme.background,
                  AppTheme.surface,
                ],
              ),
            ),
            child: SafeArea(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12, right: 20),
                      child: InkWell(
                        onTap: () => lang.showLanguagePickerModal(context),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppColors.hextechCyan.withValues(alpha: 0.35)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(opt.flag, style: const TextStyle(fontSize: 15)),
                              const SizedBox(width: 6),
                              Text(
                                opt.badge,
                                style: AppTypography.display(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 3),
                              const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.hextechCyan, size: 16),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(flex: 2),
                  // Título "Drafting"
                  Text(
                    'Drafting',
                    style: AppTypography.display(
                      fontSize: 56,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textLight,
                      letterSpacing: 2.0,
                      shadows: [
                        Shadow(
                          color: AppTheme.primary.withValues(alpha: 0.5),
                          blurRadius: 20,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    lang.tr('login_subtitle'),
                    style: AppTypography.body(
                      fontSize: 16,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  const Spacer(flex: 1),

                  // Botón de Google Principal
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32.0),
                    child: SizedBox(
                      width: double.infinity,
                      child: _isLoading
                          ? const Center(child: CircularProgressIndicator(color: AppTheme.primary))
                          : ElevatedButton(
                              onPressed: _handleGoogleSignIn,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black87,
                                padding: const EdgeInsets.symmetric(vertical: 16),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(30),
                                ),
                                elevation: 8,
                                shadowColor: AppTheme.primary.withValues(alpha: 0.3),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Image.asset(
                                    'icon/google.img',
                                    height: 24,
                                    width: 24,
                                    errorBuilder: (context, error, stackTrace) =>
                                        const Icon(Icons.g_mobiledata, size: 36, color: Colors.blue),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    lang.tr('login_btn_google'),
                                    style: AppTypography.body(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),
                  ),

                  // Insignia de Seguridad visible antes del login (reduce miedo al ban)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 18, 32, 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.hextechEmerald.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppTheme.hextechEmerald.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.verified_user_rounded,
                            color: AppTheme.hextechEmerald,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '100% Seguro · Solo lectura visual · No modifica Wild Rift ni banea. Incluye modo Manual sin permisos.',
                              style: AppTypography.body(
                                fontSize: 11.5,
                                color: AppColors.hextechEmeraldLight,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const Spacer(flex: 1),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
