import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/media/ids.dart';
import 'package:natchofin/media/media_backend.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/models/download_models.dart';
import 'package:natchofin/providers/download_provider.dart';
import 'package:natchofin/screens/downloads/download_expiry_badge.dart';
import 'package:natchofin/services/download_manager_service.dart';
import 'package:natchofin/services/download_storage_service.dart';
import 'package:natchofin/services/jellyfin_api_cache.dart';
import 'package:provider/provider.dart';
import '../../test_helpers/media_items.dart';

void main() {
  late AppDatabase db;
  late DownloadManagerService manager;

  setUp(() async {
    await LocaleSettings.setLocale(AppLocale.fr);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    JellyfinApiCache.initialize(db);
    manager = DownloadManagerService(
      database: db,
      storageService: DownloadStorageService.instance,
      clientResolver: (serverId, {clientScopeId}) => null,
    )..recoveryFuture = Future<void>.value();
  });

  tearDown(() async {
    LocaleSettings.setLocaleSync(AppLocale.en);
    manager.dispose();
    await db.close();
  });

  testWidgets('une carte de série affiche l\'échéance de son épisode le plus ancien', (tester) async {
    final now = DateTime.now();
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
    final show = testMediaItem(
      id: 'serie',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'Série',
      serverId: ServerId('srv'),
    );
    final episode1 = testMediaItem(
      id: 'e1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'E1',
      parentId: 'saison',
      grandparentId: 'serie',
      serverId: ServerId('srv'),
    );
    final episode2 = testMediaItem(
      id: 'e2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'E2',
      parentId: 'saison',
      grandparentId: 'serie',
      serverId: ServerId('srv'),
    );
    late DownloadProvider provider;
    await tester.runAsync(() async {
      provider = DownloadProvider.forTesting(downloadManager: manager, database: db);
      await provider.ensureInitialized();
    });
    provider.debugSeedState(
      downloads: {
        'srv:e1': DownloadProgress(
          globalKey: 'srv:e1',
          status: DownloadStatus.completed,
          downloadedAt: ago(const Duration(days: 5, hours: 1)),
        ),
        'srv:e2': DownloadProgress(
          globalKey: 'srv:e2',
          status: DownloadStatus.completed,
          downloadedAt: ago(const Duration(days: 1)),
        ),
      },
      metadata: {'srv:serie': show, 'srv:e1': episode1, 'srv:e2': episode2},
      ownedDownloadKeys: {'srv:e1', 'srv:e2'},
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<DownloadProvider>.value(
        value: provider,
        child: MaterialApp(
          home: Scaffold(body: DownloadExpiryBadge(item: show)),
        ),
      ),
    );

    expect(find.text('Expire dans 2 j'), findsOneWidget);
    provider.dispose();
  });
}
