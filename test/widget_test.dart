import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notice_sathi/demo_notices.dart';
import 'package:notice_sathi/main.dart';
import 'package:notice_sathi/services/device_store.dart';
import 'package:notice_sathi/services/gemini_service.dart';

class MemoryStore extends DeviceStore {
  final entries = <String, String>{};
  final calendarReminders = <Map<String, Object?>>[];

  @override
  Future<void> addCalendarReminder({
    required String title,
    String? description,
    String? location,
    int? beginTimeMillis,
    int? endTimeMillis,
  }) async {
    calendarReminders.add({
      'title': title,
      'description': description,
      'location': location,
      'beginTimeMillis': beginTimeMillis,
      'endTimeMillis': endTimeMillis,
    });
  }

  @override
  Future<String?> read(String name) async => entries[name];

  @override
  Future<void> write(String name, String? value) async {
    if (value == null) {
      entries.remove(name);
    } else {
      entries[name] = value;
    }
  }

  @override
  Future<GeminiAttachment?> pickNotice() async => GeminiAttachment(
    bytes: Uint8List.fromList(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jL2QAAAAASUVORK5CYII=',
      ),
    ),
    mimeType: 'image/png',
    localId: 'test-photo',
  );
}

void main() {
  testWidgets('Only setup is shown until Gemini verifies the key', (
    tester,
  ) async {
    final store = MemoryStore()..entries['settings'] = '{"mode":"offline"}';
    final client = MockClient((request) async {
      if (request.headers['x-goog-api-key'] == 'invalid') {
        return http.Response('{"error":{"status":"PERMISSION_DENIED"}}', 403);
      }
      return http.Response(
        '{"candidates":[{"content":{"parts":[{"text":"OK"}]}}]}',
        200,
      );
    });
    await tester.pumpWidget(
      MyApp(
        store: store,
        gemini: ({required apiKey, model}) =>
            GeminiService(apiKey: apiKey, model: model, httpClient: client),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Get a key in Google AI Studio'), findsOneWidget);
    expect(find.text('Run offline'), findsNothing);
    expect(find.byTooltip('Account and sync'), findsNothing);
    expect(find.text('Saved checklists'), findsNothing);
    final field = find.byType(TextField);
    final proceed = find.text('Verify and continue');
    await tester.enterText(field, 'invalid');
    await tester.tap(proceed);
    await tester.pumpAndSettle();
    expect(find.textContaining('Gemini rejected the API key'), findsOneWidget);
    expect(store.entries['settings'], '{"mode":"offline"}');
    await tester.enterText(field, 'test-key');
    await tester.tap(proceed);
    await tester.pumpAndSettle();
    expect(find.text('Saved checklists'), findsOneWidget);
    expect(jsonDecode(store.entries['settings']!)['key'], 'test-key');

    await tester.tap(find.byTooltip('Account and sync'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue with Google'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Google sign-in needs Firebase configuration'),
      findsOneWidget,
    );
  });

  testWidgets('Appearance follows the system and persists explicit choices', (
    tester,
  ) async {
    final store = MemoryStore()
      ..entries['settings'] = '{"key":"test-key","mode":"gemini"}';
    final dispatcher = tester.platformDispatcher;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpWidget(MyApp(store: store));
    await tester.pumpAndSettle();

    Brightness brightness() =>
        Theme.of(tester.element(find.text('Saved checklists'))).brightness;

    Future<void> select(String label) async {
      await tester.tap(find.byTooltip('Appearance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    expect(brightness(), Brightness.dark);
    await select('Light');
    expect(store.entries['appearance'], 'light');
    expect(brightness(), Brightness.light);

    await select('Dark');
    expect(brightness(), Brightness.dark);
    await tester.pumpWidget(const SizedBox());
    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(MyApp(store: store));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);

    await select('System');
    expect(store.entries['appearance'], 'system');
    expect(brightness(), Brightness.light);
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
  });

  testWidgets(
    'Guest opens photo, reviews extraction, saves and reopens checklist',
    (tester) async {
      final store = MemoryStore()
        ..entries['settings'] = '{"key":"test-key","mode":"gemini"}';
      final client = MockClient((request) async {
        expect(request.headers['x-goog-api-key'], 'test-key');
        final body = jsonDecode(request.body) as Map;
        expect(
          body['contents'][0]['parts'][1]['inlineData']['mimeType'],
          'image/png',
        );
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': jsonEncode(demoOriginal.toJson())},
                  ],
                },
              },
            ],
          }),
          200,
          headers: {"content-type": "application/json; charset=utf-8"},
        );
      });
      await tester.pumpWidget(
        MyApp(
          store: store,
          gemini: ({required apiKey, model}) =>
              GeminiService(apiKey: apiKey, model: model, httpClient: client),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(String label) async {
        if (find.text(label).evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            find.text(label),
            220,
            scrollable: find.byType(Scrollable).last,
          );
        }
        await tester.ensureVisible(find.text(label).first);
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
      }

      expect(find.text('Saved checklists'), findsOneWidget);
      await tap('Add a notice');
      await tap('Choose photo');
      await tap('Read notice');
      expect(find.text(demoOriginal.deadlineLine!), findsOneWidget);
      expect(store.entries['library'], isNull);
      await tap('Save checklist');
      expect(store.entries['library'], contains('test-photo'));
      await tap('Submit student ID');
      expect(store.entries['library'], contains('"checked":true'));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MyApp(store: store));
      await tester.pumpAndSettle();
      expect(find.text(demoOriginal.title), findsOneWidget);
      expect(find.textContaining('1 of 1 done'), findsOneWidget);
    },
  );

  testWidgets('User can choose Gemini model during and after API setup', (
    tester,
  ) async {
    final store = MemoryStore();
    final requestedUrls = <String>[];
    final client = MockClient((request) async {
      requestedUrls.add(request.url.path);
      return http.Response(
        '{"candidates":[{"content":{"parts":[{"text":"OK"}]}}]}',
        200,
      );
    });
    await tester.pumpWidget(
      MyApp(
        store: store,
        gemini: ({required apiKey, model}) =>
            GeminiService(apiKey: apiKey, model: model, httpClient: client),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'test-key');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gemini 3.5 Pro (Most capable)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verify and continue'));
    await tester.pumpAndSettle();

    expect(find.text('Saved checklists'), findsOneWidget);
    expect(jsonDecode(store.entries['settings']!)['model'], 'gemini-3.5-pro');
    expect(requestedUrls.last, '/v1beta/models/gemini-3.5-pro:generateContent');

    await tester.tap(find.byTooltip('AI settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gemini 2.5 Flash').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verify and save model'));
    await tester.pumpAndSettle();

    expect(find.text('Saved checklists'), findsOneWidget);
    expect(jsonDecode(store.entries['settings']!)['model'], 'gemini-2.5-flash');
    expect(
      requestedUrls.last,
      '/v1beta/models/gemini-2.5-flash:generateContent',
    );
  });

  testWidgets('Set reminder in calendar sends notice details and deadline', (
    tester,
  ) async {
    final store = MemoryStore()
      ..entries['settings'] = '{"key":"test-key","mode":"gemini"}';
    await tester.pumpWidget(MyApp(store: store));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open demo checklist'));
    await tester.pumpAndSettle();

    final button = find.text('Set reminder in calendar');
    await tester.scrollUntilVisible(
      button,
      220,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(store.calendarReminders, hasLength(1));
    final reminder = store.calendarReminders.single;
    expect(reminder['title'], demoOriginal.title);
    expect(
      reminder['description'],
      contains('Deadline: ${demoOriginal.deadline}'),
    );
    expect(reminder['beginTimeMillis'], isNull);

    final parsed = tryParseDeadlineDate('Dec 20, 2026');
    expect(parsed, DateTime(2026, 12, 20, 9));
    expect(tryParseDeadlineDate('2026-12-25'), DateTime(2026, 12, 25, 9));
    expect(tryParseDeadlineDate('१२ मंसिर'), isNull);
  });
}
