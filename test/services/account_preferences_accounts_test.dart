import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/profiles/profile.dart';
import 'package:natchofin/profiles/profile_connection.dart';
import 'package:natchofin/services/account_preferences_accounts.dart';

import '../test_helpers/backend_client_fixtures.dart';

void main() {
  final borrowed = testJellyfinConnection();
  final borrowedRow = ProfileConnection(
    profileId: 'local',
    connectionId: borrowed.id,
    userIdentifier: borrowed.userId,
    isDefault: true,
  );

  test('a missing local designated account does not promote another editable account', () {
    final local = Profile.local(id: 'local', displayName: 'Local', createdAt: DateTime(2026));
    final resolution = resolveAccountPreferenceAccounts(
      profile: local,
      profileConnections: [
        const ProfileConnection(profileId: 'local', connectionId: 'missing', userIdentifier: 'gone', isDefault: true),
        borrowedRow.copyWith(isDefault: false),
      ],
      connections: [borrowed],
    );
    expect(resolution.playbackRef, isNull);
    expect(resolution.accounts.single.ref.connectionId, borrowed.id);
  });

  test('two MediaBrowser users on one server retain separate designated identities', () {
    final local = Profile.local(id: 'local', displayName: 'Local', createdAt: DateTime(2026));
    final other = testJellyfinConnection(userId: 'other-user');
    final resolution = resolveAccountPreferenceAccounts(
      profile: local,
      profileConnections: [
        borrowedRow.copyWith(isDefault: false),
        ProfileConnection(profileId: local.id, connectionId: other.id, userIdentifier: other.userId, isDefault: true),
      ],
      connections: [borrowed, other],
    );
    expect(resolution.playbackRef?.connectionId, other.id);
    expect(resolution.accounts.map((account) => account.ref.connectionId).toSet(), {borrowed.id, other.id});
  });
}
