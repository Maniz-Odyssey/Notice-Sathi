import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notice_sathi/services/gemini_service.dart';
import 'package:notice_sathi/services/notice_engine.dart';

void main() {
  test('Rejects malformed and duplicate tasks before review', () {
    for (final response in [
      '{"title":"Demo data","tasks":[42]}',
      '{"title":"","tasks":["Bring ID"]}',
      '{"title":"Demo data","tasks":["Bring ID"," bring  id "]}',
    ]) {
      expect(() => NoticeDraft.decode(response), throwsFormatException);
    }
  });

  test('Gemma-style fenced JSON can pass the shared validator', () {
    final draft = NoticeDraft.decode(
      '${String.fromCharCode(96) * 3}json\n'
      '{"title":"Demo data","tasks":["Bring ID"]}\n'
      '${String.fromCharCode(96) * 3}',
    );
    expect(draft.tasks, ['Bring ID']);
  });

  test(
    'Gemini distinguishes quota and network failures without echoing errors',
    () async {
      const secret = 'test-key';
      final quota = GeminiService(
        apiKey: secret,
        httpClient: MockClient((_) async => http.Response(secret, 429)),
      );
      final network = GeminiService(
        apiKey: secret,
        httpClient: MockClient((_) async => throw http.ClientException(secret)),
      );
      final quotaError = (await quota.testConnection()).errorMessage!;
      final networkError = (await network.testConnection()).errorMessage!;
      expect(quotaError, contains('quota'));
      expect(networkError, contains('connection'));
      expect(quotaError + networkError, isNot(contains(secret)));
    },
  );
}
