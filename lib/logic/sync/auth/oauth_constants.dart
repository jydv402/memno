import 'package:flutter_dotenv/flutter_dotenv.dart';

/// OAuth client id of the console "Web" client, passed to the Android
/// sign-in plugin as its server client id (Credential Manager mints the
/// id token against it; the Android client id cannot fill this role).
/// Empty when `.env` is absent or does not set `MEMNO_WEB_CLIENT_ID`.
String get memnoWebClientId => dotenv.maybeGet('MEMNO_WEB_CLIENT_ID') ?? '';

/// OAuth client id for the Android client; matched by package name + SHA-1
/// at sign-in time, so it is informational only. Empty when `.env` is
/// absent or does not set `MEMNO_ANDROID_CLIENT_ID`.
String get memnoAndroidClientId =>
    dotenv.maybeGet('MEMNO_ANDROID_CLIENT_ID') ?? '';

/// OAuth client id for the Windows "Desktop app" client; empty when `.env`
/// is absent or does not set `MEMNO_DESKTOP_CLIENT_ID`.
String get memnoDesktopClientId =>
    dotenv.maybeGet('MEMNO_DESKTOP_CLIENT_ID') ?? '';

/// OAuth client secret for the Windows "Desktop app" client; not
/// confidential for installed apps (Google's stance), kept out of the
/// source tree. Empty when `.env` does not set `MEMNO_DESKTOP_CLIENT_SECRET`.
String get memnoDesktopClientSecret =>
    dotenv.maybeGet('MEMNO_DESKTOP_CLIENT_SECRET') ?? '';
