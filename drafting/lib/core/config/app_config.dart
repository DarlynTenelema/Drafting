/// Central API configuration for the Flutter app.
///
/// Override at build time:
///   flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8080
///   flutter build apk --release --dart-define=API_BASE_URL=https://api.tudominio.com
class AppConfig {
  AppConfig._();

  /// Feature flags de lanzamiento.
  /// Cambiar a `true` cuando cada módulo esté listo para producción.
  static const bool enableCoachChat = true;
  static const bool enablePaymentPlans = true;
  static const bool enableMatchAnalysis = false;
  static const bool enableDailyChallenge = false;
  /// Oculta la tarjeta y popup de "Salida a iOS" en UI manteniendo intacta
  /// toda la lógica interna de recompensas para quienes ya donaron.
  static const bool showIosLaunchCampaign = false;

  /// URLs y credenciales públicas centralizadas.
  static const String playStoreUrl =
      'https://play.google.com/store/apps/details?id=com.drafting.app';
  static const String googleServerClientId =
      '373092520666-e4ltfq0ed1b3scgcc2v3hj7aqno7rkut.apps.googleusercontent.com';

  /// Correo de administrador autorizado y correo fallback de UI.
  static const String authorizedAdminEmail = '0805409802d@gmail.com';
  static const String fallbackUserEmail = 'invocador@riot.com';

  static bool isAuthorizedAdmin(String? email) =>
      (email ?? '').trim().toLowerCase() == authorizedAdminEmail;

  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://drafting-production-0963.up.railway.app',
  );

  /// URL pública del árbol V4 (`website/data/v4/` en Vercel o Railway).
  /// Configurable en compilación con `--dart-define=V4_DATA_BASE_URL=https://tu-web.vercel.app/data/v4`.
  static const String _v4DataBaseUrl = String.fromEnvironment(
    'V4_DATA_BASE_URL',
    defaultValue: '',
  );

  static String get apiBaseUrl => _apiBaseUrl.replaceAll(RegExp(r'/+$'), '');

  /// Lista ordenada de orígenes para sincronización OTA V4 (primero web Vercel si está definida,
  /// luego respaldo en Railway `/data/v4`).
  static List<String> get v4DataCandidateBaseUrls {
    final list = <String>[];
    final custom = _v4DataBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (custom.isNotEmpty) {
      list.add(custom);
    }
    list.add('$apiBaseUrl/data/v4');
    return list;
  }

  static Uri apiUri(String path) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$apiBaseUrl$normalizedPath');
  }

  static Uri wsUri(String path, {Map<String, String>? queryParameters}) {
    final httpUri = apiUri(path);
    final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    return httpUri.replace(
      scheme: wsScheme,
      queryParameters: queryParameters,
    );
  }
}
