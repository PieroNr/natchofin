import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/services/download_expiry.dart';
import 'package:natchofin/services/settings_service.dart';

void main() {
  final now = DateTime(2027, 1, 10, 12);
  int msAgo(Duration d) => now.subtract(d).millisecondsSinceEpoch;

  group('expiredDownloadKeys', () {
    test('expiré à 7 j + 1 ms, gardé à 7 j - 1 ms', () {
      final keys = expiredDownloadKeys({
        'vieux': msAgo(downloadLifetime + const Duration(milliseconds: 1)),
        'recent': msAgo(downloadLifetime - const Duration(milliseconds: 1)),
      }, now);
      expect(keys, ['vieux']);
    });

    test('downloadedAt nul jamais expiré', () {
      expect(expiredDownloadKeys({'sans-date': null}, now), isEmpty);
    });

    test('activeGlobalKey jamais expiré', () {
      final keys = expiredDownloadKeys(
        {'en-lecture': msAgo(const Duration(days: 30))},
        now,
        activeGlobalKey: 'en-lecture',
      );
      expect(keys, isEmpty);
    });
  });

  test('règle créée il y a 8 j expirée', () {
    final keys = expiredSyncRuleKeys({
      'ancienne': msAgo(const Duration(days: 8)),
      'neuve': msAgo(const Duration(days: 2)),
    }, now);
    expect(keys, ['ancienne']);
  });

  test('downloadExpiresAt ajoute 7 jours, nul sans date', () {
    final at = now.millisecondsSinceEpoch;
    expect(downloadExpiresAt(at), now.add(downloadLifetime));
    expect(downloadExpiresAt(null), isNull);
  });

  test('réglage autoRemoveWatchedDownloads vaut true sans valeur enregistrée', () {
    expect(SettingsService.autoRemoveWatchedDownloads.resolvedDefault, isTrue);
  });

  group('expiryLabel', () {
    setUp(() => LocaleSettings.setLocale(AppLocale.fr));
    tearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));

    test('reste 2 j 3 h → « Expire dans 3 j »', () {
      expect(expiryLabel(now.add(const Duration(days: 2, hours: 3)), now), 'Expire dans 3 j');
    });

    test("reste 5 h → « Expire aujourd'hui »", () {
      expect(expiryLabel(now.add(const Duration(hours: 5)), now), "Expire aujourd'hui");
    });

    test("échéance dépassée → « Expire aujourd'hui »", () {
      expect(expiryLabel(now.subtract(const Duration(hours: 1)), now), "Expire aujourd'hui");
    });
  });
}
