import '../utils/app_logger.dart';
import 'media_browser_dialect.dart';

/// Backend identifier for a media item, library, or server.
///
/// Used as a discriminator on neutral domain types so consumers can branch on
/// backend-specific behavior and so persisted records can round-trip the
/// source of an item.
enum MediaBackend {
  jellyfin;

  String get id => switch (this) {
    MediaBackend.jellyfin => 'jellyfin',
  };

  static MediaBackend fromId(String id) => switch (id) {
    'jellyfin' => MediaBackend.jellyfin,
    _ => throw ArgumentError('Unknown MediaBackend id: $id'),
  };

  /// Like [fromId] but tolerates missing or unknown values by defaulting to
  /// Jellyfin. Used by JSON deserialization of cached offline data; an
  /// unrecognized non-null id logs a warning to surface schema drift.
  static MediaBackend fromString(String? id) {
    if (id != null && id != 'jellyfin') {
      appLogger.w('Unknown MediaBackend id "$id"; defaulting to jellyfin');
    }
    return MediaBackend.jellyfin;
  }

  /// True for backends served by the MediaBrowser HTTP API — Jellyfin and its
  /// Emby ancestor. They share one client stack, one query grammar and one set
  /// of DTO shapes, so behaviour keyed to "not Plex" should test this instead
  /// of comparing against [MediaBackend.jellyfin].
  bool get usesMediaBrowserApi => dialect != null;

  /// The MediaBrowser dialect this backend speaks.
  MediaBrowserDialect? get dialect => switch (this) {
    MediaBackend.jellyfin => MediaBrowserDialect.jellyfin,
  };
}
