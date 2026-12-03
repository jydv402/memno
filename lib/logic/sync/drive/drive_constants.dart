/// Google Drive v3 API constants for the hidden `appDataFolder` sync file.
final class DriveConstants {
  const DriveConstants._();

  /// Base URL for Drive v3 metadata and media reads.
  static const String filesApiBase =
      'https://www.googleapis.com/drive/v3/files';

  /// Base URL for Drive v3 multipart and media uploads.
  static const String uploadApiBase =
      'https://www.googleapis.com/upload/drive/v3/files';

  /// Single sync document file name stored in [appDataSpace].
  static const String syncFileName = 'memno.sync.json';

  /// Hidden per-app Drive space matching the `drive.appdata` scope.
  static const String appDataSpace = 'appDataFolder';

  /// Field mask requested on file metadata responses.
  static const String fileFields = 'id,modifiedTime,version';
}
