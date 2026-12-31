import '../connection/connection.dart';
import '../services/jellyfin_mappers.dart';
import 'profile.dart';
import 'profile_connection.dart';

/// Picture URL per profile id, `null` meaning "render initials".
///
/// A [LocalProfile] has no picture of its own. It shows the user picture of
/// the connection it was linked to **first** — the oldest by
/// [Connection.createdAt], ties broken by connection id so the choice is
/// stable. If that connection has no picture the profile falls back to
/// initials; we deliberately do *not* skip ahead to a later connection, so the
/// avatar stays a property of "the first connection" rather than of whichever
/// backend happens to have an image today.
///
/// The join row is not a usable ordering key: `profile_connections` has no
/// creation timestamp.
Map<String, String?> resolveProfileAvatarUrls({
  required List<Profile> profiles,
  required Map<String, List<ProfileConnection>> connectionsByProfile,
  required Map<String, Connection> connectionsById,
}) {
  return {
    for (final profile in profiles)
      profile.id: _avatarForProfile(
        profile: profile,
        links: connectionsByProfile[profile.id] ?? const [],
        connectionsById: connectionsById,
      ),
  };
}

String? _avatarForProfile({
  required Profile profile,
  required List<ProfileConnection> links,
  required Map<String, Connection> connectionsById,
}) {
  final own = profile.avatarThumbUrl;
  if (own != null && own.isNotEmpty) return own;

  ProfileConnection? firstLink;
  Connection? first;
  for (final link in links) {
    // A link whose connection was removed can't contribute a picture, and it
    // must not win the ordering either.
    final connection = connectionsById[link.connectionId];
    if (connection == null) continue;
    if (first == null || _isEarlier(connection, first)) {
      first = connection;
      firstLink = link;
    }
  }
  if (first == null || firstLink == null) return null;

  return connectionAvatarUrl(connection: first, link: firstLink);
}

bool _isEarlier(Connection candidate, Connection incumbent) {
  final byCreatedAt = candidate.createdAt.compareTo(incumbent.createdAt);
  if (byCreatedAt != 0) return byCreatedAt < 0;
  return candidate.id.compareTo(incumbent.id) < 0;
}

/// Picture a single connection contributes to [link]'s profile, or `null`.
///
/// Jellyfin and Emby use the same `/Users/{uid}/Images/Primary` route, so the
/// shared [JellyfinConnection] arm is dialect-agnostic.
String? connectionAvatarUrl({
  required Connection connection,
  required ProfileConnection link,
}) {
  return switch (connection) {
    JellyfinConnection(:final baseUrl, :final userId, :final primaryImageTag) => jellyfinUserImageUrl(
      baseUrl: baseUrl,
      userId: userId,
      tag: primaryImageTag,
    ),
  };
}
