import 'package:os_media_controls/os_media_controls.dart';

/// Sans objet hors d'un navigateur.
abstract final class BrowserMediaSession {
  static Stream<MediaControlEvent> get events => const Stream.empty();
  static void describe({required String title, String? artist, String? album, String? artworkUrl}) {}
  static void report({required bool playing}) {}
  static void clear() {}
}
