import 'package:shared_preferences/shared_preferences.dart';
import '../constants/storage_keys.dart';

class SessionService {
  SessionService._();

  static Future<String?> getSessionToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(StorageKeys.sessionToken);
  }

  static Future<void> saveSessionToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(StorageKeys.sessionToken, token);
  }

  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(StorageKeys.sessionToken);
  }

  static Future<bool> hasSession() async {
    final token = await getSessionToken();
    return token != null && token.isNotEmpty;
  }

  static Future<String> getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    String? deviceId = prefs.getString(StorageKeys.appDeviceId);
    if (deviceId == null || deviceId.isEmpty) {
      final now = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
      deviceId = 'dev_${now}_${DateTime.now().millisecond.toRadixString(16)}';
      await prefs.setString(StorageKeys.appDeviceId, deviceId);
    }
    return deviceId;
  }
}
