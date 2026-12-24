// Browser implementation of the `dart:io` subset Insato uses (see io.dart).
//
// Files live in an in-memory file system ([WebFileSystem]) whose contents
// are persisted to IndexedDB in 1 MiB chunks, so recordings, logos and
// templates survive a page reload while temporary files (under `/tmp`) do
// not. Metadata of every stored file is loaded at start-up
// ([WebFileSystem.init]); a file's bytes are read from IndexedDB the first
// time it is opened. Only the dirty chunks of a file are written back, so a
// growing WAV recording that is flushed every few seconds stays cheap.
//
// What a browser cannot do (start processes, listen on sockets, enumerate
// network interfaces) throws [UnsupportedError]; the UI hides those
// features on the web (see `platform/web_support.dart`).

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

// ---------------------------------------------------------------------------
// Exceptions
// ---------------------------------------------------------------------------

/// Base class of I/O exceptions.
abstract class IOException implements Exception {
  @override
  String toString() => 'IOException';
}

/// An operating-system error (always synthetic in the browser).
class OSError implements Exception {
  /// Creates an error.
  const OSError([this.message = '', this.errorCode = noErrorCode]);

  /// Value of [errorCode] when there is none.
  static const int noErrorCode = -1;

  /// Message.
  final String message;

  /// Error code.
  final int errorCode;

  @override
  String toString() => 'OS Error: $message, errno = $errorCode';
}

/// A file-system error.
class FileSystemException implements IOException {
  /// Creates an exception.
  const FileSystemException([this.message = '', this.path = '', this.osError]);

  /// Message.
  final String message;

  /// Path concerned.
  final String? path;

  /// Underlying error.
  final OSError? osError;

  @override
  String toString() => 'FileSystemException: $message, path = \'$path\'';
}

/// The path does not exist.
class PathNotFoundException extends FileSystemException {
  /// Creates an exception.
  const PathNotFoundException(
    String path,
    OSError osError, [
    String message = '',
  ]) : super(message, path, osError);
}

/// A socket error.
class SocketException implements IOException {
  /// Creates an exception.
  const SocketException(this.message, {this.osError});

  /// Message.
  final String message;

  /// Underlying error.
  final OSError? osError;

  @override
  String toString() => 'SocketException: $message';
}

/// An HTTP error.
class HttpException implements IOException {
  /// Creates an exception.
  const HttpException(this.message, {this.uri});

  /// Message.
  final String message;

  /// URI concerned.
  final Uri? uri;

  @override
  String toString() => 'HttpException: $message';
}

/// A WebSocket error.
class WebSocketException implements IOException {
  /// Creates an exception.
  const WebSocketException([this.message = '']);

  /// Message.
  final String message;

  @override
  String toString() => 'WebSocketException: $message';
}

/// A process error.
class ProcessException implements IOException {
  /// Creates an exception.
  const ProcessException(
    this.executable,
    this.arguments, [
    this.message = '',
    this.errorCode = 0,
  ]);

  /// Executable.
  final String executable;

  /// Arguments.
  final List<String> arguments;

  /// Message.
  final String message;

  /// Error code.
  final int errorCode;
}

Never _unsupported(String what) =>
    throw UnsupportedError('$what is not available in the browser.');

// ---------------------------------------------------------------------------
// Platform
// ---------------------------------------------------------------------------

/// Information about the environment (the browser).
abstract final class Platform {
  /// Always false in the browser.
  static const bool isAndroid = false;

  /// Always false in the browser.
  static const bool isIOS = false;

  /// Always false in the browser.
  static const bool isWindows = false;

  /// Always false in the browser.
  static const bool isMacOS = false;

  /// Always false in the browser.
  static const bool isLinux = false;

  /// Always false in the browser.
  static const bool isFuchsia = false;

  /// `web`.
  static const String operatingSystem = 'web';

  /// The browser's user agent.
  static String get operatingSystemVersion => web.window.navigator.userAgent;

  /// `/` (the virtual file system uses POSIX paths).
  static const String pathSeparator = '/';

  /// Logical processors reported by the browser.
  static int get numberOfProcessors =>
      math.max(1, web.window.navigator.hardwareConcurrency);

  /// `browser`.
  static const String localHostname = 'browser';

  /// Empty: a page has no environment variables.
  static const Map<String, String> environment = <String, String>{};

  /// The browser's language, e.g. `ar-SA`.
  static String get localeName => web.window.navigator.language;

  /// Dart version string (unknown in the browser).
  static const String version = 'web';
}

/// Process id (none in the browser).
int get pid => 0;

/// Ends the "process": not possible in a page.
Never exit(int code) => _unsupported('exit()');

// ---------------------------------------------------------------------------
// Virtual file system
// ---------------------------------------------------------------------------

const int _chunkSize = 1 << 20;

class _Node {
  _Node(this.path, {this.loaded = true, int length = 0, DateTime? modified})
    // ignore: prefer_initializing_formals
    : _length = length,
      modified = modified ?? DateTime.now();

  final String path;
  Uint8List _buf = Uint8List(0);
  int _length;
  DateTime modified;

  /// False while the bytes are only in IndexedDB.
  bool loaded;
  Future<void>? _loading;
  final Set<int> dirty = <int>{};
  int storedChunks = 0;

  int get length => _length;

  Uint8List get bytes => Uint8List.sublistView(_buf, 0, _length);

  void _ensureCapacity(int n) {
    if (n <= _buf.length) return;
    var cap = math.max(_buf.length * 2, 64 * 1024);
    while (cap < n) {
      cap *= 2;
    }
    final next = Uint8List(cap)..setRange(0, _length, _buf);
    _buf = next;
  }

  void truncate(int n) {
    if (n < _length) {
      _buf.fillRange(n, _length, 0);
      _length = n;
    } else {
      _ensureCapacity(n);
      _length = n;
    }
    _touch(math.min(n, _length), math.max(n, _length));
    _markAllFrom(n);
  }

  void _markAllFrom(int offset) {
    final first = offset ~/ _chunkSize;
    final last = (math.max(_length, 1) - 1) ~/ _chunkSize;
    for (var c = first; c <= last; c++) {
      dirty.add(c);
    }
  }

  void writeAt(int position, List<int> data, [int start = 0, int? end]) {
    final e = end ?? data.length;
    final n = e - start;
    if (n <= 0) return;
    _ensureCapacity(position + n);
    _buf.setRange(position, position + n, data, start);
    if (position + n > _length) _length = position + n;
    _touch(position, position + n);
  }

  void setAll(Uint8List data) {
    _buf = Uint8List.fromList(data);
    _length = data.length;
    dirty
      ..clear()
      ..addAll(
        List<int>.generate(
          math.max(1, (data.length + _chunkSize - 1) ~/ _chunkSize),
          (i) => i,
        ),
      );
    modified = DateTime.now();
  }

  void _touch(int from, int to) {
    modified = DateTime.now();
    final first = from ~/ _chunkSize;
    final last = (math.max(to, from + 1) - 1) ~/ _chunkSize;
    for (var c = first; c <= last; c++) {
      dirty.add(c);
    }
  }
}

/// The browser's in-memory file system, persisted to IndexedDB.
abstract final class WebFileSystem {
  static final Map<String, _Node> _files = <String, _Node>{};
  static final Set<String> _dirs = <String>{'/'};
  static web.IDBDatabase? _db;
  static bool _initialized = false;
  static final Map<String, Timer> _persistTimers = <String, Timer>{};

  /// Root of files that are never persisted.
  static const String tempRoot = '/tmp';

  /// Loads the metadata of the stored files. Call once before using files;
  /// never throws (without IndexedDB everything stays in memory).
  static Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    // Ask the browser not to evict the app's data under storage pressure
    // (phones especially); the answer does not matter here.
    try {
      unawaited(
        web.window.navigator.storage.persist().toDart.then(
          (_) {},
          onError: (Object _) {},
        ),
      );
    } catch (_) {
      // No StorageManager.
    }
    try {
      final req = web.window.indexedDB.open('insato-files', 1);
      req.onupgradeneeded = ((web.Event _) {
        final db = req.result as web.IDBDatabase;
        if (!db.objectStoreNames.contains('meta')) {
          db.createObjectStore('meta');
        }
        if (!db.objectStoreNames.contains('chunks')) {
          db.createObjectStore('chunks');
        }
        if (!db.objectStoreNames.contains('dirs')) {
          db.createObjectStore('dirs');
        }
      }).toJS;
      final db = await _await(req) as web.IDBDatabase;
      _db = db;
      final tx = db.transaction(['meta', 'dirs'].jsify()!, 'readonly');
      final metaKeys =
          await _await(tx.objectStore('meta').getAllKeys()) as JSArray;
      final metaVals = await _await(tx.objectStore('meta').getAll()) as JSArray;
      final dirKeys =
          await _await(tx.objectStore('dirs').getAllKeys()) as JSArray;
      final keys = metaKeys.toDart;
      final vals = metaVals.toDart;
      for (var i = 0; i < keys.length; i++) {
        final path = (keys[i] as JSString).toDart;
        final m = (vals[i].dartify() as Map?) ?? const {};
        final node = _Node(
          path,
          loaded: false,
          length: (m['size'] as num?)?.toInt() ?? 0,
          modified: DateTime.fromMillisecondsSinceEpoch(
            (m['modified'] as num?)?.toInt() ?? 0,
          ),
        )..storedChunks = (m['chunks'] as num?)?.toInt() ?? 0;
        _files[path] = node;
        _addParents(path);
      }
      for (final k in dirKeys.toDart) {
        final d = (k as JSString).toDart;
        _dirs.add(d);
        _addParents(d);
      }
    } catch (e) {
      // ignore: avoid_print
      print('Insato: browser file storage unavailable, using memory: $e');
      _db = null;
    }
  }

  /// Bytes in the file system (for the storage notice in Settings).
  static int get usedBytes =>
      _files.values.fold<int>(0, (s, n) => s + n.length);

  static Future<JSAny?> _await(web.IDBRequest req) {
    final c = Completer<JSAny?>();
    req.onsuccess = ((web.Event _) => c.complete(req.result)).toJS;
    req.onerror = ((web.Event _) => c.completeError(
      StateError('${req.error}'),
    )).toJS;
    return c.future;
  }

  static Future<void> _awaitTx(web.IDBTransaction tx) {
    final c = Completer<void>();
    tx.oncomplete = ((web.Event _) => c.complete()).toJS;
    tx.onerror = ((web.Event _) => c.completeError(
      StateError('${tx.error}'),
    )).toJS;
    tx.onabort =
        ((web.Event _) => c.isCompleted
                ? null
                : c.completeError(StateError('transaction aborted')))
            .toJS;
    return c.future;
  }

  /// Normalises [path] to an absolute POSIX path.
  static String normalize(String path) {
    var s = path.replaceAll('\\', '/');
    if (!s.startsWith('/')) s = '/$s';
    final out = <String>[];
    for (final part in s.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (out.isNotEmpty) out.removeLast();
        continue;
      }
      out.add(part);
    }
    return '/${out.join('/')}';
  }

  static String _parentOf(String path) {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '/' : path.substring(0, i);
  }

  static void _addParents(String path) {
    var d = _parentOf(path);
    while (_dirs.add(d)) {
      if (d == '/') break;
      d = _parentOf(d);
    }
  }

  static bool _persistent(String path) =>
      _db != null && !(path == tempRoot || path.startsWith('$tempRoot/'));

  static Future<_Node> _loaded(_Node n) async {
    if (n.loaded) return n;
    return (n._loading ??= _load(n)).then((_) => n);
  }

  static Future<void> _load(_Node n) async {
    final db = _db;
    if (db == null || n.storedChunks == 0) {
      n.loaded = true;
      return;
    }
    final tx = db.transaction('chunks'.toJS, 'readonly');
    final store = tx.objectStore('chunks');
    final parts = await Future.wait([
      for (var i = 0; i < n.storedChunks; i++)
        _await(store.get('${n.path}#$i'.toJS)),
    ]);
    final buf = BytesBuilder(copy: false);
    for (final part in parts) {
      if (part == null) continue;
      buf.add((part as JSUint8Array).toDart);
    }
    final all = buf.takeBytes();
    final size = math.min(all.length, n.length);
    n._buf = Uint8List(size)..setRange(0, size, all);
    n._length = size;
    n.loaded = true;
    n.dirty.clear();
  }

  static void _schedulePersist(_Node n, {bool now = false}) {
    if (!_persistent(n.path)) return;
    _persistTimers.remove(n.path)?.cancel();
    if (now) {
      unawaited(_persist(n));
    } else {
      _persistTimers[n.path] = Timer(
        const Duration(seconds: 2),
        () => unawaited(_persist(n)),
      );
    }
  }

  static Future<void> _persist(_Node n) async {
    _persistTimers.remove(n.path)?.cancel();
    final db = _db;
    if (db == null || !_persistent(n.path) || !n.loaded) return;
    if (!identical(_files[n.path], n)) return; // deleted / renamed meanwhile
    final chunks = (n.length + _chunkSize - 1) ~/ _chunkSize;
    final dirty = n.dirty.where((c) => c < chunks).toList()..sort();
    n.dirty.clear();
    try {
      final tx = db.transaction(['meta', 'chunks'].jsify()!, 'readwrite');
      final store = tx.objectStore('chunks');
      for (final c in dirty) {
        final start = c * _chunkSize;
        final end = math.min(start + _chunkSize, n.length);
        store.put(
          Uint8List.fromList(n._buf.sublist(start, end)).toJS,
          '${n.path}#$c'.toJS,
        );
      }
      for (var c = chunks; c < n.storedChunks; c++) {
        store.delete('${n.path}#$c'.toJS);
      }
      n.storedChunks = chunks;
      tx
          .objectStore('meta')
          .put(
            {
              'size': n.length,
              'modified': n.modified.millisecondsSinceEpoch,
              'chunks': chunks,
            }.jsify(),
            n.path.toJS,
          );
      await _awaitTx(tx);
    } catch (e) {
      n.dirty.addAll(dirty);
      // ignore: avoid_print
      print('Insato: could not store ${n.path} in the browser: $e');
    }
  }

  static Future<void> _forget(String path, int storedChunks) async {
    final db = _db;
    _persistTimers.remove(path)?.cancel();
    if (db == null || !_persistent(path)) return;
    try {
      final tx = db.transaction(['meta', 'chunks'].jsify()!, 'readwrite');
      tx.objectStore('meta').delete(path.toJS);
      final store = tx.objectStore('chunks');
      for (var c = 0; c < storedChunks; c++) {
        store.delete('$path#$c'.toJS);
      }
      await _awaitTx(tx);
    } catch (_) {
      // Best effort.
    }
  }

  static void _storeDir(String path, {bool remove = false}) {
    final db = _db;
    if (db == null || !_persistent(path)) return;
    try {
      final tx = db.transaction('dirs'.toJS, 'readwrite');
      if (remove) {
        tx.objectStore('dirs').delete(path.toJS);
      } else {
        tx.objectStore('dirs').put(true.toJS, path.toJS);
      }
    } catch (_) {
      // Best effort.
    }
  }

  static _Node _create(String path) {
    final norm = normalize(path);
    final existing = _files[norm];
    if (existing != null) return existing;
    if (_dirs.contains(norm)) {
      throw FileSystemException('Is a directory', path);
    }
    final n = _Node(norm);
    _files[norm] = n;
    _addParents(norm);
    return n;
  }

  static Future<void> _delete(String path) async {
    final norm = normalize(path);
    final n = _files.remove(norm);
    if (n == null) {
      throw PathNotFoundException(
        path,
        const OSError('No such file', 2),
        'Cannot delete file',
      );
    }
    await _forget(norm, n.storedChunks);
  }

  static Future<void> _rename(String from, String to) async {
    final a = normalize(from);
    final b = normalize(to);
    if (a == b) return;
    final n = _files[a];
    if (n == null) {
      throw PathNotFoundException(
        from,
        const OSError('No such file', 2),
        'Cannot rename file',
      );
    }
    await _loaded(n);
    final target = _create(b)..setAll(n.bytes);
    target.modified = n.modified;
    await _delete(a);
    await _persist(target);
  }

  static List<String> _childrenOf(String dir, {required bool recursive}) {
    final d = normalize(dir);
    final prefix = d == '/' ? '/' : '$d/';
    bool direct(String p) => !p.substring(prefix.length).contains('/');
    final out = <String>[
      for (final x in _dirs)
        if (x != d && x.startsWith(prefix) && (recursive || direct(x))) x,
      for (final x in _files.keys)
        if (x.startsWith(prefix) && (recursive || direct(x))) x,
    ]..sort();
    return out;
  }

  /// Reads a whole file (for code that only has a path, e.g. playback).
  static Future<Uint8List> readBytes(String path) => File(path).readAsBytes();
}

// ---------------------------------------------------------------------------
// File system entities
// ---------------------------------------------------------------------------

/// Kind of a file-system entity.
class FileSystemEntityType {
  const FileSystemEntityType._(this._name);

  /// A file.
  static const FileSystemEntityType file = FileSystemEntityType._('file');

  /// A directory.
  static const FileSystemEntityType directory = FileSystemEntityType._(
    'directory',
  );

  /// A link (never in the browser).
  static const FileSystemEntityType link = FileSystemEntityType._('link');

  /// Nothing at the path.
  static const FileSystemEntityType notFound = FileSystemEntityType._(
    'notFound',
  );

  final String _name;

  @override
  String toString() => _name;
}

/// Metadata of an entity.
class FileStat {
  const FileStat._(this.type, this.size, this.modified);

  /// Kind.
  final FileSystemEntityType type;

  /// Size in bytes (-1 when not found).
  final int size;

  /// Last modification.
  final DateTime modified;

  /// Last change (same as [modified]).
  DateTime get changed => modified;

  /// Last access (same as [modified]).
  DateTime get accessed => modified;

  /// Mode bits (none).
  int get mode => 0;

  /// Stat of [path].
  static Future<FileStat> stat(String path) async => statSync(path);

  /// Synchronous [stat].
  static FileStat statSync(String path) {
    final norm = WebFileSystem.normalize(path);
    final n = WebFileSystem._files[norm];
    if (n != null) {
      return FileStat._(FileSystemEntityType.file, n.length, n.modified);
    }
    if (WebFileSystem._dirs.contains(norm)) {
      return FileStat._(FileSystemEntityType.directory, 0, DateTime.now());
    }
    return FileStat._(
      FileSystemEntityType.notFound,
      -1,
      DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// A file or directory.
abstract class FileSystemEntity {
  const FileSystemEntity();

  /// Path.
  String get path;

  /// URI of [path].
  Uri get uri => Uri.file(path, windows: false);

  /// Whether it exists.
  Future<bool> exists() async => existsSync();

  /// Synchronous [exists].
  bool existsSync();

  /// Deletes it.
  Future<FileSystemEntity> delete({bool recursive = false});

  /// Synchronous [delete].
  void deleteSync({bool recursive = false});

  /// Renames it.
  Future<FileSystemEntity> rename(String newPath);

  /// Metadata.
  Future<FileStat> stat() => FileStat.stat(path);

  /// Synchronous [stat].
  FileStat statSync() => FileStat.statSync(path);

  /// Parent directory.
  Directory get parent =>
      Directory(WebFileSystem._parentOf(WebFileSystem.normalize(path)));

  /// The entity itself (paths are already absolute).
  FileSystemEntity get absolute;

  /// Always true: virtual paths are absolute.
  bool get isAbsolute => true;

  /// Resolves links (none): the normalised path.
  Future<String> resolveSymbolicLinks() async => WebFileSystem.normalize(path);

  /// Synchronous [resolveSymbolicLinks].
  String resolveSymbolicLinksSync() => WebFileSystem.normalize(path);

  /// Kind of the entity at [path].
  static Future<FileSystemEntityType> type(
    String path, {
    bool followLinks = true,
  }) async => typeSync(path);

  /// Synchronous [type].
  static FileSystemEntityType typeSync(
    String path, {
    bool followLinks = true,
  }) => FileStat.statSync(path).type;

  /// Whether [path] is a directory.
  static Future<bool> isDirectory(String path) async => isDirectorySync(path);

  /// Synchronous [isDirectory].
  static bool isDirectorySync(String path) =>
      typeSync(path) == FileSystemEntityType.directory;

  /// Whether [path] is a file.
  static Future<bool> isFile(String path) async => isFileSync(path);

  /// Synchronous [isFile].
  static bool isFileSync(String path) =>
      typeSync(path) == FileSystemEntityType.file;

  /// Always false.
  static Future<bool> isLink(String path) async => false;

  /// Always false.
  static bool isLinkSync(String path) => false;

  /// Whether two paths name the same entity.
  static Future<bool> identical(String a, String b) async =>
      WebFileSystem.normalize(a) == WebFileSystem.normalize(b);

  /// Parent path of [path].
  static String parentOf(String path) =>
      WebFileSystem._parentOf(WebFileSystem.normalize(path));

  @override
  bool operator ==(Object other) =>
      other is FileSystemEntity &&
      other.runtimeType == runtimeType &&
      WebFileSystem.normalize(other.path) == WebFileSystem.normalize(path);

  @override
  int get hashCode => Object.hash(runtimeType, WebFileSystem.normalize(path));
}

/// Ways to open a file.
class FileMode {
  const FileMode._(this._mode);

  final int _mode;

  /// Read only.
  static const FileMode read = FileMode._(0);

  /// Read and write; truncates.
  static const FileMode write = FileMode._(1);

  /// Read and write at the end.
  static const FileMode append = FileMode._(2);

  /// Write only; truncates.
  static const FileMode writeOnly = FileMode._(3);

  /// Write only at the end.
  static const FileMode writeOnlyAppend = FileMode._(4);

  bool get _truncates => _mode == 1 || _mode == 3;
  bool get _appends => _mode == 2 || _mode == 4;
  bool get _writes => _mode != 0;
}

/// A file in the browser's virtual file system.
class File extends FileSystemEntity {
  /// A file at [path].
  File(String path) : path = WebFileSystem.normalize(path);

  /// A file from a `file:` URI.
  factory File.fromUri(Uri uri) => File(uri.path);

  @override
  final String path;

  @override
  File get absolute => this;

  @override
  bool existsSync() => WebFileSystem._files.containsKey(path);

  _Node _require() {
    final n = WebFileSystem._files[path];
    if (n == null) {
      throw PathNotFoundException(
        path,
        const OSError('No such file or directory', 2),
      );
    }
    return n;
  }

  /// Creates the file.
  Future<File> create({bool recursive = false, bool exclusive = false}) async {
    createSync(recursive: recursive, exclusive: exclusive);
    return this;
  }

  /// Synchronous [create].
  void createSync({bool recursive = false, bool exclusive = false}) {
    if (exclusive && existsSync()) {
      throw FileSystemException('File exists', path);
    }
    WebFileSystem._schedulePersist(WebFileSystem._create(path));
  }

  @override
  Future<File> delete({bool recursive = false}) async {
    await WebFileSystem._delete(path);
    return this;
  }

  @override
  void deleteSync({bool recursive = false}) {
    final n = WebFileSystem._files.remove(path);
    if (n == null) {
      throw PathNotFoundException(path, const OSError('No such file', 2));
    }
    unawaited(WebFileSystem._forget(path, n.storedChunks));
  }

  @override
  Future<File> rename(String newPath) async {
    await WebFileSystem._rename(path, newPath);
    return File(newPath);
  }

  /// Synchronous [rename] (only for files already in memory).
  File renameSync(String newPath) {
    final n = _require();
    if (!n.loaded) {
      throw FileSystemException('File not loaded yet', path);
    }
    final target = WebFileSystem._create(newPath)..setAll(n.bytes);
    WebFileSystem._files.remove(path);
    unawaited(WebFileSystem._forget(path, n.storedChunks));
    WebFileSystem._schedulePersist(target, now: true);
    return File(newPath);
  }

  /// Copies the file.
  Future<File> copy(String newPath) async {
    final bytes = await readAsBytes();
    return File(newPath).writeAsBytes(bytes, flush: true);
  }

  /// Size in bytes.
  Future<int> length() async => lengthSync();

  /// Synchronous [length].
  int lengthSync() => _require().length;

  /// Last modification.
  Future<DateTime> lastModified() async => lastModifiedSync();

  /// Synchronous [lastModified].
  DateTime lastModifiedSync() => _require().modified;

  /// Sets the modification time.
  Future<void> setLastModified(DateTime time) async =>
      _require().modified = time;

  /// Reads all bytes.
  Future<Uint8List> readAsBytes() async {
    final n = await WebFileSystem._loaded(_require());
    return Uint8List.fromList(n.bytes);
  }

  /// Reads the bytes of a file that is already in memory.
  Uint8List readAsBytesSync() {
    final n = _require();
    if (!n.loaded) throw FileSystemException('File not loaded yet', path);
    return Uint8List.fromList(n.bytes);
  }

  /// Reads the file as text.
  Future<String> readAsString({Encoding encoding = utf8}) async =>
      encoding.decode(await readAsBytes());

  /// Synchronous [readAsString].
  String readAsStringSync({Encoding encoding = utf8}) =>
      encoding.decode(readAsBytesSync());

  /// Reads the file as lines.
  Future<List<String>> readAsLines({Encoding encoding = utf8}) async =>
      const LineSplitter().convert(await readAsString(encoding: encoding));

  /// Writes [bytes].
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    final n = WebFileSystem._create(path);
    if (mode._appends) {
      await WebFileSystem._loaded(n);
      n.writeAt(n.length, bytes);
    } else {
      n
        ..loaded = true
        ..setAll(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    }
    WebFileSystem._schedulePersist(n, now: true);
    return this;
  }

  /// Synchronous [writeAsBytes].
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) {
    final n = WebFileSystem._create(path);
    if (mode._appends && n.loaded) {
      n.writeAt(n.length, bytes);
    } else {
      n
        ..loaded = true
        ..setAll(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    }
    WebFileSystem._schedulePersist(n, now: true);
  }

  /// Writes [contents] as text.
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => writeAsBytes(encoding.encode(contents), mode: mode, flush: flush);

  /// Synchronous [writeAsString].
  void writeAsStringSync(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => writeAsBytesSync(encoding.encode(contents), mode: mode, flush: flush);

  /// Opens the file for random access.
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async {
    final _Node n;
    if (mode._writes) {
      n = WebFileSystem._create(path);
    } else {
      n = _require();
    }
    await WebFileSystem._loaded(n);
    if (mode._truncates) n.truncate(0);
    return RandomAccessFile._(this, n, mode._appends ? n.length : 0);
  }

  /// Streams the bytes from [start] to [end].
  Stream<List<int>> openRead([int? start, int? end]) async* {
    final n = await WebFileSystem._loaded(_require());
    final s = start ?? 0;
    final e = math.min(end ?? n.length, n.length);
    for (var i = s; i < e; i += 64 * 1024) {
      yield Uint8List.fromList(n._buf.sublist(i, math.min(i + 64 * 1024, e)));
    }
  }

  /// A sink writing to the file.
  IOSink openWrite({
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
  }) => IOSink._(this, mode, encoding);

  @override
  String toString() => "File: '$path'";
}

/// Random access to a [File].
class RandomAccessFile {
  RandomAccessFile._(this._file, this._node, this._position);

  final File _file;
  final _Node _node;
  int _position;
  bool _closed = false;

  /// Path of the file.
  String get path => _file.path;

  void _check() {
    if (_closed) throw FileSystemException('File closed', path);
  }

  /// Current position.
  Future<int> position() async => positionSync();

  /// Synchronous [position].
  int positionSync() => _position;

  /// Moves to [position].
  Future<RandomAccessFile> setPosition(int position) async {
    setPositionSync(position);
    return this;
  }

  /// Synchronous [setPosition].
  void setPositionSync(int position) {
    _check();
    _position = position;
  }

  /// File length.
  Future<int> length() async => lengthSync();

  /// Synchronous [length].
  int lengthSync() => _node.length;

  /// Truncates / extends to [length].
  Future<RandomAccessFile> truncate(int length) async {
    truncateSync(length);
    return this;
  }

  /// Synchronous [truncate].
  void truncateSync(int length) {
    _check();
    _node.truncate(length);
  }

  /// Writes [buffer] at the current position.
  Future<RandomAccessFile> writeFrom(
    List<int> buffer, [
    int start = 0,
    int? end,
  ]) async {
    writeFromSync(buffer, start, end);
    return this;
  }

  /// Synchronous [writeFrom].
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) {
    _check();
    final e = end ?? buffer.length;
    _node.writeAt(_position, buffer, start, e);
    _position += e - start;
  }

  /// Writes one byte.
  Future<RandomAccessFile> writeByte(int value) =>
      writeFrom(<int>[value & 0xff]);

  /// Synchronous [writeByte].
  int writeByteSync(int value) {
    writeFromSync(<int>[value & 0xff]);
    return 1;
  }

  /// Writes text.
  Future<RandomAccessFile> writeString(String s, {Encoding encoding = utf8}) =>
      writeFrom(encoding.encode(s));

  /// Reads up to [count] bytes.
  Future<Uint8List> read(int count) async => readSync(count);

  /// Synchronous [read].
  Uint8List readSync(int count) {
    _check();
    final end = math.min(_position + count, _node.length);
    if (end <= _position) return Uint8List(0);
    final out = Uint8List.fromList(_node._buf.sublist(_position, end));
    _position = end;
    return out;
  }

  /// Reads into [buffer]; returns the bytes read.
  Future<int> readInto(List<int> buffer, [int start = 0, int? end]) async =>
      readIntoSync(buffer, start, end);

  /// Synchronous [readInto].
  int readIntoSync(List<int> buffer, [int start = 0, int? end]) {
    final want = (end ?? buffer.length) - start;
    final bytes = readSync(want);
    buffer.setRange(start, start + bytes.length, bytes);
    return bytes.length;
  }

  /// Reads one byte (-1 at the end).
  Future<int> readByte() async => readByteSync();

  /// Synchronous [readByte].
  int readByteSync() {
    final b = readSync(1);
    return b.isEmpty ? -1 : b[0];
  }

  /// Persists the written bytes.
  Future<RandomAccessFile> flush() async {
    _check();
    WebFileSystem._schedulePersist(_node);
    return this;
  }

  /// Synchronous [flush].
  void flushSync() {
    _check();
    WebFileSystem._schedulePersist(_node);
  }

  /// Closes the file (and persists it).
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await WebFileSystem._persist(_node);
  }

  /// Synchronous [close].
  void closeSync() {
    if (_closed) return;
    _closed = true;
    WebFileSystem._schedulePersist(_node, now: true);
  }
}

/// A sink writing to a [File].
class IOSink implements StreamSink<List<int>>, StringSink {
  IOSink._(this._file, FileMode mode, this.encoding)
    : _node = WebFileSystem._create(_file.path) {
    _ready = WebFileSystem._loaded(_node).then((n) {
      if (!mode._appends) n.truncate(0);
      _isReady = true;
      _drainPending();
    });
  }

  final File _file;
  final _Node _node;
  late final Future<void> _ready;
  bool _isReady = false;
  final List<List<int>> _pending = <List<int>>[];
  final Completer<void> _done = Completer<void>();
  bool _closed = false;

  /// Encoding of [write].
  Encoding encoding;

  void _append(List<int> data) {
    if (_closed) throw StateError('StreamSink is closed');
    if (!_isReady) {
      // Until the file is opened (loaded / truncated) the data waits.
      _pending.add(List<int>.of(data));
      return;
    }
    _node.writeAt(_node.length, data);
  }

  void _drainPending() {
    for (final d in _pending) {
      _node.writeAt(_node.length, d);
    }
    _pending.clear();
  }

  @override
  void add(List<int> data) => _append(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    if (!_done.isCompleted) _done.completeError(error, stackTrace);
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final d in stream) {
      _append(d);
    }
  }

  @override
  void write(Object? object) => _append(encoding.encode('$object'));

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeln([Object? object = '']) => write('$object\n');

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  /// Persists what was written so far.
  Future<void> flush() async {
    await _ready;
    _drainPending();
    WebFileSystem._schedulePersist(_node);
  }

  @override
  Future<void> close() async {
    if (_closed) return done;
    await _ready;
    _drainPending();
    _closed = true;
    await WebFileSystem._persist(_node);
    if (!_done.isCompleted) _done.complete();
    return done;
  }

  @override
  Future<void> get done => _done.future;

  @override
  String toString() => 'IOSink(${_file.path})';
}

/// A directory in the browser's virtual file system.
class Directory extends FileSystemEntity {
  /// A directory at [path].
  Directory(String path) : path = WebFileSystem.normalize(path);

  /// A directory from a `file:` URI.
  factory Directory.fromUri(Uri uri) => Directory(uri.path);

  @override
  final String path;

  /// Temporary files (not persisted).
  static Directory get systemTemp => Directory(WebFileSystem.tempRoot);

  /// The "current" directory (the virtual root).
  static Directory get current => Directory('/');

  @override
  Directory get absolute => this;

  @override
  bool existsSync() => WebFileSystem._dirs.contains(path);

  /// Creates the directory (always with its parents).
  Future<Directory> create({bool recursive = false}) async {
    createSync(recursive: recursive);
    return this;
  }

  /// Synchronous [create].
  void createSync({bool recursive = false}) {
    if (WebFileSystem._files.containsKey(path)) {
      throw FileSystemException('A file exists at this path', path);
    }
    if (WebFileSystem._dirs.add(path)) {
      WebFileSystem._addParents(path);
      WebFileSystem._storeDir(path);
    }
  }

  /// Creates a uniquely named directory in this one.
  Future<Directory> createTemp([String? prefix]) async =>
      createTempSync(prefix);

  /// Synchronous [createTemp].
  Directory createTempSync([String? prefix]) {
    final rnd = math.Random();
    while (true) {
      final name =
          '${prefix ?? ''}${DateTime.now().microsecondsSinceEpoch}${rnd.nextInt(1 << 20)}';
      final d = Directory('$path/$name');
      if (!d.existsSync()) {
        d.createSync(recursive: true);
        return d;
      }
    }
  }

  @override
  Future<Directory> delete({bool recursive = false}) async {
    if (!existsSync()) {
      throw PathNotFoundException(path, const OSError('No such directory', 2));
    }
    final children = WebFileSystem._childrenOf(path, recursive: true);
    if (children.isNotEmpty && !recursive) {
      throw FileSystemException('Directory not empty', path);
    }
    for (final c in children) {
      if (WebFileSystem._files.containsKey(c)) {
        await WebFileSystem._delete(c);
      } else {
        WebFileSystem._dirs.remove(c);
        WebFileSystem._storeDir(c, remove: true);
      }
    }
    if (path != '/') {
      WebFileSystem._dirs.remove(path);
      WebFileSystem._storeDir(path, remove: true);
    }
    return this;
  }

  @override
  void deleteSync({bool recursive = false}) =>
      unawaited(delete(recursive: recursive));

  @override
  Future<Directory> rename(String newPath) async {
    final target = WebFileSystem.normalize(newPath);
    if (!existsSync()) {
      throw PathNotFoundException(path, const OSError('No such directory', 2));
    }
    if (WebFileSystem._childrenOf(target, recursive: true).isNotEmpty) {
      throw FileSystemException('Directory not empty', newPath);
    }
    final children = WebFileSystem._childrenOf(path, recursive: true);
    Directory(target).createSync(recursive: true);
    for (final c in children) {
      final rel = c.substring(path.length);
      if (WebFileSystem._files.containsKey(c)) {
        await WebFileSystem._rename(c, '$target$rel');
      } else {
        Directory('$target$rel').createSync(recursive: true);
      }
    }
    await delete(recursive: true);
    return Directory(target);
  }

  /// Lists the entries.
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => Stream<FileSystemEntity>.fromIterable(
    listSync(recursive: recursive, followLinks: followLinks),
  );

  /// Synchronous [list].
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) {
    if (!existsSync()) {
      throw PathNotFoundException(path, const OSError('No such directory', 2));
    }
    return [
      for (final c in WebFileSystem._childrenOf(path, recursive: recursive))
        if (WebFileSystem._files.containsKey(c)) File(c) else Directory(c),
    ];
  }

  @override
  String toString() => "Directory: '$path'";
}

/// Links do not exist in the browser's file system.
class Link extends FileSystemEntity {
  /// A link at [path].
  Link(this.path);

  @override
  final String path;

  @override
  Link get absolute => this;

  @override
  bool existsSync() => false;

  @override
  Future<Link> delete({bool recursive = false}) async => this;

  @override
  void deleteSync({bool recursive = false}) {}

  @override
  Future<Link> rename(String newPath) => _unsupported('Link');
}

// ---------------------------------------------------------------------------
// WebSocket (browser WebSocket)
// ---------------------------------------------------------------------------

/// WebSocket close codes.
abstract final class WebSocketStatus {
  /// Normal closure.
  static const int normalClosure = 1000;

  /// Going away.
  static const int goingAway = 1001;

  /// Protocol error.
  static const int protocolError = 1002;

  /// Policy violation.
  static const int policyViolation = 1008;

  /// Internal server error.
  static const int internalServerError = 1011;
}

/// A client WebSocket over the browser's `WebSocket`.
class WebSocket extends Stream<dynamic> implements StreamSink<dynamic> {
  WebSocket._(this._ws) {
    _ws.binaryType = 'arraybuffer';
    _ws.onmessage = ((web.MessageEvent e) {
      final d = e.data;
      if (d.isA<JSString>()) {
        _in.add((d as JSString).toDart);
      } else if (d.isA<JSArrayBuffer>()) {
        _in.add((d as JSArrayBuffer).toDart.asUint8List());
      }
    }).toJS;
    _ws.onclose = ((web.CloseEvent e) {
      _closeCode = e.code;
      _closeReason = e.reason;
      unawaited(_in.close());
      if (!_done.isCompleted) _done.complete();
    }).toJS;
    _ws.onerror = ((web.Event _) {
      _in.addError(const WebSocketException('WebSocket error'));
    }).toJS;
  }

  /// Connects to [url] (`wss://` from an https page).
  static Future<WebSocket> connect(
    String url, {
    Iterable<String>? protocols,
    Map<String, dynamic>? headers,
    Object? compression,
    Object? customClient,
  }) {
    final c = Completer<WebSocket>();
    final web.WebSocket ws;
    try {
      ws = protocols == null
          ? web.WebSocket(url)
          : web.WebSocket(url, protocols.map((p) => p.toJS).toList().toJS);
    } catch (e) {
      return Future.error(WebSocketException('$e'));
    }
    ws.onopen = ((web.Event _) {
      if (!c.isCompleted) c.complete(WebSocket._(ws));
    }).toJS;
    ws.onerror = ((web.Event _) {
      if (!c.isCompleted) {
        c.completeError(WebSocketException('Could not connect to $url'));
      }
    }).toJS;
    ws.onclose = ((web.CloseEvent e) {
      if (!c.isCompleted) {
        c.completeError(
          WebSocketException(
            'Connection to $url closed (${e.code}) ${e.reason}',
          ),
        );
      }
    }).toJS;
    return c.future;
  }

  /// Connecting.
  static const int connecting = 0;

  /// Open.
  static const int open = 1;

  /// Closing.
  static const int closing = 2;

  /// Closed.
  static const int closed = 3;

  final web.WebSocket _ws;
  final StreamController<dynamic> _in = StreamController<dynamic>();
  final Completer<void> _done = Completer<void>();
  int? _closeCode;
  String? _closeReason;

  /// Keep-alive pings are handled by the browser; ignored.
  Duration? pingInterval;

  /// State ([connecting] … [closed]).
  int get readyState => _ws.readyState;

  /// Close code once closed.
  int? get closeCode => _closeCode;

  /// Close reason once closed.
  String? get closeReason => _closeReason;

  /// Negotiated protocol.
  String? get protocol => _ws.protocol;

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _in.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void add(dynamic data) {
    if (data is String) {
      _ws.send(data.toJS);
    } else if (data is List<int>) {
      _ws.send((data is Uint8List ? data : Uint8List.fromList(data)).toJS);
    } else {
      throw ArgumentError('Unsupported WebSocket data: ${data.runtimeType}');
    }
  }

  /// Sends a text frame.
  void addUtf8Text(List<int> bytes) => _ws.send(utf8.decode(bytes).toJS);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<dynamic> stream) async {
    await for (final d in stream) {
      add(d);
    }
  }

  @override
  Future<void> close([int? code, String? reason]) {
    try {
      if (code == null) {
        _ws.close();
      } else if (reason == null) {
        _ws.close(code);
      } else {
        _ws.close(code, reason);
      }
    } catch (_) {
      // Already closed.
    }
    return _done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  @override
  Future<void> get done => _done.future;
}

/// Server-side WebSocket upgrades are impossible in a page.
abstract final class WebSocketTransformer {
  /// Always false.
  static bool isUpgradeRequest(Object request) => false;

  /// Not available.
  static Future<WebSocket> upgrade(
    Object request, {
    Object? protocolSelector,
    Object? compression,
  }) => _unsupported('A WebSocket server');
}

// ---------------------------------------------------------------------------
// Stubs: servers, sockets, processes, network interfaces
// ---------------------------------------------------------------------------

/// Kinds of internet addresses.
class InternetAddressType {
  const InternetAddressType._(this.name);

  /// Name.
  final String name;

  /// IPv4.
  // ignore: constant_identifier_names
  static const InternetAddressType IPv4 = InternetAddressType._('IPv4');

  /// IPv6.
  // ignore: constant_identifier_names
  static const InternetAddressType IPv6 = InternetAddressType._('IPv6');

  /// Any.
  static const InternetAddressType any = InternetAddressType._('any');
}

/// An internet address (only as a value in the browser).
class InternetAddress {
  /// An address from its text form.
  InternetAddress(this.address, {InternetAddressType? type})
    : type = type ?? InternetAddressType.IPv4;

  /// Text form.
  final String address;

  /// Kind.
  final InternetAddressType type;

  /// `0.0.0.0`.
  static final InternetAddress anyIPv4 = InternetAddress('0.0.0.0');

  /// `::`.
  static final InternetAddress anyIPv6 = InternetAddress(
    '::',
    type: InternetAddressType.IPv6,
  );

  /// `127.0.0.1`.
  static final InternetAddress loopbackIPv4 = InternetAddress('127.0.0.1');

  /// Whether this is a loopback address.
  bool get isLoopback => address == '127.0.0.1' || address == '::1';

  /// Whether this is a link-local address.
  bool get isLinkLocal => address.startsWith('169.254.');

  /// Host name (the address).
  String get host => address;

  /// Not available.
  static Future<List<InternetAddress>> lookup(
    String host, {
    InternetAddressType type = InternetAddressType.any,
  }) => _unsupported('DNS lookup');

  /// Parses [address].
  static InternetAddress? tryParse(String address) => InternetAddress(address);

  @override
  String toString() => 'InternetAddress($address)';
}

/// A network interface (cannot be listed in a browser).
class NetworkInterface {
  NetworkInterface._();

  /// Name.
  String get name => '';

  /// Addresses.
  List<InternetAddress> get addresses => const [];

  /// Not available.
  static Future<List<NetworkInterface>> list({
    bool includeLoopback = false,
    bool includeLinkLocal = false,
    InternetAddressType type = InternetAddressType.any,
  }) => _unsupported('Listing network interfaces');
}

/// HTTP status codes used by the app.
abstract final class HttpStatus {
  /// 200.
  static const int ok = 200;

  /// 400.
  static const int badRequest = 400;

  /// 403.
  static const int forbidden = 403;

  /// 404.
  static const int notFound = 404;

  /// 426.
  static const int upgradeRequired = 426;

  /// 500.
  static const int internalServerError = 500;
}

/// HTTP servers cannot be opened by a web page.
abstract class HttpServer implements Stream<dynamic> {
  /// Not available.
  static Future<HttpServer> bind(
    Object address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) => _unsupported('An HTTP server');

  /// Port.
  int get port;

  /// Address.
  InternetAddress get address;

  /// Closes the server.
  Future<void> close({bool force = false});
}

/// How a process is started.
class ProcessStartMode {
  const ProcessStartMode._();

  /// Normal.
  static const ProcessStartMode normal = ProcessStartMode._();

  /// Detached.
  static const ProcessStartMode detached = ProcessStartMode._();

  /// Detached with stdio.
  static const ProcessStartMode detachedWithStdio = ProcessStartMode._();

  /// Inherit stdio.
  static const ProcessStartMode inheritStdio = ProcessStartMode._();
}

/// Process signals.
class ProcessSignal {
  const ProcessSignal._(this.name);

  /// Name.
  final String name;

  /// SIGTERM.
  static const ProcessSignal sigterm = ProcessSignal._('SIGTERM');

  /// SIGKILL.
  static const ProcessSignal sigkill = ProcessSignal._('SIGKILL');

  /// SIGINT.
  static const ProcessSignal sigint = ProcessSignal._('SIGINT');
}

/// Result of a finished process.
class ProcessResult {
  /// Creates a result.
  ProcessResult(this.pid, this.exitCode, this.stdout, this.stderr);

  /// Process id.
  final int pid;

  /// Exit code.
  final int exitCode;

  /// Standard output.
  final dynamic stdout;

  /// Standard error.
  final dynamic stderr;
}

/// Processes cannot be started by a web page.
abstract class Process {
  /// Not available.
  static Future<Process> start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) => _unsupported('Starting programs');

  /// Not available.
  static Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    Encoding? stdoutEncoding,
    Encoding? stderrEncoding,
  }) => _unsupported('Starting programs');

  /// Not available.
  static bool killPid(
    int pid, [
    ProcessSignal signal = ProcessSignal.sigterm,
  ]) => false;

  /// Process id.
  int get pid;

  /// Exit code.
  Future<int> get exitCode;

  /// Standard output.
  Stream<List<int>> get stdout;

  /// Standard error.
  Stream<List<int>> get stderr;

  /// Standard input.
  IOSink get stdin;

  /// Sends [signal].
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);
}

/// System text encoding (UTF-8 in the browser).
const Encoding systemEncoding = utf8;
