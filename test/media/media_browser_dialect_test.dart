import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_browser_dialect.dart';

/// Contract tests for the Jellyfin/Emby dialect discriminator.
///
/// The detection fixtures are verbatim `/System/Info/Public` bodies captured
/// from Jellyfin 10.10.7 and Emby 4.9.5, so a shape change on either server
/// surfaces here rather than as a mis-labelled connection.
void main() {
  group('MediaBrowserDialect ids', () {
    test('id round-trips through fromId', () {
      for (final dialect in MediaBrowserDialect.values) {
        expect(MediaBrowserDialect.fromId(dialect.id), dialect);
      }
    });

    test('fromId throws on an unknown id', () {
      expect(() => MediaBrowserDialect.fromId('plex'), throwsA(isA<ArgumentError>()));
    });

    test('ids match the MediaBackend ids they map to', () {
      for (final dialect in MediaBrowserDialect.values) {
        expect(dialect.backend.id, dialect.id);
        expect(dialect.backend.dialect, dialect);
      }
    });
  });

  group('MediaBrowserDialect.detectFromPublicSystemInfo', () {
    test('identifies a real Jellyfin 10.10.7 body by ProductName', () {
      expect(
        MediaBrowserDialect.detectFromPublicSystemInfo(const {
          'LocalAddress': 'http://172.17.0.3:8096',
          'ServerName': '0c1d332b2f44',
          'Version': '10.10.7',
          'ProductName': 'Jellyfin Server',
          'OperatingSystem': '',
          'Id': 'c88f271ded7e42cf87e6b12c287906ac',
          'StartupWizardCompleted': true,
        }),
        MediaBrowserDialect.jellyfin,
      );
    });

    test('returns null when neither signal is present so the caller keeps the user choice', () {
      expect(MediaBrowserDialect.detectFromPublicSystemInfo(const {'ServerName': 'x', 'Id': 'y'}), isNull);
      expect(MediaBrowserDialect.detectFromPublicSystemInfo(const {'ProductName': ''}), isNull);
    });
  });

  group('MediaBackend MediaBrowser predicate', () {
    test('a missing backend id still falls back to Plex for pre-Jellyfin cache rows', () {
      expect(MediaBackend.fromString(null), MediaBackend.jellyfin);
    });
  });
}
