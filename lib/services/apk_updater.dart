import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../platform/io.dart';
import '../utils/app_logger.dart';

/// Les APK d'une version publiée sur GitHub, par nom de fichier.
typedef ApkAssets = Map<String, String>;

/// Lit les APK d'une réponse `releases/latest` de GitHub : nom du fichier et
/// adresse de téléchargement.
ApkAssets apkAssetsOf(Object? assets) {
  if (assets is! List) return const {};
  return {
    for (final asset in assets)
      if (asset is Map &&
          asset['name'] is String &&
          (asset['name'] as String).endsWith('.apk') &&
          asset['browser_download_url'] is String)
        asset['name'] as String: asset['browser_download_url'] as String,
  };
}

/// L'APK qui correspond à [abi], par exemple `natchofin-0.2.1-armeabi-v7a.apk`
/// pour une Freebox. `null` quand la version n'en publie pas pour cet appareil.
@visibleForTesting
String? pickApkFor(ApkAssets assets, String abi) {
  for (final entry in assets.entries) {
    if (entry.key.endsWith('-$abi.apk')) return entry.value;
  }
  return null;
}

/// Mise à jour de Natchofin depuis l'application, sur Android : télécharge
/// l'APK de la dernière version, puis le remet à l'installateur du système.
class ApkUpdater {
  ApkUpdater._();

  static const _channel = MethodChannel('natchofin/app_update');

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// L'adresse de l'APK à installer sur cet appareil, ou `null`.
  static Future<String?> apkUrlFor(ApkAssets assets) async {
    if (!isSupported || assets.isEmpty) return null;
    try {
      final abi = await _channel.invokeMethod<String>('abi');
      return abi == null ? null : pickApkFor(assets, abi);
    } catch (e, st) {
      appLogger.w('ABI de l\'appareil inconnue', error: e, stackTrace: st);
      return null;
    }
  }

  /// Android demande une fois d'autoriser l'application à installer des
  /// applications.
  static Future<bool> canInstall() async => await _channel.invokeMethod<bool>('canInstall') ?? false;

  static Future<bool> openInstallSettings() async => await _channel.invokeMethod<bool>('openInstallSettings') ?? false;

  /// Télécharge l'APK dans le cache. [onProgress] reçoit une fraction entre 0
  /// et 1, ou `null` quand la taille est inconnue.
  static Future<File> download(String url, String version, {ValueChanged<double?>? onProgress}) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/mises-a-jour');
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final file = File('${dir.path}/natchofin-$version.apk');
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('Téléchargement refusé (HTTP ${response.statusCode})', uri: Uri.parse(url));
      }
      final total = response.contentLength;
      var received = 0;
      final sink = file.openWrite();
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(total > 0 ? received / total : null);
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && received != total) {
        throw HttpException('Téléchargement incomplet ($received sur $total octets)', uri: Uri.parse(url));
      }
      return file;
    } finally {
      client.close(force: true);
    }
  }

  /// Ouvre l'installateur d'Android sur [apk].
  static Future<bool> install(File apk) async =>
      await _channel.invokeMethod<bool>('install', {'path': apk.path}) ?? false;
}
