import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';

/// Inline image payload for multimodal Gemini notice analysis.
class GeminiImageInput {
  const GeminiImageInput({required this.bytes, required this.mimeType});

  final Uint8List bytes;
  final String mimeType;

  Map<String, dynamic> toPart() => <String, dynamic>{
    'inlineData': <String, dynamic>{
      'mimeType': mimeType,
      'data': base64Encode(bytes),
    },
  };
}

/// Result of a Gemini request or connection check.
class GeminiResponse {
  const GeminiResponse({
    required this.ok,
    required this.model,
    this.text,
    this.errorMessage,
    this.statusCode,
  });

  final bool ok;
  final String model;
  final String? text;
  final String? errorMessage;
  final int? statusCode;
}

/// Lightweight Gemini REST client supporting text, images, and structured JSON.
///
/// Uses `--dart-define-from-file` for local demos only. Never logs [apiKey].
class GeminiService {
  GeminiService({
    String? apiKey,
    String? model,
    http.Client? httpClient,
    this._timeout = const Duration(seconds: 20),
  }) : _apiKey = (apiKey ?? AppConfig.geminiApiKey).trim(),
       model = (model ?? AppConfig.geminiModel).trim().isEmpty
           ? 'gemini-2.5-flash'
           : (model ?? AppConfig.geminiModel).trim(),
       _httpClient = httpClient ?? http.Client(),
       _ownsClient = httpClient == null;

  final String _apiKey;
  final String model;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Duration _timeout;

  bool get isConfigured => _apiKey.isNotEmpty;

  /// Sends a short text prompt to verify local Gemini connectivity.
  Future<GeminiResponse> testConnection() {
    return generateNoticeContent(
      prompt:
          'Reply with "OK" followed by one short sentence confirming Notice Saathi connectivity.',
    );
  }

  /// Sends a text + optional image prompt, with optional JSON schema output.
  Future<GeminiResponse> generateNoticeContent({
    required String prompt,
    List<GeminiImageInput> images = const <GeminiImageInput>[],
    Map<String, dynamic>? responseSchema,
    String? modelOverride,
  }) async {
    final activeModel = (modelOverride ?? model).trim();
    if (!isConfigured) {
      return GeminiResponse(
        ok: false,
        model: activeModel,
        errorMessage:
            'GEMINI_API_KEY is not configured. Copy dart_defines.example.json to '
            'dart_defines.json, add your key, and run with '
            '--dart-define-from-file=dart_defines.json.',
      );
    }

    final parts = <Map<String, dynamic>>[
      <String, dynamic>{'text': prompt},
      for (final image in images) image.toPart(),
    ];

    final payload = <String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{'parts': parts},
      ],
      if (responseSchema != null)
        'generationConfig': <String, dynamic>{
          'responseMimeType': 'application/json',
          'responseSchema': responseSchema,
        },
    };

    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models/$activeModel:generateContent',
    );

    try {
      final response = await _httpClient
          .post(
            uri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'x-goog-api-key': _apiKey,
            },
            body: jsonEncode(payload),
          )
          .timeout(_timeout);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final text = _extractCandidateText(response.body);
        if (text == null || text.isEmpty) {
          return GeminiResponse(
            ok: false,
            model: activeModel,
            statusCode: response.statusCode,
            errorMessage:
                'Gemini returned HTTP ${response.statusCode} with no text candidate.',
          );
        }
        return GeminiResponse(
          ok: true,
          model: activeModel,
          statusCode: response.statusCode,
          text: text,
        );
      }

      return GeminiResponse(
        ok: false,
        model: activeModel,
        statusCode: response.statusCode,
        errorMessage: _formatHttpError(response.statusCode, response.body),
      );
    } on TimeoutException {
      return GeminiResponse(
        ok: false,
        model: activeModel,
        errorMessage:
            'Gemini request timed out after ${_timeout.inSeconds}s. Check network connectivity.',
      );
    } catch (error) {
      return GeminiResponse(
        ok: false,
        model: activeModel,
        errorMessage: 'Network or client error while calling Gemini: $error',
      );
    }
  }

  String? _extractCandidateText(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return null;
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final first = candidates.first;
    if (first is! Map<String, dynamic>) return null;
    final content = first['content'];
    if (content is! Map<String, dynamic>) return null;
    final parts = content['parts'];
    if (parts is! List) return null;

    final buffer = StringBuffer();
    for (final part in parts) {
      if (part is Map<String, dynamic> && part['text'] is String) {
        buffer.write(part['text'] as String);
      }
    }
    return buffer.toString().trim();
  }

  String _formatHttpError(int statusCode, String body) {
    String? apiMessage;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final error = decoded['error'];
        if (error is Map<String, dynamic> && error['message'] is String) {
          apiMessage = error['message'] as String;
        }
      }
    } catch (_) {
      // Ignore JSON parse errors on error body.
    }

    final hint = switch (statusCode) {
      400 => 'Invalid request or model name ($model).',
      401 || 403 => 'API key rejected or Gemini API not enabled for this key.',
      404 => 'Model "$model" was not found. Check GEMINI_MODEL.',
      429 => 'Rate limit or quota exceeded.',
      _ => 'Gemini API returned HTTP $statusCode.',
    };

    if (apiMessage != null && apiMessage.isNotEmpty) {
      return '$hint ($apiMessage)';
    }
    return hint;
  }

  void dispose() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }
}
