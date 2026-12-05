/// Compile-time configuration loaded via `--dart-define-from-file`.
///
/// SECURITY NOTE:
/// `--dart-define` / `--dart-define-from-file` values are compiled directly into
/// the Flutter app binary. Use `dart_defines.json` ONLY for local demos and
/// development. A distributed/production build MUST route Gemini requests
/// through a server-side proxy so API keys are never embedded in client apps.
class AppConfig {
  const AppConfig._();

  static const String geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');

  static const String geminiModel = String.fromEnvironment(
    'GEMINI_MODEL',
    defaultValue: 'gemini-2.5-flash',
  );

  static bool get hasGeminiApiKey => geminiApiKey.trim().isNotEmpty;
}
