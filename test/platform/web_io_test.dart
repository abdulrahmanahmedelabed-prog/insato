// The browser's dart:io replacement (lib/platform/io_web.dart). Runs in
// Chrome only: `flutter test --platform chrome test/platform/web_io_test.dart`.
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:insato/platform/io_web.dart';

void main() {
  setUpAll(WebFileSystem.init);

  test('files: write, read, append, length, rename, delete', () async {
    final f = File('/insato/test/a.txt');
    await f.writeAsString('سلام');
    expect(f.existsSync(), isTrue);
    expect(await f.readAsString(), 'سلام');
    await f.writeAsString(' عليكم', mode: FileMode.append);
    expect(await f.readAsString(), 'سلام عليكم');
    expect(await f.length(), utf8.encode('سلام عليكم').length);
    final g = await f.rename('/insato/test/b.txt');
    expect(f.existsSync(), isFalse);
    expect(await g.readAsString(), 'سلام عليكم');
    await g.delete();
    expect(g.existsSync(), isFalse);
  });

  test('random access: WAV-style header rewrite after streaming', () async {
    final f = File('/insato/test/rec.wav');
    final raf = await f.open(mode: FileMode.write);
    await raf.writeFrom(Uint8List(44));
    await raf.writeFrom(Uint8List.fromList(List.filled(3 << 20, 7)));
    await raf.setPosition(4);
    await raf.writeFrom([1, 2, 3, 4]);
    await raf.close();
    final bytes = await f.readAsBytes();
    expect(bytes.length, 44 + (3 << 20));
    expect(bytes.sublist(4, 8), [1, 2, 3, 4]);
    expect(bytes.last, 7);
  });

  test('sinks and directories', () async {
    final sink = File('/insato/test/dir/x.bin').openWrite();
    sink.add([1, 2]);
    sink.add([3]);
    await sink.close();
    expect(await File('/insato/test/dir/x.bin').readAsBytes(), [1, 2, 3]);
    final d = Directory('/insato/test/dir');
    expect(d.existsSync(), isTrue);
    expect(d.listSync().map((e) => e.path), ['/insato/test/dir/x.bin']);
    final moved = await d.rename('/insato/test/dir2');
    expect(File('/insato/test/dir2/x.bin').existsSync(), isTrue);
    await moved.delete(recursive: true);
    expect(moved.existsSync(), isFalse);
  });

  test('paths are normalised; the browser cannot start programs', () {
    expect(WebFileSystem.normalize('a//b/./c/../d'), '/a/b/d');
    expect(Platform.isAndroid || Platform.isIOS || Platform.isWindows, isFalse);
    expect(() => Process.start('x', const []), throwsUnsupportedError);
  });
}
