/// Central API configuration for the Flutter app.
///
/// Override at build time:
///   flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8080
///   flutter build apk --release --dart-define=API_BASE_URL=https://api.tudominio.com
class AppConfig {
  AppConfig._();

  /// Feature flags de lanzamiento.
  /// Cambiar a `true` cuando cada módulo esté listo para producción.
  static const bool enableCoachChat = false;
  static const bool enablePaymentPlans = true;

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


  static String get apiBaseUrl => _apiBaseUrl.replaceAll(RegExp(r'/+$'), '');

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
