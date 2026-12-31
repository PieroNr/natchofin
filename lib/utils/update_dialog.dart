import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n/strings.g.dart';
import '../services/apk_updater.dart';
import '../services/update_service.dart';
import '../widgets/dialog_action_button.dart';
import 'dialogs.dart';

Future<void> showUpdateAvailableDialog(
  BuildContext context,
  Map<String, dynamic> updateInfo, {
  required String title,
  required String dismissLabel,
  bool showSkipVersion = false,
}) async {
  // Sur Android, l'APK s'installe depuis la popin : pas de navigateur sur une télé.
  final assets = updateInfo['apkAssets'];
  final apkUrl = assets is ApkAssets ? await ApkUpdater.apkUrlFor(assets) : null;
  if (!context.mounted) return;
  if (apkUrl != null) {
    return showScopedDialog<void>(
      context: context,
      builder: (dialogContext) => _ApkUpdateDialog(
        title: title,
        updateInfo: updateInfo,
        apkUrl: apkUrl,
        dismissLabel: dismissLabel,
        showSkipVersion: showSkipVersion,
      ),
    );
  }
  return showScopedDialog<void>(
    context: context,
    builder: (dialogContext) {
      final latestVersion = updateInfo['latestVersion'] as String;
      final releaseUrl = updateInfo['releaseUrl'] as String;

      return AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Text(
              t.update.versionAvailable(version: latestVersion),
              style: Theme.of(dialogContext).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              t.update.currentVersion(version: updateInfo['currentVersion']),
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          DialogActionButton(onPressed: () => Navigator.pop(dialogContext), label: dismissLabel),
          if (showSkipVersion)
            DialogActionButton(
              onPressed: () async {
                await UpdateService.skipVersion(latestVersion);
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              label: t.update.skipVersion,
            ),
          DialogActionButton(
            onPressed: () async {
              final url = Uri.parse(releaseUrl);
              if (await canLaunchUrl(url)) {
                await launchUrl(url, mode: LaunchMode.externalApplication);
              }
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            label: t.update.viewRelease,
            isPrimary: true,
          ),
        ],
      );
    },
  );
}

enum _ApkStep { idle, needsPermission, downloading, failed }

/// Popin de mise à jour sur Android : télécharge l'APK et ouvre l'installateur,
/// le tout à la télécommande.
class _ApkUpdateDialog extends StatefulWidget {
  final String title;
  final Map<String, dynamic> updateInfo;
  final String apkUrl;
  final String dismissLabel;
  final bool showSkipVersion;

  const _ApkUpdateDialog({
    required this.title,
    required this.updateInfo,
    required this.apkUrl,
    required this.dismissLabel,
    required this.showSkipVersion,
  });

  @override
  State<_ApkUpdateDialog> createState() => _ApkUpdateDialogState();
}

class _ApkUpdateDialogState extends State<_ApkUpdateDialog> {
  _ApkStep _step = _ApkStep.idle;
  double? _progress;
  String? _error;

  String get _version => widget.updateInfo['latestVersion'] as String;

  Future<void> _update() async {
    if (!await ApkUpdater.canInstall()) {
      if (mounted) setState(() => _step = _ApkStep.needsPermission);
      return;
    }
    setState(() {
      _step = _ApkStep.downloading;
      _progress = 0;
      _error = null;
    });
    try {
      final apk = await ApkUpdater.download(
        widget.apkUrl,
        _version,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      final started = await ApkUpdater.install(apk);
      if (!mounted) return;
      if (started) {
        Navigator.pop(context);
      } else {
        setState(() {
          _step = _ApkStep.failed;
          _error = t.update.installFailed;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = _ApkStep.failed;
        _error = t.update.downloadFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final downloading = _step == _ApkStep.downloading;
    final percent = ((_progress ?? 0) * 100).round();
    return PopScope(
      canPop: !downloading,
      child: AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Text(t.update.versionAvailable(version: _version), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              t.update.currentVersion(version: widget.updateInfo['currentVersion']),
              style: theme.textTheme.bodySmall,
            ),
            if (downloading) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 8),
              Text(t.update.downloading(percent: percent), style: theme.textTheme.bodySmall),
            ],
            if (_step == _ApkStep.needsPermission) ...[const SizedBox(height: 16), Text(t.update.installPermission)],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
          ],
        ),
        actions: downloading
            ? const []
            : [
                DialogActionButton(onPressed: () => Navigator.pop(context), label: widget.dismissLabel),
                if (widget.showSkipVersion && _step == _ApkStep.idle)
                  DialogActionButton(
                    onPressed: () async {
                      await UpdateService.skipVersion(_version);
                      if (context.mounted) Navigator.pop(context);
                    },
                    label: t.update.skipVersion,
                  ),
                if (_step == _ApkStep.needsPermission)
                  DialogActionButton(onPressed: () => ApkUpdater.openInstallSettings(), label: t.update.openSettings),
                DialogActionButton(
                  key: ValueKey(_step),
                  onPressed: _update,
                  label: _step == _ApkStep.failed ? t.common.retry : t.update.install,
                  isPrimary: true,
                  autofocus: true,
                ),
              ],
      ),
    );
  }
}
