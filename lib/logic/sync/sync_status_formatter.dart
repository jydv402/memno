import 'models/sync_status.dart';

/// Pure-Dart formatter producing concise status labels and relative sync times
/// shared across mobile and desktop UI surfaces.
final class SyncStatusFormatter {
  const SyncStatusFormatter._();

  /// Returns a short user-facing description of [status] relative to [nowUtc].
  static String describe(SyncStatus status, {required DateTime nowUtc}) {
    return switch (status) {
      SyncIdle(:final lastSyncedAtUtc) =>
        lastSyncedAtUtc == null
            ? 'Ready to sync'
            : 'Last synced ${formatRelativeTime(lastSyncedAtUtc, nowUtc: nowUtc)}',
      SyncInProgress(:final phase) => '$phase…',
      SyncSucceeded(:final syncedAtUtc) =>
        'Synced ${formatRelativeTime(syncedAtUtc, nowUtc: nowUtc)}',
      SyncFailed(:final failure) => failure.userMessage,
    };
  }

  /// Formats [timestampUtc] relative to [nowUtc] in plain English.
  static String formatRelativeTime(
    DateTime timestampUtc, {
    required DateTime nowUtc,
  }) {
    final diff = nowUtc.difference(timestampUtc.toUtc());
    if (diff.inSeconds < 45) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
