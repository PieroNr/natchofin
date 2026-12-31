import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/main.dart';
import 'package:natchofin/profiles/profile.dart';
import 'package:natchofin/services/base_shared_preferences_service.dart';
import 'package:natchofin/services/credential_vault.dart';
import 'package:natchofin/services/prefs_recovery.dart';
import 'package:natchofin/services/sensitive_prefs.dart';
import 'package:natchofin/services/startup_diagnostics.dart';
import 'package:natchofin/services/settings_service.dart';

import '../test_helpers/prefs.dart';

/// A stored value whose type no longer matches its declaration used to escape
/// as a raw `TypeError`. Inside the startup gate that failed the whole launch
/// with no indication of which preference was at fault (#1732).
void main() {
  group('ordinary preferences', () {
    test('a wrong stored type falls back to the declared default', () async {
      // `enable_debug_logging` is a BoolPref read by the very first gate step.
      resetSharedPreferencesForTest(initialAsync: {'enable_debug_logging': 'yes'});
      final settings = await SettingsService.getInstance();

      expect(settings.read(SettingsService.enableDebugLogging), isFalse);
    });

    test('the unreadable key is dropped so the next launch starts clean', () async {
      resetSharedPreferencesForTest(initialAsync: {'enable_debug_logging': 'yes'});
      final settings = await SettingsService.getInstance();

      settings.read(SettingsService.enableDebugLogging);
      // The removal is deliberately fire-and-forget; let it land.
      await Future<void>.delayed(Duration.zero);

      expect(settings.prefs.containsKey('enable_debug_logging'), isFalse);
    });

    test('a readable value is returned unchanged', () async {
      resetSharedPreferencesForTest(initialAsync: {'enable_debug_logging': true});
      final settings = await SettingsService.getInstance();

      expect(settings.read(SettingsService.enableDebugLogging), isTrue);
    });
  });

  group('credential preferences', () {
    // Silently discarding a credential would sign the user out with no
    // explanation, so every credential family has to reach the repair prompt
    // instead of being dropped or mistaken for "not set".

    test('the gate classifies an unreadable credential as repairable', () async {
      final record = describeStartupFailure(
        const StartupPhaseException(StartupPhase.storage, _FakeUnreadable()),
        StackTrace.empty,
      );
      expect(record.repairable, isFalse, reason: 'sanity: an unrelated error is not repairable');

      final real = describeStartupFailure(
        StartupPhaseException(
          StartupPhase.storage,
          UnreadableSensitivePreferenceException(credentialVaultKeyPref, TypeError()),
        ),
        StackTrace.empty,
      );
      expect(real.repairable, isTrue);
      expect(real.phase, StartupPhase.storage);
    });

    test('the credential-vault key surfaces instead of being silently replaced', () async {
      // The dangerous outcome is not an exception: it is treating an
      // unreadable key as "no key yet", generating a fresh one and orphaning
      // every token stored as ciphertext in the database.
      resetSharedPreferencesForTest(initialAsync: {credentialVaultKeyPref: 1234});
      CredentialVault.resetKeyForTesting();
      addTearDown(CredentialVault.resetKeyForTesting);

      await expectLater(
        CredentialVault.protect('anything'),
        throwsA(isA<UnreadableSensitivePreferenceException>().having((e) => e.key, 'key', credentialVaultKeyPref)),
      );

      final prefs = await BaseSharedPreferencesService.sharedCache();
      expect(prefs.containsKey(credentialVaultKeyPref), isTrue);
    });

    test('every credential family fails settings init, where the repair prompt lives', () async {
      // The stores themselves are consulted long after startup, so a throw
      // there would be an unhandled provider error rather than a repair
      // prompt. `SettingsService.getInstance()` is a fatal gate step.
      final families = {
        'vault key': credentialVaultKeyPref,
        'tracker session': profileScopedPrefsKey('abc', 'trakt_session'),
      };

      for (final entry in families.entries) {
        resetSharedPreferencesForTest(initialAsync: {entry.value: 7});
        await expectLater(
          SettingsService.getInstance(),
          throwsA(isA<UnreadableSensitivePreferenceException>().having((e) => e.key, 'key', entry.value)),
          reason: entry.key,
        );
      }
    });
  });
}

/// Stands in for an error the in-app repair cannot address.
class _FakeUnreadable implements Exception {
  const _FakeUnreadable();
}
