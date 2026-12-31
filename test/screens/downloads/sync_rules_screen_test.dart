import 'dart:async';
import 'package:drift/native.dart';
import 'package:natchofin/media/ids.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/connection/connection.dart';
import 'package:natchofin/connection/connection_registry.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/focus/input_mode_tracker.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/providers/download_provider.dart';
import 'package:natchofin/providers/multi_server_provider.dart';
import 'package:natchofin/screens/downloads/sync_rules_screen.dart';
import 'package:natchofin/services/data_aggregation_service.dart';
import 'package:natchofin/services/download_manager_service.dart';
import 'package:natchofin/services/download_storage_service.dart';
import 'package:natchofin/services/jellyfin_api_cache.dart';
import 'package:natchofin/services/multi_server_manager.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/prefs.dart';
import '../../test_helpers/media_items.dart';
import '../../test_helpers/multi_server_fixtures.dart';

MediaItem _show(ServerId serverId, String ratingKey, String title) {
  return testMediaItem(
    id: ratingKey,
    backend: MediaBackend.jellyfin,
    kind: MediaKind.show,
    title: title,
    serverId: serverId,
  );
}

MediaItem _playlist(ServerId serverId, String ratingKey, String title) {
  return testMediaItem(
    id: ratingKey,
    backend: MediaBackend.jellyfin,
    kind: MediaKind.playlist,
    title: title,
    serverId: serverId,
  );
}

class _FakeConnectionRegistry extends ConnectionRegistry {
  _FakeConnectionRegistry(super.db, this.connections);

  final List<Connection> connections;
  int watchCalls = 0;

  @override
  Stream<List<Connection>> watchConnections() {
    watchCalls++;
    return Stream.value(connections);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DownloadProvider downloadProvider;
  late DownloadManagerService downloadManager;
  late MultiServerManager serverManager;
  MultiServerProvider? multiServerProvider;
  late _FakeConnectionRegistry connectionRegistry;
  late List<Connection> connections;

  setUp(() async {
    resetSharedPreferencesForTest();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    JellyfinApiCache.initialize(db);
    downloadManager = DownloadManagerService(
      database: db,
      storageService: DownloadStorageService.instance,
      clientResolver: (serverId, {clientScopeId}) => null,
    );
    downloadProvider = DownloadProvider.forTesting(downloadManager: downloadManager, database: db);
    await downloadProvider.ensureInitialized();
    serverManager = MultiServerManager();
    connections = [];
    connectionRegistry = _FakeConnectionRegistry(db, connections);
  });

  tearDown(() async {
    downloadProvider.dispose();
    multiServerProvider?.dispose();
    await db.close();
  });

  Future<void> insertRule(ServerId serverId, String ratingKey) {
    return downloadProvider.createSyncRule(
      serverId: serverId,
      ratingKey: ratingKey,
      targetType: 'show',
      episodeCount: 5,
    );
  }

  Future<void> insertPlaylistRule(ServerId serverId, String ratingKey) {
    return downloadProvider.createSyncRule(
      serverId: serverId,
      ratingKey: ratingKey,
      targetType: 'playlist',
      episodeCount: 0,
    );
  }

  Future<void> pumpScreen(WidgetTester tester, {bool keyboardMode = false}) async {
    downloadProvider.debugSeedState(
      metadata: {
        'plex-srv:show-1': _show(ServerId('plex-srv'), 'show-1', 'Plex Show'),
        'jf-machine:show-2': _show(ServerId('jf-machine'), 'show-2', 'Jellyfin Show'),
        'auth-jf:show-3': _show(ServerId('auth-jf'), 'show-3', 'Auth Show'),
        'unknown-srv:show-4': _show(ServerId('unknown-srv'), 'show-4', 'Unknown Show'),
        'playlist-srv:playlist-1': _playlist(ServerId('playlist-srv'), 'playlist-1', 'Road Trip'),
      },
    );

    Widget buildScreen() => MultiProvider(
      providers: [
        Provider<ConnectionRegistry>.value(value: connectionRegistry),
        ChangeNotifierProvider<DownloadProvider>.value(value: downloadProvider),
        ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider!),
      ],
      child: const MaterialApp(home: SyncRulesScreen()),
    );

    if (!keyboardMode) {
      await tester.pumpWidget(buildScreen());
      await tester.pump();
      return;
    }

    final showScreen = ValueNotifier(false);
    addTearDown(showScreen.dispose);
    await tester.pumpWidget(
      InputModeTracker(
        child: ValueListenableBuilder<bool>(
          valueListenable: showScreen,
          builder: (context, show, _) => show ? buildScreen() : const MaterialApp(home: SizedBox.shrink()),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    showScreen.value = true;
    await tester.pumpAndSettle();
  }

  String? primaryFocusLabel() => FocusManager.instance.primaryFocus?.debugLabel;

  testWidgets('removes orphaned sync rules from the sync rules screen', (tester) async {
    multiServerProvider = testMultiServerProvider(serverManager);
    await insertRule(ServerId('orphan-srv'), '76672');

    await pumpScreen(tester);

    expect(find.text('76672'), findsOneWidget);

    await tester.drag(find.text('76672'), const Offset(-140, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sync_rule_swipe_delete')));
    await tester.pumpAndSettle();

    expect(find.text('Stop syncing "76672"? Downloaded episodes will be kept.'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Remove sync rule'));
    await tester.pumpAndSettle();

    expect(downloadProvider.syncRules, isEmpty);
    expect(find.text('76672'), findsNothing);
    expect(find.text('No sync rules'), findsOneWidget);
  });

  testWidgets('playlist rule removal exposes and runs the destructive cleanup choice', (tester) async {
    multiServerProvider = MultiServerProvider(serverManager, DataAggregationService(serverManager));
    await insertPlaylistRule(ServerId('playlist-srv'), 'playlist-1');
    final ruleKey = downloadProvider.syncRuleKeyFor(ServerId('playlist-srv'), 'playlist-1');
    await db.markSyncRuleDownloadLinksInitialized(ruleKey);

    await pumpScreen(tester);
    await tester.drag(find.text('Road Trip'), const Offset(-140, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sync_rule_swipe_delete')));
    await tester.pumpAndSettle();

    expect(find.text('Stop syncing "Road Trip"?'), findsOneWidget);
    final toggle = tester.widget<SwitchListTile>(
      find.descendant(
        of: find.byKey(const ValueKey('delete_sync_rule_downloads')),
        matching: find.byType(SwitchListTile),
      ),
    );
    expect(toggle.value, isFalse);

    final removalCompleted = Completer<void>();
    void handleRemoval() {
      if (!downloadProvider.hasSyncRule(ruleKey) && !removalCompleted.isCompleted) {
        removalCompleted.complete();
      }
    }

    downloadProvider.addListener(handleRemoval);
    addTearDown(() => downloadProvider.removeListener(handleRemoval));

    await tester.tap(find.byKey(const ValueKey('delete_sync_rule_downloads')));
    await tester.pump();
    expect(
      tester
          .widget<SwitchListTile>(
            find.descendant(
              of: find.byKey(const ValueKey('delete_sync_rule_downloads')),
              matching: find.byType(SwitchListTile),
            ),
          )
          .value,
      isTrue,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Remove sync rule'));
    await tester.runAsync(() => removalCompleted.future.timeout(const Duration(seconds: 5)));
    await tester.pumpAndSettle();

    expect(await db.getSyncRule(ruleKey), isNull);
    expect(find.text('Sync rule and associated downloads removed'), findsOneWidget);
  });

  testWidgets('provider rebuilds reuse the connection stream subscription', (tester) async {
    multiServerProvider = testMultiServerProvider(serverManager);
    await insertRule(ServerId('orphan-srv'), '76672');
    await pumpScreen(tester);

    expect(connectionRegistry.watchCalls, 1);
    await downloadProvider.updateSyncRuleOptions(downloadProvider.syncRules.keys.single, episodeCount: 6);
    await tester.pump();

    expect(connectionRegistry.watchCalls, 1);
  });

  testWidgets('does not autofocus the first sync rule in pointer mode', (tester) async {
    multiServerProvider = testMultiServerProvider(serverManager);
    await insertRule(ServerId('orphan-srv'), '76672');
    FocusManager.instance.primaryFocus?.unfocus();

    await pumpScreen(tester);
    await tester.pumpAndSettle();

    expect(primaryFocusLabel(), isNot('sync_rule_row'));
  });

  testWidgets('keyboard navigation reaches and toggles the sync rule switch', (tester) async {
    multiServerProvider = testMultiServerProvider(serverManager);
    await insertRule(ServerId('orphan-srv'), '76672');

    await pumpScreen(tester, keyboardMode: true);

    expect(primaryFocusLabel(), 'sync_rule_row');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(primaryFocusLabel(), 'sync_rule_switch');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(downloadProvider.syncRules.values.single.enabled, isFalse);
  });

  testWidgets('keyboard navigation reaches the remove action of a list sync rule', (tester) async {
    multiServerProvider = testMultiServerProvider(serverManager);
    await insertPlaylistRule(ServerId('playlist-srv'), 'playlist-1');

    await pumpScreen(tester, keyboardMode: true);
    expect(primaryFocusLabel(), 'sync_rule_row');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(primaryFocusLabel(), 'sync_rule_switch');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(primaryFocusLabel(), 'sync_rule_remove');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Stop syncing "Road Trip"?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Remove sync rule'));
    await tester.pumpAndSettle();

    expect(downloadProvider.syncRules, isEmpty);
    expect(find.text('No sync rules'), findsOneWidget);
  });

  testWidgets('setting sync rule count to zero removes the rule', (tester) async {
    multiServerProvider = testMultiServerProvider(serverManager);
    await insertRule(ServerId('orphan-srv'), '76672');

    await pumpScreen(tester, keyboardMode: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('Stop syncing "76672"? Downloaded episodes will be kept.'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(downloadProvider.syncRules, isEmpty);
    expect(find.text('No sync rules'), findsOneWidget);
  });
}
