// Web guards seen from the native (VM) side: the browser-only choices must
// not change Android / iOS / Windows behaviour.

import 'package:flutter_test/flutter_test.dart';
import 'package:insato/data/secure_settings.dart';
import 'package:insato/platform/browser_download.dart';
import 'package:insato/platform/isolates.dart';
import 'package:insato/platform/web_support.dart';
import 'package:insato/speech/model_catalog.dart';

void main() {
  test('the VM is not the web build', () {
    expect(kIsWebBuild, isFalse);
  });

  test('native builds keep every model and their upstream URLs', () {
    expect(ModelCatalog.all, ModelCatalog.allNative);
    for (final m in ModelCatalog.all) {
      expect(m.downloadUrl, m.url);
    }
  });

  test('the web build offers only the VAD, served by the site', () {
    expect(ModelCatalog.webModels, [ModelCatalog.sileroVad]);
    expect(webModelUrl('silero_vad.onnx'), endsWith('/models/silero_vad.onnx'));
    // Unknown on the web list, still resolvable by id.
    expect(ModelCatalog.tryById('whisper-turbo'), isNotNull);
    expect(ModelCatalog.recommendedFor(ModelKind.asr).id, isNotEmpty);
  });

  test('on-device recognition stays the native default', () {
    expect(AppSettingsData.defaultAsrEngine, AppSettingsData.asrLocal);
    expect(const AppSettingsData().asrEngine, AppSettingsData.asrLocal);
    expect(
      AppSettingsData.fromMap(const {}).asrEngine,
      AppSettingsData.asrLocal,
    );
  });

  test('platform helpers behave natively', () async {
    expect(await runIsolated(() => 6 * 7), 42);
    expect(await downloadInBrowser([1, 2, 3], fileName: 'x.bin'), isFalse);
    expect(webStoredFileBytes, 0);
    await initPlatformStorage();
  });

  test('Arabic notices exist for every hidden feature', () {
    for (final s in [
      kWebUnavailableAr,
      kWebOnDeviceAsrAr,
      kWebStorageNoticeAr,
      kWebVoiceprintsAr,
      kWebLinkDownloadAr,
      kWebKeepOpenAr,
      kWebKeepOpenIosAr,
    ]) {
      expect(s, isNotEmpty);
    }
  });
}
