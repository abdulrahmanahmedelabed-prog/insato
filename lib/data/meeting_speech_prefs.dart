// Per-meeting spoken languages and Arabic dialect (context page override of
// the Settings values), kept in the `settings` table under
// [kMeetingSpeechKeyPrefix] + meeting id as JSON
// `{"languages": "ar,en" | "any", "dialect": "egyptian"}` (absent field =
// follow Settings). No schema change.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../speech/arabic_dialects.dart';
import '../speech/language_policy.dart';
import 'database.dart';
import 'repositories.dart';
import 'secure_settings.dart' show AppSettingsData;

/// A meeting's override of the spoken languages and dialect.
class MeetingSpeechOverride {
  /// Creates an override; null fields follow Settings.
  const MeetingSpeechOverride({this.languages, this.dialect});

  /// No override.
  static const MeetingSpeechOverride none = MeetingSpeechOverride();

  /// Spoken languages (ordered; empty = any); null = Settings.
  final List<String>? languages;

  /// Dialect; null = Settings.
  final ArabicDialect? dialect;

  /// True when nothing is overridden.
  bool get isEmpty => languages == null && dialect == null;

  /// The languages to use, given [settings].
  List<String> languagesFor(AppSettingsData settings) =>
      languages ?? settings.spokenLanguages;

  /// The dialect to use, given [settings].
  ArabicDialect dialectFor(AppSettingsData settings) =>
      dialect ?? settings.dialect;

  /// JSON form.
  String encode() => jsonEncode({
    if (languages != null) 'languages': encodeSpokenLanguages(languages!),
    if (dialect != null) 'dialect': dialect!.code,
  });

  /// Parses [json]; corrupt data yields [none].
  static MeetingSpeechOverride decode(String? json) {
    if (json == null || json.isEmpty) return none;
    try {
      final v = jsonDecode(json);
      if (v is! Map) return none;
      final l = v['languages'];
      final d = v['dialect'];
      return MeetingSpeechOverride(
        languages: l is String ? parseSpokenLanguages(l) : null,
        dialect: d is String ? ArabicDialect.tryParse(d) : null,
      );
    } on FormatException {
      return none;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is MeetingSpeechOverride &&
      other.dialect == dialect &&
      (other.languages?.join(',') ?? '-') == (languages?.join(',') ?? '-');

  @override
  int get hashCode => Object.hash(dialect, languages?.join(','));
}

/// Stores [MeetingSpeechOverride]s.
class MeetingSpeechPrefs {
  /// Creates the store over [db].
  MeetingSpeechPrefs(this._db);

  final AppDatabase _db;

  static String _key(String meetingId) => '$kMeetingSpeechKeyPrefix$meetingId';

  /// The override of [meetingId] ([MeetingSpeechOverride.none] when unset).
  Future<MeetingSpeechOverride> get(String meetingId) async {
    final row = await (_db.select(_db.settings)
          ..where((s) => s.key.equals(_key(meetingId))))
        .getSingleOrNull();
    return MeetingSpeechOverride.decode(row?.value);
  }

  /// Stores [o] for [meetingId] (an empty override removes the row).
  Future<void> set(String meetingId, MeetingSpeechOverride o) async {
    if (o.isEmpty) {
      await (_db.delete(_db.settings)
            ..where((s) => s.key.equals(_key(meetingId))))
          .go();
      return;
    }
    await _db.into(_db.settings).insertOnConflictUpdate(
      SettingsCompanion.insert(key: _key(meetingId), value: o.encode()),
    );
  }
}

/// The [MeetingSpeechPrefs] over [databaseProvider].
final meetingSpeechPrefsProvider = Provider<MeetingSpeechPrefs>(
  (ref) => MeetingSpeechPrefs(ref.watch(databaseProvider)),
);
