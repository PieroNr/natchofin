import 'dart:async';
import 'package:drift/native.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:natchofin/branding.dart';
import 'package:natchofin/media/ids.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/catalog_item_ref.dart';
import 'package:natchofin/models/catalog/catalog_item.dart';
import 'package:natchofin/models/catalog/catalog_metadata.dart';
import 'package:natchofin/providers/ready_asks_provider.dart';
import 'package:natchofin/connection/connection.dart';
import 'package:natchofin/focus/covered_route_focus_boundary.dart';
import 'package:natchofin/focus/input_mode_tracker.dart';
import 'package:natchofin/connection/connection_registry.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/focus/focusable_action_bar.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_hub.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/media/media_library.dart';
import 'package:natchofin/media/media_server_client.dart';
import 'package:natchofin/media/server_capabilities.dart';
import 'package:natchofin/mixins/refreshable.dart';
import 'package:natchofin/profiles/active_profile_provider.dart';
import 'package:natchofin/profiles/profile.dart';
import 'package:natchofin/profiles/profile_connection.dart';
import 'package:natchofin/profiles/profile_connection_registry.dart';
import 'package:natchofin/profiles/profile_registry.dart';
import 'package:natchofin/providers/companion_remote_provider.dart';
import 'package:natchofin/providers/discover_provider.dart';
import 'package:natchofin/providers/hidden_libraries_provider.dart';
import 'package:natchofin/providers/libraries_provider.dart';
import 'package:natchofin/providers/multi_server_provider.dart';
import 'package:natchofin/screens/discover_screen.dart';
import 'package:natchofin/screens/main_screen.dart';
import 'package:natchofin/services/multi_server_manager.dart';
import 'package:natchofin/services/settings_service.dart';
import 'package:natchofin/services/storage_service.dart';
import 'package:natchofin/theme/mono_theme.dart';
import 'package:natchofin/utils/platform_detector.dart';
import 'package:natchofin/watch_together/watch_together.dart';
import 'package:natchofin/widgets/side_navigation_rail.dart';
import 'package:natchofin/widgets/tv_browse_rail.dart';
import 'package:natchofin/widgets/system_clock.dart';
import 'package:provider/provider.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/media_items.dart';
import '../test_helpers/multi_server_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => initializeDateFormatting('en'));

  setUp(() {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    TvDetectionService.debugSetAppleTVOverride(true);
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  tearDown(() {
    TvDetectionService.debugSetAppleTVOverride(null);
  });

  testWidgets('the home clock is TV-only chrome', (tester) async {
    await _pumpDiscoverShell(tester, isTv: false);
    expect(find.text(t.discover.title), findsOneWidget);
    expect(
      find.byType(SystemClock),
      findsNothing,
      reason: 'a phone status bar and a desktop menu bar already show the time',
    );
    await tester.pumpWidget(const SizedBox());

    await _pumpDiscoverShell(tester, isTv: true);
    expect(find.byType(SystemClock), findsOneWidget, reason: 'a fullscreen leanback app hides the system clock');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home offers neither Watch Together nor the companion remote', (tester) async {
    await _pumpDiscoverShell(tester, isTv: true);
    final bar = find.byType(FocusableActionBar).first;
    expect(find.descendant(of: bar, matching: find.byTooltip(t.watchTogether.title)), findsNothing);
    expect(find.descendant(of: bar, matching: find.byTooltip(t.companionRemote.title)), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'clicking the Watch Together participant count opens Watch Together (#2846)',
    skip: !watchTogetherEnabled,
    (tester) async {
      await _pumpDiscoverShell(tester, isTv: false, watchTogether: _InSessionWatchTogether(participantCount: 3));
      final badge = find.descendant(of: find.byType(FocusableActionBar), matching: find.text('3'));
      expect(badge, findsOneWidget);

      // Click where the badge is drawn; the button underneath must take it.
      await tester.tapAt(tester.getCenter(badge));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(WatchTogetherScreen), findsOneWidget, reason: 'the badge sits on the button it labels');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('my requests, with their status, lead the Home rows once Home loads', (tester) async {
    var fetched = 0;
    final readyAsks = ReadyAsksProvider(
      readyAsks: () => null,
      myAsks: () => () async {
        fetched++;
        return [
          const CatalogItem(
            source: CatalogSourceId.holyarrs,
            kind: MediaKind.movie,
            title: 'Dune',
            ids: CatalogItemIds(tmdb: 1),
            serverState: CatalogServerState(request: CatalogRequestState.pending),
          ),
        ];
      },
      match: (_) async => (
        items: const <MediaItem>[],
        succeededServerIds: const <String>{},
        cancelledServerIds: const <String>{},
        failedServerIds: const <String>{},
        unqueriedServerIds: const <String>{},
      ),
    );
    addTearDown(readyAsks.dispose);

    final gated = await _pumpGatedDiscover(tester, readyAsks: readyAsks);
    await gated.landItems(tester);
    await tester.pump();

    expect(fetched, greaterThan(0));
    final hubs = tester.widget<TvBrowseRail>(find.byType(TvBrowseRail)).hubs;
    expect(hubs.first.title, t.discover.myAsks);
    expect(hubs.first.items.single.title, 'Dune');
    expect(hubs.first.items.single.catalogItem?.serverState?.request, CatalogRequestState.pending);
    expect(hubs.map((h) => h.title), contains('Recommended'));
  });

  testWidgets('a pending TV rail focus is dropped once the user has moved to the sidebar', (tester) async {
    // The first load arms "focus the rail when it has hubs"; an empty-items
    // hub keeps it armed because the rail has nothing to render yet. Items
    // landing on a later pass must not pull focus off a sidebar item the
    // user has since navigated to.
    final gated = await _pumpGatedDiscover(tester);
    gated.sidebarItem.requestFocus();
    await tester.pump();

    await gated.landItems(tester);

    expect(find.byType(TvBrowseRail), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus,
      same(gated.sidebarItem),
      reason: 'items landing must not steal the sidebar',
    );
  });

  testWidgets('a settled-empty first load parks on the toolbar and still claims the rail when hubs land', (
    tester,
  ) async {
    // Startup shape: the first pass found nothing to show. Focus rests on the
    // toolbar — the only control, and home of the profile menu (#3117) — and
    // the rail keeps its initial-focus claim for when hubs arrive.
    final gated = await _pumpGatedDiscover(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');

    await gated.landItems(tester);

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });

  testWidgets('an explicit tab handoff claims the rail while focus still sits on the sidebar', (tester) async {
    // Sidebar → Home: MainScreen calls focusActiveTabIfReady() without moving
    // focus off the sidebar item that selected the tab. Focus resting there
    // is the handoff in flight, not the user navigating away.
    final gated = await _pumpGatedDiscover(tester);
    await gated.landItems(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');

    gated.sidebarItem.requestFocus();
    await tester.pump();
    (tester.state(find.byType(DiscoverScreen)) as FocusableTab).focusActiveTabIfReady();
    await tester.pump();
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });

  testWidgets('a handoff to an empty Home parks on the toolbar and claims the rail when hubs land', (tester) async {
    // Sidebar → Home with nothing to show (#3117): the claim rests on the
    // toolbar, where the profile menu is, instead of leaving the D-pad on a
    // bare scope. Items landing later still honor it — focus has not moved.
    final gated = await _pumpGatedDiscover(tester);
    gated.sidebarItem.requestFocus();
    await tester.pump();
    (tester.state(find.byType(DiscoverScreen)) as FocusableTab).focusActiveTabIfReady();
    await tester.pump();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');

    await gated.landItems(tester);

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });

  testWidgets('a handoff claim lapses once the user moves to another sidebar item', (tester) async {
    final gated = await _pumpGatedDiscover(tester);
    gated.sidebarItem.requestFocus();
    await tester.pump();
    (tester.state(find.byType(DiscoverScreen)) as FocusableTab).focusActiveTabIfReady();
    await tester.pump();

    gated.otherSidebarItem.requestFocus();
    await tester.pump();

    await gated.landItems(tester);

    expect(find.byType(TvBrowseRail), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus,
      same(gated.otherSidebarItem),
      reason: 'the user navigated on; do not yank focus',
    );
  });

  testWidgets('the first-load rail claim made under a root route lands when it pops (#2817)', (tester) async {
    final gated = await _pumpGatedDiscover(tester, underRootCover: true);
    await gated.landItems(tester);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'root_cover',
      reason: 'the claim must not steal the covering route',
    );

    gated.rootNavigator!.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });

  testWidgets('the profile menu is reachable with the D-pad from an empty TV Home (#3117)', (tester) async {
    await _pumpGatedDiscover(tester);
    final lastAction = tester.widget<FocusableActionBar>(find.byType(FocusableActionBar)).actions.length - 1;
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');

    for (var i = 0; i < lastAction; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[$lastAction]');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'ActionBar[$lastAction]',
      reason: 'with no rail below, Down must not drop focus',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(t.profiles.sectionTitle), findsWidgets);
  });

  testWidgets('hubs landing later leave focus on the toolbar control the user moved to', (tester) async {
    final gated = await _pumpGatedDiscover(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[1]');

    await gated.landItems(tester);

    expect(find.byType(TvBrowseRail), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'ActionBar[1]',
      reason: 'the user navigated on; do not yank focus',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });

  testWidgets('an empty first load under a root route parks on the toolbar when it pops', (tester) async {
    final gated = await _pumpGatedDiscover(tester, underRootCover: true);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'root_cover');

    gated.rootNavigator!.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');
  });

  testWidgets('a TV Home with no servers parks on Retry, which reaches the toolbar and the sidebar', (tester) async {
    final gated = await _pumpGatedDiscover(tester, serverOnline: false);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'discover_tv_retry');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'discover_tv_retry');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(gated.sidebarItem));
  });

  testWidgets('Retry hands focus to the rail once the server is back', (tester) async {
    final gated = await _pumpGatedDiscover(tester, serverOnline: false);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'discover_tv_retry');

    // The provider reads the manager's online set live; no status emit needed.
    gated.manager.debugRegisterClientForTesting(gated.client);
    gated.stockItems();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    gated.client.release();
    await tester.pump();
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });
}

class _GatedDiscover {
  _GatedDiscover({
    required this.client,
    required this.manager,
    required this.sidebarItem,
    required this.otherSidebarItem,
    this.rootNavigator,
  });

  final _GatedHubsFakeClient client;
  final MultiServerManager manager;

  /// Also where the screen's sidebar handoff lands.
  final FocusNode sidebarItem;
  final FocusNode otherSidebarItem;

  /// Set with `underRootCover`; popping it uncovers the screen.
  final GlobalKey<NavigatorState>? rootNavigator;

  /// Replace the empty-items hub with a populated one for the next pass.
  void stockItems() {
    client.hubs
      ..clear()
      ..add(
        MediaHub(
          id: 'hub_1',
          title: 'Recommended',
          type: 'movie',
          items: [
            testMediaItem(id: 'movie_1', backend: MediaBackend.jellyfin, kind: MediaKind.movie, title: 'Movie 1'),
          ],
          size: 1,
        ),
      );
  }

  /// Stock items and run a full pass.
  Future<void> landItems(WidgetTester tester) async {
    stockItems();
    // skipOffstage: a covering root route leaves the screen offstage.
    (tester.state(find.byType(DiscoverScreen, skipOffstage: false)) as FullRefreshable).fullRefresh();
    await tester.pump();
    client.release();
    await tester.pump();
    await tester.pump();
  }
}

/// Mounts a TV [DiscoverScreen] beside a sidebar stand-in and completes its
/// first load with a hub that has no items, so the rail has nothing to render
/// and the screen's "focus the rail when ready" request stays armed.
///
/// [underRootCover] mounts it the way the profile session does — behind a
/// [CoveredRouteFocusBoundary] and a nested navigator — and pushes a route on
/// the root navigator before that first load lands, as when a profile chosen
/// in the root picker remounts the session beneath it.
///
/// [serverOnline] false registers the server as unreachable, so the first pass
/// fails with no servers and the screen shows its error state instead.
Future<_GatedDiscover> _pumpGatedDiscover(
  WidgetTester tester, {
  bool underRootCover = false,
  bool serverOnline = true,
  ReadyAsksProvider? readyAsks,
}) async {
  await SettingsService.getInstance();
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 720);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });

  final client = _GatedHubsFakeClient(
    hubs: [MediaHub(id: 'hub_1', title: 'Recommended', type: 'movie', items: const [], size: 0)],
  );
  final multiServer = testMultiServer(clients: [client], offline: serverOnline ? const [] : [client]);
  final multiServerProvider = multiServer.provider;
  final hiddenLibrariesProvider = HiddenLibrariesProvider();
  final librariesProvider = LibrariesProvider();
  final watchTogetherProvider = WatchTogetherProvider();
  final companionRemoteProvider = CompanionRemoteProvider();
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final connectionRegistry = _FakeConnectionRegistry(db);
  final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
  final storage = await StorageService.getInstance();
  final activeProfileProvider = ActiveProfileProvider(
    registry: _FakeProfileRegistry(db),
    connections: connectionRegistry,
    profileConnections: profileConnectionRegistry,
    storage: storage,
  );
  final discoverProvider = DiscoverProvider(
    multiServerProvider,
    hiddenLibrariesProvider,
    librariesProvider,
    profileId: null,
    isProfileBinding: () => false,
  );
  final sidebarItem = FocusNode(debugLabel: 'sidebar_item');
  final otherSidebarItem = FocusNode(debugLabel: 'other_sidebar_item');
  final cover = FocusNode(debugLabel: 'root_cover');
  final rootNavigator = underRootCover ? GlobalKey<NavigatorState>() : null;
  addTearDown(() async {
    sidebarItem.dispose();
    otherSidebarItem.dispose();
    cover.dispose();
    discoverProvider.dispose();
    activeProfileProvider.dispose();
    companionRemoteProvider.dispose();
    watchTogetherProvider.dispose();
    librariesProvider.dispose();
    hiddenLibrariesProvider.dispose();
    // multiServerProvider + its manager are torn down by testMultiServer.
    await db.close();
  });

  final shell = Row(
    children: [
      Column(
        children: [
          Focus(focusNode: sidebarItem, child: const SizedBox(width: 80, height: 360)),
          Focus(focusNode: otherSidebarItem, child: const SizedBox(width: 80, height: 360)),
        ],
      ),
      MainScreenFocusScope(
        focusSidebar: sidebarItem.requestFocus,
        sideNavigationWidth: SideNavigationRailState.expandedWidth,
        reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
        foregroundLeft: 80,
        foregroundWidth: 1200,
        viewportWidth: 1280,
        child: const SizedBox(width: 1200, height: 720, child: DiscoverScreen()),
      ),
    ],
  );
  await tester.pumpWidget(
    TranslationProvider(
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
          ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
          ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
          ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
          ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
          ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
          ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
          if (readyAsks != null) ChangeNotifierProvider<ReadyAsksProvider>.value(value: readyAsks),
        ],
        child: InputModeTracker(
          child: MaterialApp(
            navigatorKey: rootNavigator,
            theme: monoTheme(MonoPalette.dark),
            home: rootNavigator == null
                ? shell
                : CoveredRouteFocusBoundary(
                    child: Navigator(onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => shell)),
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  if (rootNavigator != null) {
    rootNavigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Focus(focusNode: cover, autofocus: true, child: const SizedBox.expand()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
  client.release();
  await tester.pump();
  await tester.pump();
  if (readyAsks == null) {
    expect(
      find.byType(TvBrowseRail, skipOffstage: false),
      findsNothing,
      reason: 'an empty-items hub gives the rail nothing to show',
    );
  }
  return _GatedDiscover(
    client: client,
    manager: multiServer.manager,
    sidebarItem: sidebarItem,
    otherSidebarItem: otherSidebarItem,
    rootNavigator: rootNavigator,
  );
}

/// Mounts [DiscoverScreen] in the smallest graph both layout branches need, so
/// one test can compare the TV and non-TV chrome without rebuilding it twice.
/// Takes ownership of [watchTogether].
Future<void> _pumpDiscoverShell(WidgetTester tester, {required bool isTv, WatchTogetherProvider? watchTogether}) async {
  TvDetectionService.debugSetAppleTVOverride(isTv);
  await SettingsService.getInstance();
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 720);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });

  final client = _FakeMediaServerClient(hubs: const []);
  final manager = MultiServerManager()..debugRegisterClientForTesting(client);
  final multiServerProvider = testMultiServerProvider(manager);
  final hiddenLibrariesProvider = HiddenLibrariesProvider();
  final librariesProvider = LibrariesProvider();
  final watchTogetherProvider = watchTogether ?? WatchTogetherProvider();
  final companionRemoteProvider = CompanionRemoteProvider();

  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final storage = await StorageService.getInstance();
  final connectionRegistry = _FakeConnectionRegistry(db);
  final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
  final activeProfileProvider = ActiveProfileProvider(
    registry: _FakeProfileRegistry(db),
    connections: connectionRegistry,
    profileConnections: profileConnectionRegistry,
    storage: storage,
  );
  final discoverProvider = DiscoverProvider(
    multiServerProvider,
    hiddenLibrariesProvider,
    librariesProvider,
    profileId: null,
    isProfileBinding: () => activeProfileProvider.isBinding,
  );

  addTearDown(() async {
    discoverProvider.dispose();
    activeProfileProvider.dispose();
    companionRemoteProvider.dispose();
    watchTogetherProvider.dispose();
    librariesProvider.dispose();
    hiddenLibrariesProvider.dispose();
    multiServerProvider.dispose();
    await db.close();
  });

  await tester.pumpWidget(
    TranslationProvider(
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
          ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
          ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
          ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
          ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
          ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
          ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
        ],
        child: InputModeTracker(
          child: MaterialApp(
            theme: monoTheme(MonoPalette.dark),
            home: MainScreenFocusScope(
              focusSidebar: () {},
              sideNavigationWidth: SideNavigationRailState.expandedWidth,
              reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
              foregroundLeft: 0,
              foregroundWidth: 1280,
              viewportWidth: 1280,
              child: const DiscoverScreen(),
            ),
          ),
        ),
      ),
    ),
  );

  // Bounded pumps only: the hero runs periodic auto-scroll timers, so
  // pumpAndSettle would never settle.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

class _FakeMediaServerClient implements MediaServerClient {
  final List<MediaHub> hubs;
  List<MediaItem> continueWatching;

  // ignore: unused_element_parameter
  _FakeMediaServerClient({required this.hubs, this.continueWatching = const []});

  @override
  ServerId get serverId => ServerId('server_1');

  @override
  String? get serverName => 'Server';

  @override
  MediaBackend get backend => MediaBackend.jellyfin;

  @override
  ServerCapabilities get capabilities => ServerCapabilities.plex;

  @override
  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}}) async =>
      continueWatching;

  @override
  Future<List<MediaHub>> fetchGlobalHubs({
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    HubFetchDiagnostics? diagnostics,
  }) async => hubs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Hub client that holds each fetch open until [release], so a test can act
/// while a Discover load pass is genuinely in flight.
class _GatedHubsFakeClient implements MediaServerClient {
  _GatedHubsFakeClient({required this.hubs});

  final List<MediaHub> hubs;
  int hubCalls = 0;
  final _gates = <Completer<List<MediaHub>>>[];

  void release() {
    for (final gate in _gates.where((g) => !g.isCompleted)) {
      gate.complete(hubs);
    }
  }

  @override
  ServerId get serverId => ServerId('server_1');

  @override
  String? get serverName => 'Server';

  @override
  MediaBackend get backend => MediaBackend.jellyfin;

  @override
  ServerCapabilities get capabilities => ServerCapabilities.plex;

  @override
  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}}) async =>
      const [];

  @override
  Future<List<MediaLibrary>> fetchLibraries() async => const [];

  @override
  Future<List<MediaHub>> fetchGlobalHubs({
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    HubFetchDiagnostics? diagnostics,
  }) {
    hubCalls++;
    final gate = Completer<List<MediaHub>>();
    _gates.add(gate);
    return gate.future;
  }

  /// Reached by `MultiServerManager.dispose()` via `_closeClientGracefully`.
  /// Releases any gate still open so teardown cannot leave a fetch hanging.
  @override
  void close() => release();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProfileRegistry extends ProfileRegistry {
  _FakeProfileRegistry(super.db);

  @override
  Stream<List<Profile>> watchProfiles() => Stream.value(const []);

  @override
  Future<List<Profile>> list() async => const [];
}

class _FakeConnectionRegistry extends ConnectionRegistry {
  _FakeConnectionRegistry(super.db);

  @override
  Stream<List<Connection>> watchConnections() => Stream.value(const []);

  @override
  Future<List<Connection>> list() async => const [];
}

class _FakeProfileConnectionRegistry extends ProfileConnectionRegistry {
  _FakeProfileConnectionRegistry(super.db);

  @override
  Stream<List<ProfileConnection>> watchAll() => Stream.value(const []);
}

/// A joined room with [participantCount] people, for chrome that only reads
/// the session summary.
class _InSessionWatchTogether extends WatchTogetherProvider {
  _InSessionWatchTogether({required this.participantCount});

  @override
  final int participantCount;

  @override
  bool get isInSession => true;
}
