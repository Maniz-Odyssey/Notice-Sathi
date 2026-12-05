import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Inline file payload for multimodal Gemini notice analysis.
class GeminiAttachment {
  const GeminiAttachment({
    required this.bytes,
    required this.mimeType,
    this.localId,
  });

  final Uint8List bytes;
  final String mimeType;
  final String? localId;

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

/// Lightweight Gemini REST client supporting text, attachments, and structured JSON.
///
/// Takes a user-supplied key at runtime.
class GeminiService {
  static const String defaultModel = String.fromEnvironment(
    'GEMINI_MODEL',
    defaultValue: 'gemini-3.5-flash-lite',
  );

  static const List<({String id, String label})> curatedModels = [
    (
      id: 'gemini-3.5-flash-lite',
      label: 'Gemini 3.5 Flash-Lite (Fast & light)',
    ),
    (id: 'gemini-3.5-flash', label: 'Gemini 3.5 Flash (Balanced)'),
    (id: 'gemini-3.5-pro', label: 'Gemini 3.5 Pro (Most capable)'),
    (id: 'gemini-2.5-flash', label: 'Gemini 2.5 Flash'),
    (id: 'gemini-2.5-pro', label: 'Gemini 2.5 Pro'),
  ];

  GeminiService({
    required String apiKey,
    String? model,
    http.Client? httpClient,
    this._timeout = const Duration(seconds: 20),
  }) : _apiKey = apiKey.trim(),
       model = (model != null && model.trim().isNotEmpty)
           ? model.trim()
           : defaultModel,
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
    return generateNoticeContent(prompt: 'Reply with OK.', maxOutputTokens: 32);
  }

  /// Sends a text prompt with optional attachments, with optional JSON schema output.
  Future<GeminiResponse> generateNoticeContent({
    required String prompt,
    List<GeminiAttachment> attachments = const <GeminiAttachment>[],
    Map<String, dynamic>? responseSchema,
    int maxOutputTokens = 4096,
  }) async {
    final activeModel = model;
    if (!isConfigured) {
      return GeminiResponse(
        ok: false,
        model: activeModel,
        errorMessage: 'Add a verified Gemini API key in AI settings.',
      );
    }

    final parts = <Map<String, dynamic>>[
      <String, dynamic>{'text': prompt},
      for (final attachment in attachments) attachment.toPart(),
    ];

    final payload = <String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{'parts': parts},
      ],
      'generationConfig': <String, dynamic>{
        'maxOutputTokens': maxOutputTokens,
        if (activeModel.startsWith('gemini-3') ||
            activeModel.startsWith('gemini-4'))
          'thinkingConfig': {'thinkingLevel': 'minimal'},
        if (responseSchema != null) ...{
          'responseMimeType': 'application/json',
          'responseJsonSchema': responseSchema,
        },
      },
    };

    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models/$activeModel:generateContent',
    );

    try {
      final request = http.Request('POST', uri)
        ..followRedirects = false
        ..headers.addAll({
          'Content-Type': 'application/json',
          'x-goog-api-key': _apiKey,
        })
        ..body = jsonEncode(payload);
      final response = await _httpClient
          .send(request)
          .then(http.Response.fromStream)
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
    } on FormatException {
      return GeminiResponse(
        ok: false,
        model: model,
        errorMessage: 'Gemini returned an unreadable response. Try again.',
      );
    } catch (_) {
      return GeminiResponse(
        ok: false,
        model: activeModel,
        errorMessage:
            'Could not reach Gemini. Check your connection and try again.',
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
      if (part is Map<String, dynamic> &&
          part['thought'] != true &&
          part['text'] is String) {
        buffer.write(part['text'] as String);
      }
    }
    return buffer.toString().trim();
  }

  String _formatHttpError(int statusCode, String body) {
    if (statusCode == 401 ||
        statusCode == 403 ||
        (statusCode == 400 &&
            (body.contains('API_KEY_INVALID') ||
                body.contains('API_KEY_EXPIRED')))) {
      return 'Gemini rejected the API key. Check or replace it in AI settings.';
    }
    return switch (statusCode) {
      429 => 'Gemini quota or rate limit exceeded. Try again later or check your quota.',
      408 || >= 500 => 'Gemini is temporarily unavailable. Try again shortly.',
      404 => 'The configured Gemini model is unavailable for this key.',
      _ => 'Gemini could not process the request (HTTP $statusCode).',
    };
  }

  /// Fetches available `generateContent`-capable Gemini models for this key.
  Future<({List<String> models, String? errorMessage})> listModels() async {
    if (!isConfigured) {
      return (
        models: const <String>[],
        errorMessage: 'Enter a Gemini API key first.',
      );
    }
    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models',
    );
    try {
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers.addAll({'x-goog-api-key': _apiKey});
      final response = await _httpClient
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return (
          models: const <String>[],
          errorMessage: _formatHttpError(response.statusCode, response.body),
        );
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['models'] is! List) {
        return (
          models: const <String>[],
          errorMessage: 'Gemini returned an unreadable model list.',
        );
      }
      final ids = <String>[];
      for (final entry in decoded['models'] as List) {
        if (entry is! Map<String, dynamic>) continue;
        final methods = entry['supportedGenerationMethods'];
        if (methods is! List || !methods.contains('generateContent')) continue;
        final rawName = entry['name'];
        if (rawName is! String) continue;
        final id = rawName.startsWith('models/')
            ? rawName.substring('models/'.length)
            : rawName;
        if (id.startsWith('gemini-')) ids.add(id);
      }
      return (models: ids, errorMessage: null);
    } on TimeoutException {
      return (
        models: const <String>[],
        errorMessage:
            'Gemini request timed out after ${_timeout.inSeconds}s. Check network connectivity.',
      );
    } on FormatException {
      return (
        models: const <String>[],
        errorMessage: 'Gemini returned an unreadable model list.',
      );
    } catch (_) {
      return (
        models: const <String>[],
        errorMessage:
            'Could not reach Gemini. Check your connection and try again.',
      );
    }
  }

  void dispose() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }
}
