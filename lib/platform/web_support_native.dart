// Native side of web_support.dart: nothing to prepare.

/// No-op on Android, iOS and Windows.
Future<void> initPlatformStorage() async {}

/// Always 0 on native platforms.
int get webStoredFileBytes => 0;
