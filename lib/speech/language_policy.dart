// Language handling of speech recognition (v1.2 field test: an Arabic-only
// meeting with the language on "automatic" came out partly as English text
// — Whisper's per-segment language detection flips to English on short,
// noisy segments and then hallucinates — and Arabic text was labelled
// «الإنجليزية»).
//
// * [dominantScript] / [resolveSegmentLanguage]: the label of a segment
//   follows the script of its text (Arabic-script text is never labelled
//   English) and otherwise the language actually used for decoding.
// * [isForeignScriptOutput]: Latin-only output while decoding Arabic is a
//   hallucination / transliteration, kept as unintelligible speech (audio
//   kept, eligible for re-transcription).
// * [LanguageLock]: in "multiple languages" mode the meeting language is
//   detected once over the first ~20–30 s of speech and locked; it only
//   switches when a long (≥ 4 s) segment is confidently detected as another
//   language twice in a row.
//
// Pure Dart, unit-tested.

import 'dart:math' as math;
import 'dart:typed_data';

import '../core/models.dart';

/// Writing system of a text.
enum TextScript {
  /// No letters.
  none,

  /// Arabic script (Arabic, Persian, Urdu, …).
  arabic,

  /// Latin script.
  latin,

  /// Any other script (CJK, Cyrillic, …).
  other,
}

bool _isArabicLetter(int c) =>
    (c >= 0x0620 && c <= 0x064A) ||
    (c >= 0x066E && c <= 0x06D3) ||
    (c >= 0x06FA && c <= 0x06FF) ||
    (c >= 0x0750 && c <= 0x077F) ||
    (c >= 0x08A0 && c <= 0x08FF) ||
    (c >= 0xFB50 && c <= 0xFDFF) ||
    (c >= 0xFE70 && c <= 0xFEFF);

bool _isLatinLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0x24F && c != 0xD7 && c != 0xF7);

final RegExp _letter = RegExp(r'\p{L}', unicode: true);

/// Letter counts of [text] by script.
({int arabic, int latin, int other}) scriptCounts(String text) {
  var a = 0, l = 0, o = 0;
  for (final r in text.runes) {
    if (_isArabicLetter(r)) {
      a++;
    } else if (_isLatinLetter(r)) {
      l++;
    } else if (_letter.hasMatch(String.fromCharCode(r))) {
      o++;
    }
  }
  return (arabic: a, latin: l, other: o);
}

/// The script holding most letters of [text] ([TextScript.none] without
/// letters). Arabic wins ties with Latin (an Arabic sentence with an English
/// term is still Arabic).
TextScript dominantScript(String text) {
  final c = scriptCounts(text);
  if (c.arabic == 0 && c.latin == 0 && c.other == 0) return TextScript.none;
  if (c.arabic >= c.latin && c.arabic >= c.other) return TextScript.arabic;
  if (c.latin >= c.other) return TextScript.latin;
  return TextScript.other;
}

/// Languages written in Arabic script.
const Set<String> kArabicScriptLanguages = {
  'ar', 'fa', 'ur', 'ps', 'ku', 'sd', 'ug', 'ckb',
};

/// Languages written in Latin script (the ones Whisper commonly reports).
const Set<String> kLatinScriptLanguages = {
  'en', 'fr', 'es', 'de', 'it', 'pt', 'nl', 'tr', 'id', 'ms', 'sw', 'pl',
  'ro', 'sv', 'da', 'no', 'nn', 'fi', 'cs', 'sk', 'hu', 'hr', 'sl', 'lt',
  'lv', 'et', 'tl', 'vi', 'ca', 'eu', 'gl', 'cy', 'ga', 'is', 'mt', 'sq',
  'af', 'az', 'uz', 'so', 'ha', 'yo', 'jw', 'su', 'la', 'haw', 'mi', 'ln',
};

String? _primary(String? code) {
  final c = code?.trim().toLowerCase();
  if (c == null || c.isEmpty) return null;
  final p = c.split(RegExp('[-_]')).first;
  return RegExp(r'^[a-z]{2,3}$').hasMatch(p) ? p : null;
}

/// Script a language is normally written in, or null when unknown.
TextScript? scriptOfLanguage(String? code) {
  final p = _primary(code);
  if (p == null) return null;
  if (kArabicScriptLanguages.contains(p)) return TextScript.arabic;
  if (kLatinScriptLanguages.contains(p)) return TextScript.latin;
  return TextScript.other;
}

/// The language label of a recognised segment.
///
/// [reported] is what the recogniser says it detected, [decodedWith] the
/// language that was forced for decoding (null = auto-detect). The script
/// of [text] decides when it contradicts them:
///
/// * Arabic-script text → [reported] / [decodedWith] when that is an
///   Arabic-script language, else `ar` (never `en`);
/// * Latin-script text → [reported] / [decodedWith] when Latin-script,
///   else `en`… unless the decoding language was forced, which then stays
///   (the text is a transliteration of it, see [isForeignScriptOutput]);
/// * no letters → [decodedWith] ?? [reported].
///
/// Returns a lower-case primary subtag, or null when nothing is known.
String? resolveSegmentLanguage({
  String? reported,
  String? decodedWith,
  required String text,
}) {
  final rep = _primary(reported);
  final dec = _primary(decodedWith);
  final script = dominantScript(text);
  switch (script) {
    case TextScript.none:
      return dec ?? rep;
    case TextScript.arabic:
      for (final c in [rep, dec]) {
        if (c != null && kArabicScriptLanguages.contains(c)) return c;
      }
      return 'ar';
    case TextScript.latin:
      if (dec != null) return dec;
      if (rep != null && scriptOfLanguage(rep) == TextScript.latin) return rep;
      return rep == null ? null : 'en';
    case TextScript.other:
      if (dec != null) return dec;
      if (rep != null && scriptOfLanguage(rep) == TextScript.other) return rep;
      return rep;
  }
}

/// True when [text] has letters but none in the script of
/// [decodingLanguage] although that language was forced, e.g. Latin-only
/// output («Leash na fasta», «I don't know what I'm saying.») while
/// decoding Arabic: a transliteration or an English hallucination, never a
/// usable Arabic transcript. Only Arabic is checked (the app's field
/// language); other languages return false.
bool isForeignScriptOutput({
  required String text,
  required String? decodingLanguage,
}) {
  if (_primary(decodingLanguage) != 'ar') return false;
  final c = scriptCounts(text);
  return c.arabic == 0 && (c.latin + c.other) > 0;
}

// ---------------------------------------------------------------------------
// Language lock (multiple-languages mode)
// ---------------------------------------------------------------------------

/// What to do with the auto-detected result of a long segment once the
/// meeting language is locked.
enum LockDecision {
  /// The detection agrees with the lock: use the result as it is.
  accept,

  /// The detection repeated confidently: the lock switched to it; use the
  /// result as it is.
  switched,

  /// The detection disagrees (not yet confirmed): decode the segment again
  /// with the locked language.
  redecode,
}

/// The meeting language of "multiple languages" mode (see the file
/// comment). Not thread-safe; one instance per meeting.
class LanguageLock {
  /// Creates an unlocked lock.
  LanguageLock({
    this.fallback = 'ar',
    this.minSwitchMs = 4000,
    this.switchRepeats = 2,
    this.minSwitchWords = 3,
    this.minConfidence = 0.5,
  });

  /// Language locked when detection yields nothing usable.
  final String fallback;

  /// Shortest segment whose detection may switch the lock.
  final int minSwitchMs;

  /// Consecutive confident detections of the same other language needed to
  /// switch.
  final int switchRepeats;

  /// Words a detection's text needs to count as confident.
  final int minSwitchWords;

  /// Lowest engine confidence (when reported) of a confident detection.
  final double minConfidence;

  String? _locked;
  String? _candidate;
  int _candidateCount = 0;

  /// The locked language (null before [lockFrom]).
  String? get locked => _locked;

  /// True once locked.
  bool get isLocked => _locked != null;

  /// Locks the language detected over the first speech of the meeting
  /// ([reported] by the engine, checked against the script of [text]);
  /// [fallback] when nothing is known. Returns the locked language.
  String lockFrom({String? reported, String text = ''}) {
    final lang = resolveSegmentLanguage(reported: reported, text: text);
    _locked = lang ?? fallback;
    _candidate = null;
    _candidateCount = 0;
    return _locked!;
  }

  /// Forces [language] (tests, or a user choice).
  void force(String language) {
    _locked = _primary(language) ?? fallback;
    _candidate = null;
    _candidateCount = 0;
  }

  /// True when a segment of [durationMs] is decoded with auto-detection
  /// (to give it a chance to switch the lock) rather than with the lock.
  bool detectsOn(int durationMs) => isLocked && durationMs >= minSwitchMs;

  /// True when [language] detected for [text] (engine [confidence], when
  /// reported) is trustworthy enough to count towards a switch.
  bool isConfident(String language, String text, double? confidence) {
    if (confidence != null && confidence < minConfidence) return false;
    final words =
        text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    if (words < minSwitchWords) return false;
    final expected = scriptOfLanguage(language);
    return expected != null && expected == dominantScript(text);
  }

  /// Records the auto-detected result of a segment of [durationMs] and
  /// decides how to use it (see [LockDecision]).
  LockDecision observe({
    required int durationMs,
    String? reported,
    required String text,
    double? confidence,
  }) {
    final locked = _locked;
    if (locked == null) {
      lockFrom(reported: reported, text: text);
      return LockDecision.accept;
    }
    final lang = resolveSegmentLanguage(reported: reported, text: text);
    if (lang == null || lang == locked) {
      _candidate = null;
      _candidateCount = 0;
      // No text or the same language: the auto-detected decode is as good
      // as a locked one.
      return lang == null && text.trim().isNotEmpty
          ? LockDecision.redecode
          : LockDecision.accept;
    }
    if (durationMs < minSwitchMs || !isConfident(lang, text, confidence)) {
      _candidate = null;
      _candidateCount = 0;
      return LockDecision.redecode;
    }
    if (_candidate == lang) {
      _candidateCount++;
    } else {
      _candidate = lang;
      _candidateCount = 1;
    }
    if (_candidateCount >= switchRepeats) {
      _locked = lang;
      _candidate = null;
      _candidateCount = 0;
      return LockDecision.switched;
    }
    return LockDecision.redecode;
  }

  /// Records the result of decoding a disputed segment again with the
  /// locked language ([LockDecision.redecode]). When that produced usable
  /// text in the locked language's script, the speech was in the locked
  /// language after all (Whisper's detection flipped on noise, as in the
  /// field test where Arabic speech was "detected" as English): the pending
  /// switch candidate is dropped.
  void confirmLocked(String text) {
    final locked = _locked;
    if (locked == null || _candidate == null) return;
    final words =
        text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    if (words >= minSwitchWords &&
        dominantScript(text) == scriptOfLanguage(locked)) {
      _candidate = null;
      _candidateCount = 0;
    }
  }
}

/// Concatenates the audio of [segments] (in order) into one detection
/// sample of at most [maxMs], with [gapMs] of silence between segments.
/// The result's index is -1 and it starts at the first segment.
SpeechSegment concatenateForDetection(
  List<SpeechSegment> segments, {
  int maxMs = 30000,
  int gapMs = 300,
}) {
  final maxSamples = maxMs * kSampleRate ~/ 1000;
  final gap = gapMs * kSampleRate ~/ 1000;
  var total = 0;
  for (final s in segments) {
    if (total >= maxSamples) break;
    total += (total == 0 ? 0 : gap) + s.samples.length;
  }
  total = total > maxSamples ? maxSamples : total;
  final out = Float32List(total);
  var pos = 0;
  for (final s in segments) {
    if (pos >= total) break;
    if (pos > 0) pos += gap;
    if (pos >= total) break;
    final n = (total - pos) < s.samples.length ? total - pos : s.samples.length;
    out.setRange(pos, pos + n, s.samples);
    pos += n;
  }
  return SpeechSegment(
    index: -1,
    startMs: segments.isEmpty ? 0 : segments.first.startMs,
    samples: out,
  );
}

// ---------------------------------------------------------------------------
// Spoken-language set (owner decision: the meeting languages are chosen
// explicitly, first = primary; "any language" disables the restriction)
// ---------------------------------------------------------------------------

/// Stored value of "any language" in the spoken-languages setting.
const String kAnyLanguage = 'any';

/// Parses a stored spoken-languages value (`ar,en`, or [kAnyLanguage]):
/// ordered, deduplicated ISO-639 primary subtags; empty = any language.
/// Null for a missing / unusable value.
List<String>? parseSpokenLanguages(String? raw) {
  final t = raw?.trim().toLowerCase();
  if (t == null || t.isEmpty) return null;
  if (t == kAnyLanguage || t == 'auto' || t == '*') return const [];
  final out = <String>[];
  for (final part in t.split(RegExp(r'[,;\s]+'))) {
    final p = _primary(part);
    if (p != null && !out.contains(p)) out.add(p);
  }
  return out.isEmpty ? null : List.unmodifiable(out);
}

/// Stored form of [languages] (see [parseSpokenLanguages]).
String encodeSpokenLanguages(List<String> languages) {
  final norm = <String>[];
  for (final l in languages) {
    final p = _primary(l);
    if (p != null && !norm.contains(p)) norm.add(p);
  }
  return norm.isEmpty ? kAnyLanguage : norm.join(',');
}

/// How plausible a recognised [text] is as speech in [language] lasting
/// [durationMs]: 0 = unusable (empty, rejected, wrong script, Latin output
/// for Arabic, far too much text for the audio); otherwise 1 plus a bonus
/// for engine confidence and for a few words of substance (max 2.5).
double scoreTranscript(
  AsrResult r, {
  required String language,
  required int durationMs,
}) {
  final text = r.text.trim();
  if (text.isEmpty || r.rejection != null) return 0;
  final expected = scriptOfLanguage(language);
  final script = dominantScript(text);
  if (script == TextScript.none) return 0;
  if (expected != null && expected != script) return 0;
  if (isForeignScriptOutput(text: text, decodingLanguage: language)) return 0;
  final seconds = math.max(0.5, durationMs / 1000);
  // Fast speech is ~15–20 characters per second; far more is a
  // hallucination loop.
  if (text.length / seconds > 30) return 0.1;
  final conf = r.confidence;
  if (conf != null && conf < 0.3) return 0.2;
  final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  return 1 + (conf ?? 0.5) + math.min(words, 10) / 20;
}

/// Verdict on the auto-detected decode of a segment in restricted mode.
class RestrictVerdict {
  const RestrictVerdict._(this.accepted, this.language, this.retry);

  /// Use the auto-detected result as it is ([language] is its label).
  const RestrictVerdict.accept(String language) : this._(true, language, const []);

  /// Decode again, forced to these languages in order, and keep the best.
  const RestrictVerdict.retry(List<String> order) : this._(false, null, order);

  /// True when the auto-detected result is kept.
  final bool accepted;

  /// Label of an accepted result.
  final String? language;

  /// Languages to force, in order (empty when accepted).
  final List<String> retry;
}

/// Restrict-and-retry policy of a meeting with several spoken languages
/// (the "several selected" behaviour): Whisper detects the language of each
/// segment, but a detection outside [allowed], with low confidence, or
/// whose text contradicts the language's script (e.g. Latin output for
/// Arabic) is decoded again forced to the preferred language — the
/// language of the previous segments when it is allowed, else the primary
/// one — and then to the other allowed languages; the result that passes
/// the script / length / hallucination checks best wins ([scoreTranscript]).
/// Short, ambiguous segments prefer the previous language.
class LanguageRestriction {
  /// Creates the policy for [allowed] (ordered, first = primary; at least
  /// one language).
  LanguageRestriction(List<String> allowed, {this.ambiguousMs = 2000})
    : allowed = List.unmodifiable([
        for (final l in allowed)
          if (_primary(l) != null) _primary(l)!,
      ]) {
    if (this.allowed.isEmpty) {
      throw ArgumentError.value(allowed, 'allowed', 'must not be empty');
    }
  }

  /// Allowed languages, first = primary.
  final List<String> allowed;

  /// Segments shorter than this are ambiguous: a detected language other
  /// than the preferred one is checked against a decode in the preferred
  /// language first.
  final int ambiguousMs;

  String? _previous;

  /// Primary language.
  String get primary => allowed.first;

  /// The language of the latest accepted segment (null at the start).
  String? get previous => _previous;

  /// Language preferred when the evidence is ambiguous.
  String get preferred =>
      _previous != null && allowed.contains(_previous) ? _previous! : primary;

  /// Retry order: [preferred] first, then the others in their order.
  List<String> retryOrder({String? first}) {
    final head = first != null && allowed.contains(first) ? first : preferred;
    return [head, for (final l in allowed) if (l != head) l];
  }

  /// Judges the auto-detected [r] of a segment of [durationMs].
  RestrictVerdict judge(AsrResult r, {required int durationMs}) {
    if (r.rejection == AsrRejection.silence) {
      return RestrictVerdict.accept(preferred);
    }
    final lang = resolveSegmentLanguage(reported: r.language, text: r.text);
    if (lang == null || !allowed.contains(lang)) {
      return RestrictVerdict.retry(retryOrder());
    }
    final score = scoreTranscript(r, language: lang, durationMs: durationMs);
    if (score < 1) return RestrictVerdict.retry(retryOrder());
    final words =
        r.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    final ambiguous = durationMs < ambiguousMs || words < 3;
    if (ambiguous && lang != preferred) {
      // Check the previous language first, then accept the detection if it
      // still scores best (see [pickBest]).
      return RestrictVerdict.retry(retryOrder());
    }
    return RestrictVerdict.accept(lang);
  }

  /// Picks the best of [candidates] (language → result) for a segment of
  /// [durationMs]: highest [scoreTranscript]; ties go to the earlier
  /// candidate (the retry order puts the preferred language first). Returns
  /// null when [candidates] is empty.
  ({String language, AsrResult result, double score})? pickBest(
    List<(String, AsrResult)> candidates, {
    required int durationMs,
  }) {
    ({String language, AsrResult result, double score})? best;
    for (final (lang, r) in candidates) {
      final s = scoreTranscript(r, language: lang, durationMs: durationMs);
      if (best == null || s > best.score) {
        best = (language: lang, result: r, score: s);
      }
    }
    return best;
  }

  /// Records [language] as the language of the latest segment.
  void accept(String? language) {
    final p = _primary(language);
    if (p != null && allowed.contains(p)) _previous = p;
  }
}
