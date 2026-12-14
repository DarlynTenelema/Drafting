import 'dart:async';
import '../core/constants/storage_keys.dart';
import '../shared/mixins/localized_state_mixin.dart';
import '../shared/widgets/hextech_ui.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../core/models/user_profile.dart';
import '../core/services/api_client.dart';
import '../core/services/brief_engagement_service.dart';
import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../core/services/push_notification_service.dart';
import '../core/services/reels_service.dart';
import '../core/services/session_service.dart';
import '../core/services/update_service.dart';
import '../features/home/widgets/app_bottom_nav_bar.dart';
import '../features/home/widgets/app_drawer.dart';
import '../features/home/widgets/home_tab_view.dart';
import '../features/home/widgets/settings_sheet.dart';
import '../shared/widgets/champion_picker_sheet.dart';
import '../shared/widgets/home_modals.dart';
import '../shared/widgets/ios_launch_donation_sheet.dart';
import '../theme/app_theme.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/pro_feature_lock_view.dart';
import '../shared/widgets/tutorial_dialog.dart';
import '../features/simulator/screens/simulator_hub_screen.dart';
import 'app_guide_screen.dart';
import 'builds_screen.dart';
import 'coach_chat_screen.dart';
import 'debates_screen.dart';
import 'donations_screen.dart';
import 'events_screen.dart';
import 'login_screen.dart';
import 'lol_pc_scanner_screen.dart';
import 'manual_draft_screen.dart';
import 'reels_screen.dart';
import 'store_screen.dart';
import 'voice_hub_screen.dart';

class IndexScreen extends StatefulWidget {
  final String sessionToken;

  const IndexScreen({
    super.key,
    required this.sessionToken,
  });

  @override
  State<IndexScreen> createState() => _IndexScreenState();
}

class _IndexScreenState extends State<IndexScreen>
    with WidgetsBindingObserver, LocalizedStateMixin<IndexScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  StreamSubscription? _eventSubscription;
  late String _sessionToken;

  bool _isActive = false;
  final UserProfile _user = UserProfile();
  String _selectedGameMode = 'wild_rift'; // 'wild_rift' o 'lol_pc'
  final String _selectedModelTier = 'local'; // Motor unificado: IA Local Híbrida + Voz Local
  String _selectedMainRole = 'Mid';
  String _selectedOtpChampion = '';

  bool _localModelDownloaded = false;
  bool _localModelDownloading = false;
  int _localModelProgress = 0;
  double _localModelSizeMb = 0.0;

  final GlobalKey<EventsScreenState> _eventsKey = GlobalKey<EventsScreenState>();
  final GlobalKey<ReelsScreenState> _reelsKey = GlobalKey<ReelsScreenState>();
  int _briefUnreadNotificationsCount = 0;
  Map<String, dynamic>? _liveEvent;

  int _currentTab = 2; // 0: Libro, 1: Laboratorio, 2: Index, 3: Aureon, 4: Game

  /// Sistema de Lazy Load y Priorización estilo SO:
  /// - Solo se montan en RAM las pestañas que el usuario realmente ha visitado.
  /// - Cuando el simulador 2D de alta prioridad está activo, todas las pantallas en segundo plano
  ///   congelan sus Tickers/Animaciones (0% uso de CPU/GPU en background).
  final Set<int> _visitedTabs = {2};
  final bool _isHighPriorityGameRunning = false;

  int get _availableQueries => 9999;

  /// Herramientas locales (Consultas/Asistente Flotante, Laboratorio, Trivia ilimitada):
  /// disponibles durante el mes gratuito de bienvenida (`trial`) y con suscripción paga (`active`).
  bool get _hasPassAccess =>
      _user.hasActivePass || _user.isSubscribed || _user.hasDonatedIosLaunch;

  /// Chat Coach Aureon: exclusivo para suscriptores PRO por pago (NO incluido en el mes gratuito).
  bool get _hasPaidProAccess =>
      _user.hasPaidPass ||
      (_user.hasActivePass && _user.passStatus == 'active') ||
      _user.hasDonatedIosLaunch;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sessionToken = widget.sessionToken;
    _loadCachedState();
    _fetchUserData();
    _listenToNativeEvents();
    _refreshLocalModelStatus();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        TutorialDialog.checkAndShow(context);
        PushNotificationService.instance.setIosLaunchHandler(() {
          if (AppConfig.showIosLaunchCampaign &&
              mounted &&
              !_user.hasDonatedIosLaunch &&
              !IosLaunchCampaign.isExpired()) {
            IosLaunchDonationSheet.show(
              context,
              onDonationSuccess: _markIosLaunchDonated,
            );
          }
        });
        PushNotificationService.instance.setBriefHandler(({
          String? challengeId,
          String? challengeTag,
          bool openUpload = true,
        }) {
          final challenge = BriefEngagementService.instance.findChallenge(
                id: challengeId,
                hashtag: challengeTag,
              ) ??
              BriefEngagementService.instance.getTodayChallenge();
          _openBriefFromNotification(challenge: challenge, openUpload: openUpload);
        });
        PushNotificationService.instance.setBriefInteractionHandlers(
          onOpen: ({String? reelId}) {
            if (!mounted) return;
            _openBriefScreen(openNotificationsReelId: reelId);
          },
          onForegroundReceived: () {
            if (mounted) {
              _refreshBriefUnreadNotificationsCount();
              _reelsKey.currentState?.refreshUnreadNotificationsBadge();
            }
          },
        );
        _refreshBriefUnreadNotificationsCount();
        BriefEngagementService.instance.configureProductionNotifications();
        _maybeShowIosLaunchPopupOnce();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      UpdateService.instance.checkAndPromptIfNeeded(
        context,
        langCode: LanguageService.instance.currentLanguage,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventSubscription?.cancel();
    super.dispose();
  }

  Future<void> _refreshBriefUnreadNotificationsCount() async {
    try {
      final page = await ReelsService.getMyNotifications();
      if (mounted) {
        setState(() => _briefUnreadNotificationsCount = page.unreadCount);
      }
    } catch (_) {}
  }

  void _openBriefNotificationsFromIndex() {
    HapticFeedback.lightImpact();
    _openBriefScreen(openNotifications: true);
  }

  void _openBriefFromNotification({BriefChallenge? challenge, bool openUpload = true}) {
    if (!mounted) return;
    _openBriefScreen(challenge: challenge, openUpload: openUpload);
  }

  Future<void> _openBriefScreen({
    BriefChallenge? challenge,
    bool openUpload = false,
    bool openNotifications = false,
    String? openNotificationsReelId,
  }) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReelsScreen(
          key: _reelsKey,
          isTab: false,
          isActive: true,
          userPhotoUrl: _user.userPhotoUrl,
          userEmail: _user.userEmail,
          currentUserId: _user.userId,
          onUnreadNotificationsChanged: (count) {
            if (mounted) {
              setState(() => _briefUnreadNotificationsCount = count);
            }
          },
        ),
      ),
    );
    if (mounted) {
      _refreshBriefUnreadNotificationsCount();
    }
  }

  Future<void> _openStoreScreen() async {
    if (!mounted) return;
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StoreScreen(
          isTab: false,
          onDataChanged: _fetchUserData,
          hasDonatedIosLaunch: _user.hasDonatedIosLaunch,
          onIosDonationSuccess: _markIosLaunchDonated,
          onOpenPromoteChannel: _openPromoteChannelScreen,
        ),
      ),
    );
    if (mounted) {
      _fetchUserData();
    }
  }

  Future<void> _openCommunityScreen() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: AppTheme.darkScaffold,
          appBar: AppBar(
            backgroundColor: AppTheme.deepDarkBg,
            elevation: 0,
            title: Text(
              'Debates',
              style: AppTypography.display(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
          body: DebatesScreen(
            userName: (_user.userName != null && _user.userName!.trim().isNotEmpty)
                ? _user.userName!
                : 'Invocador',
            userPhotoUrl: _user.userPhotoUrl,
            hasLiveEvent: _liveEvent != null,
            onOpenEvents: _openEventsScreen,
          ),
        ),
      ),
    );
  }

  Future<void> _updateMainRole(String role) async {
    setState(() => _selectedMainRole = role);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(StorageKeys.selectedMainRole, role);
  }

  @override
  void onLanguageChanged() {
    _refreshLocalModelStatus();
  }

  Future<void> _loadCachedState() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _user.loadFromPrefs(prefs);
        _selectedMainRole = prefs.getString(StorageKeys.selectedMainRole) ?? 'Mid';
        _selectedOtpChampion = prefs.getString(StorageKeys.selectedOtpChampion) ?? '';
        _selectedGameMode = prefs.getString(StorageKeys.gameMode) ?? 'wild_rift';
      });
    }
  }

  Future<void> _updateOtpChampion(String champ) async {
    HapticFeedback.selectionClick();
    setState(() => _selectedOtpChampion = champ);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(StorageKeys.selectedOtpChampion, champ);
  }

  void _listenToNativeEvents() {
    _eventSubscription = NativeService.onEvent.listen((event) {
      final code = event['code'];
      if (!mounted) return;

      if (code == 999) {
        // Servicio finalizado
        setState(() {
          _isActive = false;
        });
      } else if (code == 200) {
        // Análisis exitoso: descontar 1 consulta y sincronizar con servidor
        _decrementQuery();
      } else if (code == 401) {
        // Sesión expirada o iniciada en otro dispositivo
        NativeService.stopCaptureService();
        setState(() {
          _isActive = false;
        });
        _handleLogout();
      } else if (code == 402) {
        // Servicio pausado por cuota legacy de servidor
        NativeService.stopCaptureService();
        setState(() {
          _isActive = false;
        });
      } else if (code == 204 || code == 205) {
        // Eventos de Google Play In-App Update en segundo plano (descargando / descargado)
        UpdateService.instance.handleNativeUpdateEvent(
          event,
          context,
          langCode: LanguageService.instance.currentLanguage,
        );
      } else if (code == 210) {
        final pct = (event['progress'] as num?)?.toInt() ?? 0;
        setState(() {
          _localModelDownloading = true;
          _localModelProgress = pct;
        });
      } else if (code == 211) {
        setState(() {
          _localModelDownloading = false;
          _localModelDownloaded = true;
          _localModelProgress = 100;
        });
        _refreshLocalModelStatus();
        AppSnackBar.showSuccess(context, 'IA Local descargada y verificada (SHA-256 OK).');
      } else if (code == 212) {
        final msg = event['message']?.toString() ?? 'Error descargando modelo local.';
        setState(() {
          _localModelDownloading = false;
          _localModelProgress = 0;
        });
        AppSnackBar.showError(context, msg, backgroundColor: Colors.redAccent);
      } else if (code == 220) {
        // Notificación de Chat de Voz tocada: abrir VoiceHubScreen directamente
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const VoiceHubScreen()),
        );
      } else if (code == 221) {
        // Notificación de Brief tocada fuera de la app: ir directo a Brief con el reto
        final tag = event['message']?.toString().trim() ?? '';
        final challenge = BriefEngagementService.instance.findChallenge(hashtag: tag) ??
            BriefEngagementService.instance.getTodayChallenge();
        _openBriefFromNotification(challenge: challenge, openUpload: true);
      }
    });
  }

  Future<void> _refreshLocalModelStatus() async {
    final status = await NativeService.getLocalModelStatus();
    if (!mounted) return;
    setState(() {
      _localModelDownloaded = status['isDownloaded'] == true;
      _localModelDownloading = status['isDownloading'] == true;
      _localModelSizeMb = (status['sizeMb'] as num?)?.toDouble() ?? 0.0;
    });
  }

  Future<void> _handleLocalModelTap() async {
    HapticFeedback.selectionClick();
    if (_localModelDownloading) return;
    if (_localModelDownloaded) {
      final shouldDelete = await HextechDialog.confirm(
        context: context,
        title: 'IA Local lista',
        message: 'El modelo GGUF (${_localModelSizeMb.toStringAsFixed(1)} MB) está activo en tu dispositivo.\n\n¿Deseas eliminarlo para liberar espacio?',
        cancelLabel: 'Mantener',
        confirmLabel: 'Eliminar',
        confirmColor: Colors.redAccent,
      );
      if (shouldDelete) {
        await NativeService.deleteLocalModel();
        await _refreshLocalModelStatus();
      }
    } else {
      setState(() {
        _localModelDownloading = true;
        _localModelProgress = 0;
      });
      await NativeService.downloadLocalModel();
    }
  }

  Future<void> _decrementQuery() async {
    // En modo IA Local las consultas son ilimitadas; solo sincronizamos en segundo plano.
    _fetchUserData();
  }

  Future<void> _fetchUserData() async {
    try {
      final response = await ApiClient.get('/api/v1/auth/me', authenticated: true);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (mounted) {
          final prefs = await SharedPreferences.getInstance();
          final dailyGranted = data['daily_reward_granted'] == true;
          await _user.updateFromMeResponse(data, prefs);
          if (!_hasPassAccess && _isActive) {
            await NativeService.stopCaptureService();
            _isActive = false;
          }
          if (mounted) {
            setState(() {});
          }

          if (data['app_version'] is Map<String, dynamic> && mounted) {
            UpdateService.instance.checkAndPromptIfNeeded(
              context,
              serverVersionPayload: data['app_version'] as Map<String, dynamic>,
              langCode: LanguageService.instance.currentLanguage,
            );
          }

          if (dailyGranted && mounted) {
            AppSnackBar.showCustom(
              context,
              message: LanguageService.instance.tr('home_daily_bonus_snack'),
              backgroundColor: AppTheme.hextechCyan,
              icon: Icons.card_giftcard_rounded,
              duration: const Duration(seconds: 4),
            );
          }
        }
      } else if (response.statusCode == 401) {
        if (mounted) {
          _handleLogout();
        }
      } else {
        if (mounted) {
          UpdateService.instance.checkAndPromptIfNeeded(
            context,
            langCode: LanguageService.instance.currentLanguage,
          );
        }
      }
    } catch (e) {
      debugPrint('Error al obtener datos de usuario: $e');
      if (mounted) {
        UpdateService.instance.checkAndPromptIfNeeded(
          context,
          langCode: LanguageService.instance.currentLanguage,
        );
      }
    }
  }

  Future<void> _maybeShowIosLaunchPopupOnce() async {
    if (!AppConfig.showIosLaunchCampaign) return;
    if (IosLaunchCampaign.isExpired()) return;
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    final alreadyDonated =
        _user.hasDonatedIosLaunch || (prefs.getBool(StorageKeys.hasDonatedIosLaunch) ?? false);
    final alreadyShown = prefs.getBool(StorageKeys.iosLaunchPopupShown) ?? false;
    if (alreadyDonated || alreadyShown) return;

    await prefs.setBool(StorageKeys.iosLaunchPopupShown, true);
    if (!mounted) return;
    IosLaunchDonationSheet.show(
      context,
      onDonationSuccess: _markIosLaunchDonated,
    );
  }

  Future<void> _markIosLaunchDonated() async {
    if (mounted) {
      setState(() {
        _user.hasDonatedIosLaunch = true;
        _user.hasActivePass = true;
        _user.hasPaidPass = true;
        _user.isSubscribed = true;
      });
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(StorageKeys.hasDonatedIosLaunch, true);
    await prefs.setBool(StorageKeys.hasActivePass, true);
    await prefs.setBool(StorageKeys.hasPaidPass, true);
    await prefs.setBool(StorageKeys.isSubscribed, true);
    unawaited(PushNotificationService.instance.unsubscribeFromIosLaunchCampaign());
    _fetchUserData();
  }

  void _openPromoteChannelScreen() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DonationsScreen(
          onDataChanged: _fetchUserData,
          isTab: false,
        ),
      ),
    );
  }

  void _openEventsScreen() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EventsScreen(
          key: _eventsKey,
          isTab: false,
          userEmail: _user.userEmail,
          onLiveEventChanged: (live) {
            if (mounted) {
              setState(() => _liveEvent = live);
            }
          },
        ),
      ),
    );
  }

  void _showLogoutDialog() {
    HomeModals.showLogoutDialog(
      context: context,
      userName: _user.userName,
      onConfirmLogout: _handleLogout,
    );
  }

  void _showSettingsModal() {
    SettingsSheet.show(
      context,
      user: _user,
      onLogout: _showLogoutDialog,
    );
  }

  void _showSupportModal() {
    HomeModals.showSupportSheet(
      context,
      userEmail: _user.userEmail,
      onOpenAppGuide: _openAppGuide,
    );
  }

  Widget _buildDrawer() {
    return AppDrawer(
      user: _user,
      hasLiveEvent: _liveEvent != null,
      selectedGameMode: _selectedGameMode,
      onGameModeChanged: _updateGameMode,
      onOpenEvents: _openEventsScreen,
      onOpenBrief: () => _openBriefScreen(),
      onOpenCommunity: _openCommunityScreen,
      onOpenPromoteChannel: _openPromoteChannelScreen,
      onOpenSupport: _showSupportModal,
      onOpenSettings: _showSettingsModal,
      onLogout: _showLogoutDialog,
    );
  }

  Future<void> _onTabSelected(int index) async {
    final int gameTabIndex = AppConfig.enableCoachChat ? 4 : 3;
    if (_currentTab == gameTabIndex && index != gameTabIndex) {
      await _restorePortraitOrientation();
    }
    if (!mounted) return;
    setState(() {
      _visitedTabs.add(index);
      _currentTab = index;
    });
    _fetchUserData();
  }

  Future<void> _updateGameMode(String mode) async {
    HapticFeedback.selectionClick();
    setState(() => _selectedGameMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(StorageKeys.gameMode, mode);
  }

  Future<void> _openLolPcScanner() async {
    HapticFeedback.selectionClick();

    if (!_hasPassAccess) {
      await _showConsultasProRequiredDialog();
      return;
    }

    // Flujo en 2 pasos: abre directamente la cámara para capturar la pantalla del monitor
    try {
      final picker = ImagePicker();
      final XFile? photo = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 100,
      );

      if (photo == null) return; // Cancelado por el usuario

      if (!mounted) return;

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LolPcScannerScreen(
            initialImage: File(photo.path),
            availableQueries: _availableQueries,
            onDataChanged: _fetchUserData,
            onNoQueries: () {},
            mainRole: _selectedMainRole,
          ),
        ),
      );
      _fetchUserData();
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(
        context,
        LanguageService.instance.tr('pc_scanner_camera_error', {'error': '$e'}),
      );
    }
  }

  Future<void> _toggleService() async {
    final lang = LanguageService.instance;
    if (_isActive) {
      await NativeService.stopCaptureService();
      if (!mounted) return;
      setState(() {
        _isActive = false;
      });
      AppSnackBar.showCustom(
        context,
        message: lang.tr('home_assistant_deactivated'),
        duration: const Duration(seconds: 2),
      );
    } else {
      if (!_hasPassAccess) {
        await _showConsultasProRequiredDialog();
        return;
      }

      final hasPermission = await HomeModals.checkAndShowDisclosure(context);
      if (!hasPermission) return;

      final isOptimized = await NativeService.isIgnoringBatteryOptimizations();
      if (!isOptimized && mounted) {
        await HomeModals.showBatteryOptimizationDialog(context);
      }

      // Solicitar permiso de notificaciones (Android 13+) para que la tarjeta de control
      // aparezca siempre en la barra superior al mandar los botones flotantes a la (X)
      try {
        final notifStatus = await Permission.notification.status;
        if (!notifStatus.isGranted && !notifStatus.isPermanentlyDenied) {
          await Permission.notification.request();
        }
      } catch (_) {}

      // Solicitar permiso de micrófono de forma no bloqueante para habilitar el botón flotante de Llamada
      try {
        final micStatus = await Permission.microphone.status;
        if (!micStatus.isGranted && !micStatus.isPermanentlyDenied) {
          await Permission.microphone.request();
        }
      } catch (_) {}

      bool started = await NativeService.startCaptureService(
        baseUrl: AppConfig.apiBaseUrl,
        sessionToken: _sessionToken,
        mainRole: _selectedMainRole,
        secondaryRole: "Auto",
        autofillRole: "Auto",
        isPremium: true,
        planTier: "plus",
        otpChampions: _selectedOtpChampion,
        activeCreatorId: "",
        language: lang.currentLanguage,
        gameMode: _selectedGameMode,
        modelTier: _selectedModelTier,
      );

      if (started) {
        if (!mounted) return;
        setState(() {
          _isActive = true;
        });
        AppSnackBar.showCustom(
          context,
          message: lang.tr('home_assistant_activated'),
          backgroundColor: AppTheme.primary,
          duration: const Duration(seconds: 4),
        );
      }
    }
  }

  Future<void> _showConsultasProRequiredDialog() async {
    if (!mounted) return;
    final openStore = await HextechDialog.confirm(
      context: context,
      title: 'Sistema de Consultas PRO',
      message:
          'Tu mes gratuito de bienvenida ha finalizado.\n\nSuscríbete a Drafting Pass PRO (primer mes \$2.99, después \$4.99/mes o \$49.99/año) para seguir usando el Asistente de Consultas, el Laboratorio 5v5, Chat Coach Aureon y Trivia ilimitada.',
      cancelLabel: 'Ahora no',
      confirmLabel: 'Ver Drafting Pass',
      confirmColor: AppTheme.hextechCyan,
    );
    if (openStore && mounted) {
      await _openStoreScreen();
    }
  }

  Future<void> _handleLogout() async {
    await NativeService.stopCaptureService();
    try {
      await GoogleSignIn.instance.disconnect();
    } catch (_) {}
    await GoogleSignIn.instance.signOut();
    await SessionService.clearSession();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  Future<void> _openVoiceProfileScreen() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => VoiceHubScreen(
          selectedMainRole: _selectedMainRole,
          onMainRoleChanged: _updateMainRole,
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final slide = Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          ));
          return SlideTransition(position: slide, child: child);
        },
        transitionDuration: const Duration(milliseconds: 280),
      ),
    );
    _fetchUserData();
  }

  Future<void> _openAppGuide() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AppGuideScreen()),
    );
  }

  /// Restaura la orientación vertical y barra del sistema al salir del Simulador 2D.
  Future<void> _restorePortraitOrientation() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  void _showOtpChampionPickerModal() {
    HapticFeedback.selectionClick();
    HextechModalSheet.show(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ChampionPickerSheet(
        title: 'Tu Campeón Favorito (OTP)',
        selectedChampion: _selectedOtpChampion,
        searchHint: 'Buscar campeón...',
        heightFactor: 0.72,
        leadingHeaderIcon: const Icon(Icons.star_rounded, color: AppColors.hextechYellowLight, size: 22),
        onClear: _selectedOtpChampion.isNotEmpty
            ? () {
                _updateOtpChampion('');
                Navigator.of(ctx).pop();
              }
            : null,
        onSelected: (champ) {
          _updateOtpChampion(champ);
          Navigator.of(ctx).pop();
        },
      ),
    );
  }

  /// Envuelve cada pestaña en un contenedor con Lazy Load y control de prioridad de CPU/GPU (`TickerMode`).
  /// Si la pestaña aún no se ha visitado, no se instancia en memoria.
  /// Si la pestaña está oculta o el Simulador 2D está corriendo, sus Tickers se congelan (0% lag).
  Widget _buildPrioritizedTab(int tabIndex, Widget Function() builder) {
    if (!_visitedTabs.contains(tabIndex)) {
      return const SizedBox.shrink();
    }
    final bool isTabActive = !_isHighPriorityGameRunning && _currentTab == tabIndex;
    return TickerMode(
      enabled: isTabActive,
      child: builder(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: LanguageService.instance.languageNotifier,
      builder: (context, _, _) {
        return Scaffold(
          key: _scaffoldKey,
          drawer: _buildDrawer(),
          backgroundColor: AppTheme.darkScaffold,
          extendBody: false,
          body: IndexedStack(
            index: AppConfig.enableCoachChat
                ? _currentTab.clamp(0, 4)
                : _currentTab.clamp(0, 3),
            children: [
              // 0: Builds, Runas, Counters & Combos (100% offline, sin anuncios)
              _buildPrioritizedTab(
                0,
                () => BuildsScreen(initialRole: _selectedMainRole),
              ),
              // 1: Draft Manual 5v5 (incluido en mes gratuito y Drafting Pass PRO)
              _buildPrioritizedTab(
                1,
                () => _hasPassAccess
                    ? ManualDraftScreen(
                        initialRole: _selectedMainRole,
                        initialOtp: _selectedOtpChampion,
                        onRoleChanged: _updateMainRole,
                      )
                    : ProFeatureLockView(
                        icon: Icons.science_rounded,
                        accentColor: AppTheme.hextechEmerald,
                        badgeText: 'DRAFTING PASS PRO',
                        title: 'Laboratorio de Draft 5v5',
                        description:
                            'Tu mes gratuito de bienvenida terminó. Activa Drafting Pass para seguir evaluando sinergias, counters y composiciones en el Laboratorio.',
                        highlights: const [
                          'Simulador matemático 5v5 con los 143 campeones',
                          'Sistema de Consultas y Asistente Flotante ilimitado',
                          'Chat Coach Aureon + Trivia ilimitada sin espera de 24h',
                        ],
                        onUnlockPressed: _openStoreScreen,
                      ),
              ),
              // 2: Index (Centro - Asistente Flotante de Draft)
              _buildPrioritizedTab(
                2,
                _buildHomeContent,
              ),
              // 3: Aureon (Chat Coach IA - Exclusivo PRO por pago, no trial)
              if (AppConfig.enableCoachChat)
                _buildPrioritizedTab(
                  3,
                  () => _hasPaidProAccess
                      ? CoachChatScreen(
                          userName: (_user.userName != null && _user.userName!.trim().isNotEmpty)
                              ? _user.userName!
                              : 'Invocador',
                        )
                      : ProFeatureLockView(
                          icon: Icons.auto_awesome_rounded,
                          accentColor: AppTheme.hextechPurple,
                          badgeText: 'EXCLUSIVO PRO DE PAGO',
                          title: 'Chat Coach Aureon',
                          description: _hasPassAccess
                              ? 'Estás disfrutando tu mes gratuito de bienvenida (Consultas, Laboratorio y Trivia ilimitada). El Chat Coach Aureon con análisis visual IA es exclusivo para suscriptores PRO de pago.'
                              : 'Activa Drafting Pass PRO para chatear con Aureon, analizar tus capturas de perfil/partidas con IA y desbloquear todas las herramientas.',
                          highlights: const [
                            'Análisis visual con IA de tus estadísticas y partidas',
                            'Memoria personalizada de tu estilo de juego y campeones',
                            'Incluye Consultas, Laboratorio 5v5, Trivia ilimitada y Aro PRO',
                          ],
                          ctaLabel: 'Suscribirme desde \$2.99',
                          onUnlockPressed: _openStoreScreen,
                        ),
                ),
              // 4 (o 3 si Aureon está desactivado): Game (Minijuegos & Trivia)
              _buildPrioritizedTab(
                AppConfig.enableCoachChat ? 4 : 3,
                () => SimulatorHubScreen(
                  userName: (_user.userName != null && _user.userName!.trim().isNotEmpty)
                      ? _user.userName!
                      : 'Invocador',
                  userPhotoUrl: _user.userPhotoUrl,
                  hasActivePass: _user.hasActivePass || _user.isSubscribed,
                  onDataChanged: _fetchUserData,
                ),
              ),
            ],
          ),
          bottomNavigationBar: AppBottomNavBar(
            currentTab: _currentTab,
            briefUnreadCount: _briefUnreadNotificationsCount,
            hasLiveEvent: _liveEvent != null,
            enableCoachChat: AppConfig.enableCoachChat,
            onTabSelected: _onTabSelected,
          ),
        );
      },
    );
  }

  Widget _buildHomeContent() {
    return HomeTabView(
      isActive: _isActive,
      isPro: _user.hasActivePass ||
          _user.isSubscribed ||
          _user.hasDonatedIosLaunch,
      selectedGameMode: _selectedGameMode,
      selectedMainRole: _selectedMainRole,
      selectedOtpChampion: _selectedOtpChampion,
      localModelDownloaded: _localModelDownloaded,
      localModelDownloading: _localModelDownloading,
      localModelProgress: _localModelProgress,
      localModelSizeMb: _localModelSizeMb,
      briefUnreadNotificationsCount: _briefUnreadNotificationsCount,
      liveEvent: _liveEvent,
      onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
      onOpenAppGuide: _openAppGuide,
      onOpenBriefNotifications: _openBriefNotificationsFromIndex,
      onOpenStore: _openStoreScreen,
      onMainRoleChanged: _updateMainRole,
      onOpenSecurityInfo: () => HomeModals.showSecurityInfoDialog(context),
      onOpenEvents: _openEventsScreen,
      onLocalModelTap: _handleLocalModelTap,
      onToggleService: _toggleService,
      onOpenLolPcScanner: _openLolPcScanner,
      onOpenVoiceProfile: _openVoiceProfileScreen,
      onOpenOtpPicker: _showOtpChampionPickerModal,
    );
  }
}
