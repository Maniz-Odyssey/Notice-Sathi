import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

enum AuthActionStatus { signedIn, cancelled, unavailable, error }

class AuthActionResult {
  const AuthActionResult({
    required this.status,
    required this.message,
    this.user,
  });

  final AuthActionStatus status;
  final String message;
  final User? user;
}

class FirestoreCheckResult {
  const FirestoreCheckResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// Optional Firebase Core, Google Sign-In, and Firestore connection helper.
///
/// Guest mode remains fully functional even when FlutterFire is not yet
/// configured.
class FirebaseService {
  FirebaseService();

  bool _initialized = false;
  bool _googleSignInInitialized = false;
  String? _setupMessage;

  bool get isInitialized => _initialized;
  String? get setupMessage => _setupMessage;

  User? get currentUser =>
      _initialized ? FirebaseAuth.instance.currentUser : null;

  Stream<User?> authStateChanges() {
    if (!_initialized) {
      return Stream<User?>.value(null);
    }
    return FirebaseAuth.instance.authStateChanges();
  }

  /// Attempts to initialize Firebase. Never throws so guest mode always works.
  Future<void> initialize() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _initialized = true;
      _setupMessage = null;
    } catch (error) {
      _initialized = false;
      _setupMessage =
          'Firebase is not configured yet (guest mode active). '
          'Run `flutterfire configure`, add Android SHA-1/SHA-256 fingerprints, '
          'and enable Google Sign-In in Firebase Console. Details: $error';
    }
  }

  Future<void> _ensureGoogleSignInInitialized() async {
    if (_googleSignInInitialized) return;
    await GoogleSignIn.instance.initialize();
    _googleSignInInitialized = true;
  }

  /// Optional Google Sign-In. Cancellation returns cleanly in guest mode.
  Future<AuthActionResult> signInWithGoogle() async {
    if (!_initialized) {
      return AuthActionResult(
        status: AuthActionStatus.unavailable,
        message:
            _setupMessage ??
            'Firebase is not configured. Continuing in guest mode.',
      );
    }

    try {
      await _ensureGoogleSignInInitialized();
      if (!GoogleSignIn.instance.supportsAuthenticate()) {
        return const AuthActionResult(
          status: AuthActionStatus.unavailable,
          message:
              'Interactive Google Sign-In is not supported on this platform. '
              'Continuing in guest mode.',
        );
      }

      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        return const AuthActionResult(
          status: AuthActionStatus.error,
          message:
              'Google Sign-In did not return an ID token. Verify your Android '
              'SHA-1/SHA-256 fingerprints and OAuth client in Firebase Console.',
        );
      }

      final credential = GoogleAuthProvider.credential(idToken: idToken);
      final userCredential = await FirebaseAuth.instance.signInWithCredential(
        credential,
      );
      final user = userCredential.user;
      return AuthActionResult(
        status: AuthActionStatus.signedIn,
        user: user,
        message: 'Signed in as ${user?.email ?? user?.uid ?? 'Google user'}.',
      );
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        return const AuthActionResult(
          status: AuthActionStatus.cancelled,
          message: 'Sign-in cancelled. Continuing in guest mode.',
        );
      }
      return AuthActionResult(
        status: AuthActionStatus.error,
        message:
            'Google Sign-In failed (${error.code.name}): ${error.description ?? 'Check Firebase Console OAuth & SHA fingerprints.'}',
      );
    } on FirebaseAuthException catch (error) {
      return AuthActionResult(
        status: AuthActionStatus.error,
        message:
            'Firebase Auth error (${error.code}): ${error.message ?? 'Verify Google provider is enabled.'}',
      );
    } catch (error) {
      return AuthActionResult(
        status: AuthActionStatus.error,
        message: 'Unexpected sign-in error: $error',
      );
    }
  }

  Future<void> signOut() async {
    if (!_initialized) return;
    await FirebaseAuth.instance.signOut();
    if (_googleSignInInitialized) {
      await GoogleSignIn.instance.signOut();
    }
  }

  /// Debug-only check that writes and reads `users/{uid}/debug/connection_check`.
  Future<FirestoreCheckResult> runDebugReadWriteCheck() async {
    if (!kDebugMode) {
      return const FirestoreCheckResult(
        ok: false,
        message: 'Firestore debug check is only available in debug builds.',
      );
    }
    if (!_initialized) {
      return const FirestoreCheckResult(
        ok: false,
        message: 'Firebase is not configured yet.',
      );
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const FirestoreCheckResult(
        ok: false,
        message:
            'Sign in with Google first to test owner-only Firestore rules.',
      );
    }

    final docRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('debug')
        .doc('connection_check');

    try {
      await docRef.set(<String, dynamic>{
        'app': 'notice_sathi',
        'platform': defaultTargetPlatform.name,
        'checkedAt': FieldValue.serverTimestamp(),
      });
      final snapshot = await docRef.get();
      if (!snapshot.exists) {
        return const FirestoreCheckResult(
          ok: false,
          message:
              'Write completed, but the debug document could not be read back.',
        );
      }
      return FirestoreCheckResult(
        ok: true,
        message:
            'Firestore read/write succeeded at users/${user.uid}/debug/connection_check.',
      );
    } on FirebaseException catch (error) {
      return FirestoreCheckResult(
        ok: false,
        message:
            'Firestore check failed (${error.code}): ${error.message ?? 'Check Firestore database & rules.'}',
      );
    } catch (error) {
      return FirestoreCheckResult(
        ok: false,
        message: 'Unexpected Firestore error: $error',
      );
    }
  }
}
