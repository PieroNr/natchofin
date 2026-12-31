import '../connection/connection.dart';
import '../media/account_preferences_target.dart';
import '../media/account_ref.dart';
import '../profiles/profile.dart';
import '../profiles/profile_connection.dart';

/// One editable account: what the picker shows. Requests go through the live
/// [JellyfinClient] owned by [MultiServerManager].
class AccountPreferenceAccount {
  const AccountPreferenceAccount({required this.target, required this.connection});

  final AccountPreferenceTarget target;
  final Connection connection;

  AccountRef get ref => target.ref;
}

/// Picker ordering and playback authority are separate profile policies.
class AccountPreferenceResolution {
  const AccountPreferenceResolution({this.accounts = const [], this.playbackRef});

  final List<AccountPreferenceAccount> accounts;
  final AccountRef? playbackRef;
}

/// Resolve the accounts whose preferences the active profile may edit.
///
/// Scoped to [profile]'s own connection rows: the section edits the signed-in
/// user's server-side preferences, and another profile's accounts are neither
/// reachable with these tokens nor this user's business.
AccountPreferenceResolution resolveAccountPreferenceAccounts({
  required Profile? profile,
  required List<ProfileConnection> profileConnections,
  required List<Connection> connections,
}) {
  if (profile == null || profileConnections.isEmpty) return const AccountPreferenceResolution();

  final byId = {for (final connection in connections) connection.id: connection};
  final accounts = <AccountPreferenceAccount>[];
  AccountRef? playbackRef;

  for (final row in profileConnections) {
    if (row.profileId != profile.id) continue;
    final connection = byId[row.connectionId];
    final account = switch (connection) {
      JellyfinConnection() => AccountPreferenceAccount(
        target: AccountPreferenceTarget(
          ref: AccountRef.mediaBrowser(backend: connection.kind, connectionId: connection.id),
          label: connection.displayLabel,
          subtitle: connection.displaySubtitle,
          isDefaultConnection: row.isDefault,
        ),
        connection: connection,
      ),
      null => null,
    };
    if (account == null) continue;
    accounts.add(account);
    // A missing account never promotes another reachable connection.
    if (row.isDefault) playbackRef = account.ref;
  }

  accounts.sort((a, b) {
    if (a.target.isDefaultConnection != b.target.isDefaultConnection) {
      return a.target.isDefaultConnection ? -1 : 1;
    }
    return a.target.label.toLowerCase().compareTo(b.target.label.toLowerCase());
  });
  return AccountPreferenceResolution(accounts: accounts, playbackRef: playbackRef);
}
