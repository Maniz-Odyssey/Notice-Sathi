# Notice Saathi

Notice Saathi turns Nepali, English and mixed-language campus notices into checklists. After Gemini setup, it opens in guest mode and stores accepted notices, progress and revision history on Android.

## Run

```sh
flutter pub get
flutter run
```

On first launch, open Google AI Studio from the setup screen, create a personal Gemini API key, and tap **Verify and continue**. Android Keystore encrypts it, and the app keeps it out of notice exports and sync. For debug development with a local key:

```sh
cp dart_defines.example.json dart_defines.json
# Set GEMINI_API_KEY and optionally GEMINI_MODEL in this ignored file.
flutter run --debug --dart-define-from-file=dart_defines.json
```

In debug builds the supplied key pre-fills setup, where you can verify and save it. Build distribution APKs without the defines file. For a distributed service with an app-owned Gemini credential, put the credential on an authenticated, rate-limited server proxy. This workspace has no such proxy. Gemini receives the selected photo or PDF when you read a notice.

**Run offline** downloads Gemma 3 1B IT Q4 (584 MB) and checks its checksum and local inference before enabling the mode. It uses LiteRT-LM on ARM64 Android and accepts pasted text. Photos, PDF links and OCR are unavailable offline.

## 60-second demo

1. Open the guest home and tap **Open demo checklist**.
2. Tick **Submit student ID**. Read the original source line beside **१२ मंसिर**.
3. Tap **Check for updates**, then **Check mismatched demo**. Confirm the checklist stays intact.
4. Return to the update choices, tap **Check demo revision**, then **Apply changes**. The deadline moves to **१५ मंसिर** and the new payment receipt is unchecked.
5. Open **Revision history** to see the earlier checked state. Use **Share update** to open Android’s share sheet.

After Gemini setup, the demo uses bundled fixtures and runs without a network connection or a Firebase account.

## Optional Firebase sync

1. Create or select a Firebase project. Register Android application `com.example.notice_sathi`. Put its `google-services.json` in `android/app/`.
2. Run `cd android && ./gradlew signingReport`. Register the debug and distribution signing fingerprints in Firebase, enable the Google provider in Authentication, and download a fresh `google-services.json`.
3. Create a Firestore database. With Firebase CLI authenticated to the correct project, run `firebase deploy --only firestore:rules --project YOUR_PROJECT_ID` from the repo root.
4. Rebuild the APK and use **Account & sync → Continue with Google**. Local guest notices move into the signed-in profile with stable IDs. Raw photos and demo records stay on the device.

[Firebase Flutter Google sign-in](https://firebase.google.com/docs/auth/flutter/federated-auth) · [Firestore transactions](https://firebase.google.com/docs/firestore/manage-data/transactions)

## Verify

```sh
dart format lib test
flutter analyze
flutter test
flutter build apk --debug
```
