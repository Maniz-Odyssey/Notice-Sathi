# Notice Saathi

Flutter app that turns campus notices into checklists, compares revisions, and offers optional account sync.

## Local Run Commands

Run in guest mode without any API key or Firebase setup:

```bash
flutter pub get
flutter run
```

Run with a local Gemini API key for development/demo:

```bash
cp dart_defines.example.json dart_defines.json
# Edit dart_defines.json with your local GEMINI_API_KEY
flutter run --dart-define-from-file=dart_defines.json
```

> **Security note:** `--dart-define-from-file` compiles values into the app binary and is only for local demos. A distributed/production release must proxy Gemini requests through a server-side backend so API keys are never shipped in client binaries.

## Remaining Firebase & Google Sign-In Setup

1. Install and run FlutterFire CLI to generate `lib/firebase_options.dart` and `android/app/google-services.json`:
   ```bash
   dart pub global activate flutterfire_cli
   flutterfire configure
   ```
   `android/app/build.gradle.kts` automatically applies `com.google.gms.google-services` once `android/app/google-services.json` is present.
2. Register your Android debug signing fingerprints (SHA-1 and SHA-256) in **Firebase Console → Project settings → Your apps (Android)**:
   ```bash
   cd android && ./gradlew signingReport
   ```
3. In **Firebase Console → Authentication → Sign-in method**, enable **Google**.
4. In **Firebase Console → Firestore Database**, create a database and later deploy `firestore.rules` (which restricts `users/{uid}/notices/{noticeId}` and `users/{uid}/debug/{docId}` to the authenticated owner).

## Verify Commands

```bash
flutter analyze
flutter test
flutter build apk --debug
```
