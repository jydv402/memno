import 'dart:async';
import 'dart:io' show SocketException;

import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis_auth/googleapis_auth.dart' as gapis;
import 'package:material_ui/material_ui.dart';

import 'sync_auth.dart';

/// Observable sign-in ViewModel for the Settings "Sync" section and sync
/// orchestrator, wrapping the platform [SyncAuth] implementation.
///
/// Loads initial sign-in state at construction, guards overlapping operations
/// with [isBusy], and returns human-readable outcome messages from [signIn]
/// and [signOut].
final class SyncAuthViewModel extends ChangeNotifier {
  /// Starts observing [_auth] and loads the current sign-in state.
  SyncAuthViewModel(this._auth) {
    unawaited(load());
  }

  final SyncAuth _auth;
  bool _isReady = false;
  bool _isBusy = false;
  bool _isSignedIn = false;
  bool _isDisposed = false;
  Account? _account;

  /// Whether the initial [load] finished.
  bool get isReady => _isReady;

  /// Whether a sign-in or sign-out operation is currently running.
  bool get isBusy => _isBusy;

  /// Whether a Google account is currently authorized for sync.
  bool get isSignedIn => _isSignedIn;

  /// The signed-in account, or null when signed out or not yet loaded.
  Account? get account => _account;

  /// Refreshes the sign-in state from [_auth]; failures surface as signed-out.
  Future<void> load() async {
    try {
      _isSignedIn = await _auth.isSignedIn();
      _account = _isSignedIn ? await _auth.account() : null;
    } catch (e, st) {
      debugPrint('Sync sign-in state load failed: $e\n$st');
      _isSignedIn = false;
      _account = null;
    } finally {
      _isReady = true;
      _safeNotify();
    }
  }

  /// Runs the consent flow and returns a short user-facing outcome message.
  Future<String> signIn() async {
    if (_isBusy) return 'Another sign-in is already running.';
    _isBusy = true;
    _safeNotify();
    try {
      await _auth.signIn();
      _isSignedIn = true;
      _account = await _auth.account();
      return 'Signed in as ${_account?.email ?? 'your Google account'}';
    } catch (e, st) {
      debugPrint('Sync sign-in failed: $e\n$st');
      return _describe(e, fallback: 'Sign-in failed. Please try again.');
    } finally {
      _isBusy = false;
      _safeNotify();
    }
  }

  /// Revokes the sync grant and returns a short user-facing outcome message.
  Future<String> signOut() async {
    if (_isBusy) return 'Another sign-in is already running.';
    _isBusy = true;
    _safeNotify();
    try {
      await _auth.signOut();
      _isSignedIn = false;
      _account = null;
      return 'Signed out of Google';
    } catch (e, st) {
      debugPrint('Sync sign-out failed: $e\n$st');
      return _describe(e, fallback: 'Sign-out failed. Please try again.');
    } finally {
      _isBusy = false;
      _safeNotify();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  String _describe(Object error, {required String fallback}) {
    if (error is GoogleSignInException &&
        error.code == GoogleSignInExceptionCode.canceled) {
      final desc = error.description ?? '';
      if (desc.contains('Account reauth failed')) {
        return 'Google rejected sign-in (Account reauth failed). Check OAuth SHA-1 and test users.';
      }
      return 'Sign-in cancelled';
    }
    if (error is gapis.UserConsentException) {
      return 'Consent was declined';
    }
    if (error is StateError) return error.message;
    if (error is SocketException) {
      return 'No connection to Google. Check your internet.';
    }
    return fallback;
  }
}
