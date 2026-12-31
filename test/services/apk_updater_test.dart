import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/services/apk_updater.dart';

void main() {
  final release = [
    {'name': 'natchofin-0.2.1-arm64-v8a.apk', 'browser_download_url': 'https://x/arm64.apk'},
    {'name': 'natchofin-0.2.1-armeabi-v7a.apk', 'browser_download_url': 'https://x/arm32.apk'},
    {'name': 'natchofin-0.2.1-x86_64.apk', 'browser_download_url': 'https://x/x86.apk'},
    {'name': 'natchofin-0.2.1-windows-installer.exe', 'browser_download_url': 'https://x/win.exe'},
    {'name': 'cassé.apk'},
  ];

  test('ne garde que les APK téléchargeables', () {
    final assets = apkAssetsOf(release);
    expect(assets.keys, hasLength(3));
    expect(assets.values, isNot(contains('https://x/win.exe')));
    expect(apkAssetsOf(null), isEmpty);
    expect(apkAssetsOf({'name': 'pas une liste'}), isEmpty);
  });

  test("choisit l'APK de l'ABI de l'appareil", () {
    final assets = apkAssetsOf(release);
    expect(pickApkFor(assets, 'armeabi-v7a'), 'https://x/arm32.apk');
    expect(pickApkFor(assets, 'arm64-v8a'), 'https://x/arm64.apk');
    expect(pickApkFor(assets, 'x86_64'), 'https://x/x86.apk');
    expect(pickApkFor(assets, 'mips'), isNull);
  });
}
