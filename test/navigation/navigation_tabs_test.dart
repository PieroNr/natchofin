import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/navigation/navigation_tabs.dart';
import 'package:natchofin/utils/platform_detector.dart';

void main() {
  group('NavigationTab.resolveDefaultTab', () {
    test('offline prefers Downloads when available', () {
      expect(
        NavigationTab.resolveDefaultTab(isOffline: true, hasLiveTv: false, preferredStartup: null),
        NavigationTabId.downloads,
      );
    });

    test('offline ignores an online-only preferred section', () {
      expect(
        NavigationTab.resolveDefaultTab(isOffline: true, hasLiveTv: true, preferredStartup: NavigationTabId.liveTv),
        NavigationTabId.downloads,
      );
    });

    test('online honours the preferred section when it is visible', () {
      expect(
        NavigationTab.resolveDefaultTab(isOffline: false, hasLiveTv: true, preferredStartup: NavigationTabId.liveTv),
        NavigationTabId.liveTv,
      );
      expect(
        NavigationTab.resolveDefaultTab(isOffline: false, hasLiveTv: false, preferredStartup: NavigationTabId.search),
        NavigationTabId.search,
      );
    });

    test('online falls back to Home when preferred Live TV is unavailable', () {
      expect(
        NavigationTab.resolveDefaultTab(isOffline: false, hasLiveTv: false, preferredStartup: NavigationTabId.liveTv),
        NavigationTabId.discover,
      );
    });

    test('online defaults to Home when no preference is set', () {
      expect(
        NavigationTab.resolveDefaultTab(isOffline: false, hasLiveTv: true, preferredStartup: null),
        NavigationTabId.discover,
      );
    });

    test('online falls back to Home when preferred Explore is unavailable', () {
      expect(
        NavigationTab.resolveDefaultTab(isOffline: false, hasLiveTv: false, preferredStartup: NavigationTabId.explore),
        NavigationTabId.discover,
      );
      expect(
        NavigationTab.resolveDefaultTab(
          isOffline: false,
          hasLiveTv: false,
          hasExplore: true,
          preferredStartup: NavigationTabId.explore,
        ),
        NavigationTabId.explore,
      );
    });
  });

  group('NavigationTab.getVisibleTabs', () {
    test('a TV has no Downloads entry: nothing to keep offline on a living-room screen', () async {
      TvDetectionService.debugSetAppleTVOverride(null);
      await TvDetectionService.getInstance(forceTv: true);
      TvDetectionService.setForceTVSync(true);
      addTearDown(() => TvDetectionService.setForceTVSync(false));

      final ids = NavigationTab.getVisibleTabs(isOffline: false).map((tab) => tab.id);
      expect(ids, isNot(contains(NavigationTabId.downloads)));
      expect(ids, contains(NavigationTabId.settings));
    });

    test('hides Explore until a catalog source is connected', () {
      final without = NavigationTab.getVisibleTabs(isOffline: false);
      expect(without.map((tab) => tab.id), isNot(contains(NavigationTabId.explore)));

      final with_ = NavigationTab.getVisibleTabs(isOffline: false, hasExplore: true, hasLiveTv: true);
      final ids = with_.map((tab) => tab.id).toList();
      expect(ids, contains(NavigationTabId.explore));
      // Explore sits after Live TV, directly before Search.
      expect(ids.indexOf(NavigationTabId.explore), ids.indexOf(NavigationTabId.liveTv) + 1);
      expect(ids.indexOf(NavigationTabId.explore), ids.indexOf(NavigationTabId.search) - 1);
    });

    test('Requests sit right after the libraries once HolyArrs is connected', () {
      final ids = NavigationTab.getVisibleTabs(
        isOffline: false,
        hasExplore: true,
        hasAsks: true,
      ).map((tab) => tab.id).toList();
      expect(ids.indexOf(NavigationTabId.asks), ids.indexOf(NavigationTabId.libraries) + 1);

      final without = NavigationTab.getVisibleTabs(isOffline: false);
      expect(without.map((tab) => tab.id), isNot(contains(NavigationTabId.asks)));
      final offline = NavigationTab.getVisibleTabs(isOffline: true, hasExplore: true, hasAsks: true);
      expect(offline.map((tab) => tab.id), isNot(contains(NavigationTabId.asks)));
    });

    test('Requests stay hidden when only a non-HolyArrs catalog source is connected', () {
      final ids = NavigationTab.getVisibleTabs(isOffline: false, hasExplore: true).map((tab) => tab.id);
      expect(ids, contains(NavigationTabId.explore));
      expect(ids, isNot(contains(NavigationTabId.asks)));
    });

    test('Explore is online-only', () {
      final offline = NavigationTab.getVisibleTabs(isOffline: true, hasExplore: true);
      expect(offline.map((tab) => tab.id), isNot(contains(NavigationTabId.explore)));
    });
  });

  group('NavigationTab.offlineSwitchIsAutomatic', () {
    test('a move to Settings because Downloads is hidden is restored on reconnect', () {
      expect(
        NavigationTab.offlineSwitchIsAutomatic(
          previousTab: NavigationTabId.discover,
          offlineTab: NavigationTabId.settings,
        ),
        isTrue,
      );
    });

    test('staying on a tab that survives offline is not an automatic switch', () {
      expect(
        NavigationTab.offlineSwitchIsAutomatic(
          previousTab: NavigationTabId.settings,
          offlineTab: NavigationTabId.settings,
        ),
        isFalse,
      );
    });
  });
}
