import 'dart:convert';
import '../models/trivia_models.dart';
import 'api_client.dart';

/// Estado actual de vidas y acceso PRO del usuario en Trivia.
class TriviaStatus {
  final int triviaLives;
  final int maxDailyLives;
  final int nextRechargeSeconds;
  final int rechargeHours;
  final bool hasActivePass;

  const TriviaStatus({
    required this.triviaLives,
    required this.maxDailyLives,
    required this.nextRechargeSeconds,
    required this.rechargeHours,
    required this.hasActivePass,
  });

  factory TriviaStatus.fromJson(
    Map<String, dynamic> data, {
    int fallbackLives = 3,
    int fallbackMaxLives = 3,
    int fallbackNextRecharge = 0,
    int? fallbackRechargeHours,
    bool fallbackHasPass = false,
  }) {
    final hasPass = data.containsKey('has_active_pass')
        ? data['has_active_pass'] == true
        : fallbackHasPass;
    final defaultHours = hasPass ? 0 : 24;
    return TriviaStatus(
      triviaLives: (data['trivia_lives'] as num?)?.toInt() ?? fallbackLives,
      maxDailyLives: (data['max_daily_lives'] as num?)?.toInt() ?? fallbackMaxLives,
      nextRechargeSeconds:
          (data['next_recharge_seconds'] as num?)?.toInt() ?? fallbackNextRecharge,
      rechargeHours: (data['recharge_hours'] as num?)?.toInt() ??
          fallbackRechargeHours ??
          defaultHours,
      hasActivePass: hasPass,
    );
  }
}

/// Respuesta al pedir la siguiente pregunta de Trivia.
class TriviaQuestionResponse {
  final TriviaStatus status;
  final bool completedAll;
  final String completionMessage;
  final TriviaQuestion? question;

  const TriviaQuestionResponse({
    required this.status,
    required this.completedAll,
    required this.completionMessage,
    this.question,
  });
}

/// Resultado al enviar una respuesta de Trivia.
class TriviaAnswerResult {
  final bool isCorrect;
  final bool noLives;
  final String? correctAnswer;
  final String? explanation;
  final TriviaStatus status;

  const TriviaAnswerResult({
    required this.isCorrect,
    required this.noLives,
    required this.status,
    this.correctAnswer,
    this.explanation,
  });
}

/// Servicio centralizado POO para toda la comunicación HTTP de Trivia Invocador.
/// Reutilizado por `SimulatorHubScreen` (Games) y `TriviaScreen`.
class TriviaService {
  TriviaService._();

  static Future<TriviaStatus?> fetchStatus() async {
    final res = await ApiClient.get('/trivia/status', authenticated: true);
    if (res.statusCode != 200) return null;
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return TriviaStatus.fromJson(data);
  }

  static Future<TriviaQuestionResponse?> fetchNextQuestion({
    required String category,
    required TriviaStatus currentStatus,
  }) async {
    final res = await ApiClient.get(
      '/trivia/question?category=$category',
      authenticated: true,
    );
    if (res.statusCode != 200) {
      throw TriviaApiException(
        'No se pudo cargar la pregunta. Código ${res.statusCode}',
        statusCode: res.statusCode,
      );
    }

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final updatedStatus = TriviaStatus.fromJson(
      data,
      fallbackLives: currentStatus.triviaLives,
      fallbackMaxLives: currentStatus.maxDailyLives,
      fallbackNextRecharge: currentStatus.nextRechargeSeconds,
      fallbackRechargeHours: currentStatus.rechargeHours,
      fallbackHasPass: currentStatus.hasActivePass,
    );

    final completedAll = data['completed_all'] == true;
    return TriviaQuestionResponse(
      status: updatedStatus,
      completedAll: completedAll,
      completionMessage: (data['message'] ??
              '¡Has completado todas las preguntas de esta modalidad!')
          .toString(),
      question: completedAll
          ? null
          : TriviaQuestion.fromJson(data, fallbackCategory: category),
    );
  }

  static Future<TriviaAnswerResult> submitAnswer({
    required String questionId,
    required String userAnswer,
    required TriviaStatus currentStatus,
  }) async {
    final res = await ApiClient.post(
      '/trivia/answer',
      authenticated: true,
      body: {
        'question_id': questionId,
        'user_answer': userAnswer,
      },
    );

    if (res.statusCode == 200) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final updatedStatus = TriviaStatus.fromJson(
        data,
        fallbackLives: currentStatus.triviaLives,
        fallbackMaxLives: currentStatus.maxDailyLives,
        fallbackNextRecharge: currentStatus.nextRechargeSeconds,
        fallbackRechargeHours: currentStatus.rechargeHours,
        fallbackHasPass: currentStatus.hasActivePass,
      );
      final expl = (data['explanation'] ?? '').toString().trim();
      return TriviaAnswerResult(
        isCorrect: data['is_correct'] == true,
        noLives: false,
        correctAnswer: data['correct_answer']?.toString(),
        explanation: expl.isNotEmpty ? expl : null,
        status: updatedStatus,
      );
    }

    if (res.statusCode == 403) {
      TriviaStatus updatedStatus = currentStatus;
      try {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        updatedStatus = TriviaStatus.fromJson(
          data,
          fallbackLives: 0,
          fallbackMaxLives: currentStatus.maxDailyLives,
          fallbackNextRecharge: currentStatus.nextRechargeSeconds,
          fallbackRechargeHours: currentStatus.rechargeHours,
          fallbackHasPass: currentStatus.hasActivePass,
        );
      } catch (_) {}
      return TriviaAnswerResult(
        isCorrect: false,
        noLives: true,
        status: updatedStatus,
      );
    }

    throw TriviaApiException(
      'Error validando respuesta.',
      statusCode: res.statusCode,
    );
  }

  static Future<bool> resetCategoryProgress(String category) async {
    final res = await ApiClient.delete(
      '/trivia/progress/reset?category=$category',
      authenticated: true,
    );
    return res.statusCode == 200;
  }
}

class TriviaApiException implements Exception {
  final String message;
  final int? statusCode;

  const TriviaApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}
