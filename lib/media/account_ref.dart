import 'media_backend.dart';

/// Identity of one media-server *account* whose preferences are stored on the
/// server rather than on this device.
///
/// This is deliberately **not** [MediaServerClient.cacheServerId] /
/// `clientScopeId`: the account is the unit of storage, so it is the unit of
/// identity here. One account per [JellyfinConnection], i.e. per
/// `{serverMachineId}/{userId}`, the same string as the connection id.
class AccountRef {
  /// A Jellyfin or Emby account: [connectionId] is the `JellyfinConnection.id`
  /// compound `{serverMachineId}/{userId}`.
  const AccountRef.mediaBrowser({required this.backend, required this.connectionId});

  final MediaBackend backend;

  /// The owning [Connection.id]: `{machineId}/{userId}`.
  final String connectionId;

  /// Stable cache/storage key. Contains no credentials, so it is safe to log.
  String get key => connectionId;

  @override
  bool operator ==(Object other) =>
      other is AccountRef && other.backend == backend && other.connectionId == connectionId;

  @override
  int get hashCode => Object.hash(backend, connectionId);

  @override
  String toString() => 'AccountRef(${backend.id}, $key)';
}
