import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../i18n/strings.g.dart';
import '../../platform/request_notifications.dart';
import '../../utils/snackbar_helper.dart';
import '../../services/discord_rpc_service.dart';
import '../../services/settings_service.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/catalog_source_logo.dart';
import '../../widgets/focused_scroll_scaffold.dart';
import '../../widgets/focusable_list_tile.dart';
import '../../widgets/setting_tile.dart';
import '../../widgets/settings_section.dart';
import 'holyarrs_sign_in_dialog.dart';
import 'tracker_service_info.dart';
import '../../providers/holyarrs_account_provider.dart';

/// Unified hub for all connected services: the watch-progress trackers
/// (Trakt, MyAnimeList, AniList, Simkl) and HolyArrs. Each
/// row opens its service-specific settings screen.
class ServicesSettingsScreen extends StatelessWidget {
  const ServicesSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return FocusedScrollScaffold(
      title: Text(t.services.title),
      slivers: [
        SliverList(
          delegate: SliverChildListDelegate([
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Text(
                t.services.hubSubtitle,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            SettingsGroup(
              children: [
                const _HolyArrsRow(),
                if (kIsWeb) const _RequestNotificationsRow(),
                for (final info in TrackerServiceInfo.all) _TrackerHubRow(info),
              ],
            ),
            if (DiscordRPCService.isAvailable)
              SettingsGroup(
                title: t.services.integrations,
                children: [
                  SettingSwitchTile(
                    pref: SettingsService.enableDiscordRPC,
                    icon: Symbols.chat_rounded,
                    title: t.settings.discordRichPresence,
                    subtitle: t.settings.discordRichPresenceDescription,
                  ),
                ],
              ),
            const SizedBox(height: 24),
          ]),
        ),
      ],
    );
  }
}

/// Compte HolyArrs de l'appareil (Natchofin).
class _HolyArrsRow extends StatelessWidget {
  const _HolyArrsRow();

  @override
  Widget build(BuildContext context) {
    final account = context.watch<HolyArrsAccountProvider?>();
    if (account == null) return const SizedBox.shrink();
    final status = account.status;
    final subtitle = switch (status) {
      HolyArrsAccountStatus.unconfigured => t.holyarrs.notConfigured,
      HolyArrsAccountStatus.signedOut => t.holyarrs.signedOut,
      HolyArrsAccountStatus.needsSignIn => t.holyarrs.needsSignIn,
      HolyArrsAccountStatus.signedIn => t.holyarrs.signedInAs(name: account.displayName ?? ''),
    };
    return FocusableListTile(
      leading: const AppIcon(Symbols.movie_filter_rounded, size: 24),
      title: Text(t.holyarrs.title),
      subtitle: Text(subtitle),
      trailing: status == HolyArrsAccountStatus.unconfigured ? null : const AppIcon(Symbols.chevron_right_rounded),
      onTap: switch (status) {
        HolyArrsAccountStatus.unconfigured => null,
        HolyArrsAccountStatus.signedIn => () => _confirmSignOut(context, account),
        _ => () => showHolyArrsSignInDialog(context, account),
      },
    );
  }

  Future<void> _confirmSignOut(BuildContext context, HolyArrsAccountProvider account) async {
    final out = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t.holyarrs.title),
        content: Text(t.holyarrs.signedInAs(name: account.displayName ?? '')),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(t.common.cancel)),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(t.holyarrs.signOut)),
        ],
      ),
    );
    if (out == true) await account.signOut();
  }
}

/// Hub row for a watch tracker. Owns the `watch` on that service's account
/// provider so only this row rebuilds when the connection state changes.
class _TrackerHubRow extends StatelessWidget {
  final TrackerServiceInfo info;

  const _TrackerHubRow(this.info);

  @override
  Widget build(BuildContext context) {
    final connected = info.isConnected(context);
    return _ServiceHubRow(
      leading: CatalogSourceLogo(info.logoSource, size: 24),
      title: info.displayName,
      username: connected ? info.username(context) : null,
      onTap: () {
        if (connected) {
          Navigator.push(context, MaterialPageRoute(builder: (_) => info.buildSettingsScreen()));
        } else {
          info.startConnection(context);
        }
      },
    );
  }
}

class _ServiceHubRow extends StatelessWidget {
  final Widget leading;
  final String title;

  /// Non-null when connected. When null, the subtitle shows "Not connected".
  final String? username;

  final VoidCallback onTap;

  const _ServiceHubRow({required this.leading, required this.title, required this.username, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return FocusableListTile(
      leading: leading,
      title: Text(title),
      subtitle: Text(username != null ? t.services.connectedAs(username: username!) : t.services.notConnected),
      trailing: const AppIcon(Symbols.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

/// Notifications des nouvelles demandes sur cet appareil (site web), pour les
/// comptes qui peuvent les approuver. Le relais du serveur revérifie ce droit.
class _RequestNotificationsRow extends StatefulWidget {
  const _RequestNotificationsRow();

  @override
  State<_RequestNotificationsRow> createState() => _RequestNotificationsRowState();
}

class _RequestNotificationsRowState extends State<_RequestNotificationsRow> {
  String? _checkedFor;
  bool _canApprove = false;
  bool _enabled = false;
  bool _busy = false;

  Future<void> _check(HolyArrsAccountProvider account) async {
    final key = '${account.baseUrl}|${account.displayName}';
    if (_checkedFor == key) return;
    _checkedFor = key;
    var canApprove = false;
    try {
      final response = await account.request('GET', '/api/v1/auth/me');
      if (response.statusCode == 200) {
        final perms = (jsonDecode(response.body) as Map<String, dynamic>)['perms'];
        canApprove = perms is List && perms.contains('approve');
      }
    } catch (_) {}
    final enabled = canApprove && await requestNotificationsEnabled();
    if (!mounted) return;
    setState(() {
      _canApprove = canApprove;
      _enabled = enabled;
    });
  }

  Future<void> _toggle(bool value) async {
    setState(() => _busy = true);
    if (!value) {
      await disableRequestNotifications();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _enabled = false;
      });
      return;
    }
    final outcome = await enableRequestNotifications();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _enabled = outcome == RequestNotificationsOutcome.enabled;
    });
    switch (outcome) {
      case RequestNotificationsOutcome.enabled:
        showSuccessSnackBar(context, t.holyarrs.requestNotificationsOn);
      case RequestNotificationsOutcome.unsupported:
        showErrorSnackBar(context, t.holyarrs.requestNotificationsUnsupported);
      case RequestNotificationsOutcome.denied:
        showErrorSnackBar(context, t.holyarrs.requestNotificationsDenied);
      case RequestNotificationsOutcome.forbidden:
        showErrorSnackBar(context, t.holyarrs.requestNotificationsForbidden);
      case RequestNotificationsOutcome.failed:
        showErrorSnackBar(context, t.holyarrs.requestNotificationsFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = context.watch<HolyArrsAccountProvider?>();
    if (account == null || account.status != HolyArrsAccountStatus.signedIn) return const SizedBox.shrink();
    _check(account);
    if (!_canApprove) return const SizedBox.shrink();
    return FocusableListTile(
      leading: const AppIcon(Symbols.notifications_active_rounded, size: 24),
      title: Text(t.holyarrs.requestNotifications),
      subtitle: Text(t.holyarrs.requestNotificationsDescription),
      trailing: Switch(value: _enabled, onChanged: _busy ? null : _toggle),
      onTap: _busy ? null : () => _toggle(!_enabled),
    );
  }
}
