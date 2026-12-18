import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'language_service.dart';
import 'session_service.dart';

class ApiClient {
  ApiClient._();

  // Cliente HTTP persistente reutilizable (evita abrir un socket TCP/TLS nuevo en cada petición).
  static final http.Client _client = http.Client();

  /// Extrae un mensaje de error legible de una respuesta HTTP sin filtrar trazas crudas.
  static String extractErrorMessage(
    http.Response response, {
    String fallback = 'Error en la solicitud.',
  }) {
    final body = response.body.trim();
    if (body.isEmpty) return fallback;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final msg = (decoded['error'] ?? decoded['message'] ?? '').toString().trim();
        if (msg.isNotEmpty) return msg;
      }
    } catch (_) {
      if (body.length <= 200 && !body.startsWith('<')) {
        return body;
      }
    }
    return fallback;
  }

  /// Decodifica una respuesta JSON validando que sea un objeto Map.
  static Map<String, dynamic> decodeJsonMap(http.Response response) {
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw ApiException('Respuesta JSON inválida del servidor.', statusCode: response.statusCode);
  }

  /// Construye las cabeceras estándar (idioma, Content-Type y token Bearer si aplica)
  /// eliminando la duplicación en todos los métodos HTTP.
  static Future<Map<String, String>> _buildHeaders({
    bool authenticated = false,
    bool optionalAuth = false,
    String? sessionToken,
    bool jsonContent = false,
  }) async {
    final headers = <String, String>{
      if (jsonContent) 'Content-Type': 'application/json',
      'Accept-Language': LanguageService.instance.currentLanguage,
    };

    if (authenticated || optionalAuth) {
      final token = sessionToken ?? await SessionService.getSessionToken();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      } else if (authenticated) {
        throw ApiException('No hay sesión activa.', statusCode: 401);
      }
    }

    return headers;
  }

  static Future<http.Response> _handleRequest(Future<http.Response> Function() requestFunc) async {
    try {
      final response = await requestFunc().timeout(const Duration(seconds: 30));
      if (response.statusCode == 401) {
        await SessionService.clearSession();
      }
      return response;
    } on TimeoutException {
      throw ApiException(LanguageService.instance.tr('net_timeout'));
    } on SocketException {
      throw ApiException(LanguageService.instance.tr('net_offline'));
    } catch (e) {
      if (e.toString().contains('SocketException') || e.toString().contains('ClientException')) {
        throw ApiException(LanguageService.instance.tr('net_offline'));
      } else if (e.toString().contains('TimeoutException')) {
        throw ApiException(LanguageService.instance.tr('net_timeout'));
      }
      rethrow;
    }
  }

  static Future<http.Response> post(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = false,
    bool optionalAuth = false,
    String? sessionToken,
  }) async {
    final headers = await _buildHeaders(
      authenticated: authenticated,
      optionalAuth: optionalAuth,
      sessionToken: sessionToken,
      jsonContent: true,
    );

    return _handleRequest(() => _client.post(
      AppConfig.apiUri(path),
      headers: headers,
      body: body == null ? null : jsonEncode(body),
    ));
  }

  static Future<http.Response> get(
    String path, {
    bool authenticated = false,
    bool optionalAuth = false,
    String? sessionToken,
  }) async {
    final headers = await _buildHeaders(
      authenticated: authenticated,
      optionalAuth: optionalAuth,
      sessionToken: sessionToken,
    );

    return _handleRequest(() => _client.get(AppConfig.apiUri(path), headers: headers));
  }

  static Future<http.Response> put(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = false,
    String? sessionToken,
  }) async {
    final headers = await _buildHeaders(
      authenticated: authenticated,
      sessionToken: sessionToken,
      jsonContent: true,
    );

    return _handleRequest(() => _client.put(
      AppConfig.apiUri(path),
      headers: headers,
      body: body == null ? null : jsonEncode(body),
    ));
  }

  static Future<http.Response> delete(
    String path, {
    bool authenticated = false,
    String? sessionToken,
  }) async {
    final headers = await _buildHeaders(
      authenticated: authenticated,
      sessionToken: sessionToken,
    );

    return _handleRequest(() => _client.delete(AppConfig.apiUri(path), headers: headers));
  }

  static Future<http.Response> multipartPost(
    String path, {
    required Map<String, String> fields,
    required String fileField,
    required String filePath,
    bool authenticated = false,
  }) async {
    final uri = AppConfig.apiUri(path);
    final request = http.MultipartRequest('POST', uri);
    final headers = await _buildHeaders(authenticated: authenticated);
    request.headers.addAll(headers);
    request.fields.addAll(fields);

    if (filePath.isNotEmpty) {
      request.files.add(await http.MultipartFile.fromPath(fileField, filePath));
    }

    return _handleRequest(() async {
      final streamedResponse = await _client.send(request);
      return await http.Response.fromStream(streamedResponse);
    });
  }
}

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}
