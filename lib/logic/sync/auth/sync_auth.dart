import 'package:googleapis_auth/googleapis_auth.dart';
import 'package:meta/meta.dart';

/// The Google Drive scope requested for sync; non-sensitive, app-data only.
const List<String> syncScopes = [
  'https://www.googleapis.com/auth/drive.appdata',
];

/// The signed-in Google identity, shown in Settings and used to namespace sync
/// cursors per account.
@immutable
final class Account {
  /// Stable Google account ID.
  final String id;

  /// Email address.
  final String email;

  /// Creates an account record.
  const Account({required this.id, required this.email});

  @override
  bool operator ==(Object other) =>
      other is Account && other.id == id && other.email == email;

  @override
  int get hashCode => Object.hash(id, email);
}

/// Sign-in contract; one implementation per platform, both ending in the
/// same [AuthClient] the Drive layer consumes.
abstract interface class SyncAuth {
  /// Whether a Google account is already authorized for [syncScopes].
  Future<bool> isSignedIn();

  /// The signed-in account, or null when signed out.
  Future<Account?> account();

  /// An auto-refreshing client authorized for [syncScopes]; throws when
  /// signed out — call [signIn] first.
  Future<AuthClient> client();

  /// Clears any cached access client/authorization so the next [client] call
  /// obtains fresh credentials after a `401 Unauthorized` response.
  Future<void> invalidateClient();

  /// Runs the platform consent flow (silent first, interactive fallback).
  Future<void> signIn();

  /// Revokes the grant and deletes any stored token.
  Future<void> signOut();
}
