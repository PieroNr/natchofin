import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/connection/connection.dart';
import 'package:natchofin/connection/connection_registry.dart';
import 'package:natchofin/database/app_database.dart';
import 'package:natchofin/focus/focusable_wrapper.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/profiles/active_profile_provider.dart';
import 'package:natchofin/profiles/profile.dart';
import 'package:natchofin/profiles/profile_avatar.dart';
import 'package:natchofin/profiles/profile_connection.dart';
import 'package:natchofin/profiles/profile_connection_registry.dart';
import 'package:natchofin/profiles/profile_registry.dart';
import 'package:natchofin/screens/profile/pin_entry_dialog.dart';
import 'package:natchofin/screens/profile/profile_detail_screen.dart';
import 'package:natchofin/screens/profile/profile_switch_screen.dart';
import 'package:natchofin/services/deep_links/deep_link.dart';
import 'package:natchofin/services/storage_service.dart';
import 'package:natchofin/theme/mono_theme.dart';
import 'package:natchofin/widgets/deep_link_dialog.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/prefs.dart';

/// Boots the picker over a fixed profile/connection set.
Future<void> _pumpPicker(
  WidgetTester tester, {
  required List<Profile> profiles,
  required List<Connection> connections,
  List<ProfileConnection> profileConnections = const [],
  String? activeProfileId,
  Map<String, DateTime> lastUsedAt = const {},
  bool settle = true,
}) async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final profileRegistry = _FakeProfileRegistry(db, profiles);
  final connectionRegistry = _FakeConnectionRegistry(db, connections);
  final profileConnectionRegistry = _FakeProfileConnectionRegistry(db, profileConnections);
  final storage = await StorageService.getInstance();
  if (activeProfileId != null) {
    await storage.setActiveProfileId(activeProfileId);
  }
  for (final entry in lastUsedAt.entries) {
    await storage.markProfileUsed(entry.key, entry.value);
  }
  final activeProfile = ActiveProfileProvider(
    registry: profileRegistry,
    connections: connectionRegistry,
    profileConnections: profileConnectionRegistry,
    storage: storage,
  );
  addTearDown(() async {
    activeProfile.dispose();
    await db.close();
  });

  // Boot initializes the provider before the picker is reachable; mirror that.
  await activeProfile.initialize();
  await tester.pumpWidget(
    TranslationProvider(
      child: MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          Provider<ProfileRegistry>.value(value: profileRegistry),
          Provider<ProfileConnectionRegistry>.value(value: profileConnectionRegistry),
          Provider<ConnectionRegistry>.value(value: connectionRegistry),
          ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfile),
        ],
        child: MaterialApp(theme: monoTheme(MonoPalette.dark), home: const ProfileSwitchScreen()),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    resetSharedPreferencesForTest();
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  testWidgets('D-pad can focus profile actions and open the manage menu', (tester) async {
    await _pumpPicker(
      tester,
      profiles: [Profile.local(id: 'local-owner', displayName: 'Owner', createdAt: DateTime(2026, 1, 1))],
      connections: const [],
    );

    expect(find.text('Owner'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ProfileTile:local-owner');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ProfileActions:local-owner');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text(t.profiles.manage), findsOneWidget);
    expect(find.text(t.profiles.delete), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('D-pad reaches Show profile link in the tile menu and opens the profile link', (tester) async {
    final owner = Profile.local(id: 'local-owner', displayName: 'Owner', createdAt: DateTime(2026, 1, 1));
    await _pumpPicker(tester, profiles: [owner], connections: const []);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // The menu opens on Manage; Show profile link is the next entry.
    expect(find.text(t.deepLinks.showProfileLink), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byType(ProfileLinkDialog), findsOneWidget);
    const link = 'natchofin://open?profile=local-owner';
    expect(find.text(link), findsOneWidget);
    final parsed = DeepLink.tryParse(link);
    expect(parsed, isA<OpenLink>());
    expect(resolveLinkProfile([owner], parsed!.profile!), owner);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('orders profiles by recent usage from storage', (tester) async {
    await _pumpPicker(
      tester,
      profiles: [
        Profile.local(id: 'local-owner', displayName: 'Owner', createdAt: DateTime(2026, 1, 1)),
        Profile.local(id: 'local-kids', displayName: 'Kids', createdAt: DateTime(2026, 1, 2)),
      ],
      connections: const [],
      lastUsedAt: {'local-kids': DateTime(2026, 1, 3)},
    );

    expect(tester.getTopLeft(find.text('Kids')).dy, lessThan(tester.getTopLeft(find.text('Owner')).dy));
  });

  testWidgets('passes derived Jellyfin avatar URLs only to linked profile tiles', (tester) async {
    final linkedProfile = Profile.local(id: 'local-linked', displayName: 'Linked', createdAt: DateTime(2026, 1, 1));
    final unlinkedProfile = Profile.local(
      id: 'local-unlinked',
      displayName: 'Unlinked',
      createdAt: DateTime(2026, 1, 2),
    );
    final jellyfin = JellyfinConnection(
      id: 'jf-machine/jf-user',
      baseUrl: 'https://jellyfin.example',
      serverName: 'Jellyfin',
      serverMachineId: 'jf-machine',
      userId: 'jf-user',
      userName: 'Linked',
      accessToken: 'secret-token',
      deviceId: 'device-1',
      primaryImageTag: 'primary-tag',
      createdAt: DateTime(2025, 12, 1),
    );
    final link = ProfileConnection(
      profileId: linkedProfile.id,
      connectionId: jellyfin.id,
      userIdentifier: jellyfin.userId,
    );
    await _pumpPicker(
      tester,
      profiles: [linkedProfile, unlinkedProfile],
      connections: [jellyfin],
      profileConnections: [link],
    );

    final linkedAvatar = tester.widget<ProfileAvatar>(
      find.byWidgetPredicate((widget) => widget is ProfileAvatar && widget.profile?.id == linkedProfile.id),
    );
    final unlinkedAvatar = tester.widget<ProfileAvatar>(
      find.byWidgetPredicate((widget) => widget is ProfileAvatar && widget.profile?.id == unlinkedProfile.id),
    );
    expect(linkedAvatar.avatarUrl, isNotNull);
    expect(
      linkedAvatar.avatarUrl,
      'https://jellyfin.example/Users/jf-user/Images/Primary?tag=primary-tag&maxWidth=240&maxHeight=240',
    );
    expect(unlinkedAvatar.avatarUrl, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('paints the recency order on the first frame that shows profiles', (tester) async {
    await _pumpPicker(
      tester,
      profiles: [
        Profile.local(id: 'local-owner', displayName: 'Owner', createdAt: DateTime(2026, 1, 1)),
        Profile.local(id: 'local-kids', displayName: 'Kids', createdAt: DateTime(2026, 1, 2)),
      ],
      connections: const [],
      lastUsedAt: {'local-kids': DateTime(2026, 1, 3)},
      settle: false,
    );

    // Frame-by-frame, not pumpAndSettle: the regression was an intermediate
    // order that only existed for one frame, which a settled assertion cannot
    // see (#1792).
    final paintedOrders = <String>[];
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      final order = _visibleProfileNames(tester);
      if (order.isNotEmpty) paintedOrders.add(order.join(','));
    }

    expect(paintedOrders, isNotEmpty, reason: 'the picker never painted a profile');
    expect(paintedOrders.toSet(), {'Kids,Owner'}, reason: 'the recency sort must not arrive a frame late');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ProfileTile:local-kids');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Manage on a PIN-protected non-active local profile requires its PIN', (tester) async {
    await _pumpPicker(
      tester,
      profiles: [
        Profile.local(id: 'local-owner', displayName: 'Owner', createdAt: DateTime(2026, 1, 1)),
        Profile.local(
          id: 'local-kids',
          displayName: 'Kids',
          pinHash: computePinHash('1234'),
          createdAt: DateTime(2026, 1, 2),
        ),
      ],
      connections: const [],
      activeProfileId: 'local-owner',
    );

    // Bounded pumps whenever the PIN dialog is open: its autofocused field's
    // cursor blink keeps scheduling frames, so pumpAndSettle never settles.
    await _openTileMenu(tester, 'Kids');
    await tester.tap(find.text(t.profiles.manage));
    await _pumpBounded(tester);

    expect(find.byType(PinEntryDialog), findsOneWidget, reason: 'Manage on a protected profile must ask for its PIN');
    expect(find.byType(ProfileDetailScreen), findsNothing);

    // A wrong PIN re-prompts with the retry error and never navigates.
    await tester.enterText(find.byType(TextField), '9999');
    await _pumpBounded(tester);

    expect(find.byType(PinEntryDialog), findsOneWidget);
    expect(find.text(t.profiles.incorrectPinTryAgain), findsOneWidget);
    expect(find.byType(ProfileDetailScreen), findsNothing);

    // Backing out of the retry leaves the picker unnavigated.
    await tester.tap(find.text(t.common.cancel));
    await _pumpBounded(tester);

    expect(find.byType(PinEntryDialog), findsNothing);
    expect(find.byType(ProfileDetailScreen), findsNothing);

    // The right PIN proceeds to the detail screen. Bounded pumps only from
    // here: the mounted detail screen never settles (indeterminate chrome),
    // so pumpAndSettle would run into the test timeout.
    await _openTileMenu(tester, 'Kids');
    await tester.tap(find.text(t.profiles.manage));
    await _pumpBounded(tester);
    await tester.enterText(find.byType(TextField), '1234');
    await _pumpBounded(tester);

    expect(find.byType(ProfileDetailScreen), findsOneWidget);

    // Pop the detail route before the shrink teardown so its subtree disposes
    // inside a live navigator rather than during a whole-tree unmount.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.pumpWidget(const SizedBox.shrink());
    // A duration pump: the detail screen's Drift stream builders schedule a
    // zero-duration close timer on unmount, and a bare pump does not elapse
    // fake time, so the timer would still be pending at the end-of-test check.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('Delete on a PIN-protected non-active local profile requires its PIN', (tester) async {
    await _pumpPicker(
      tester,
      profiles: [
        Profile.local(id: 'local-owner', displayName: 'Owner', createdAt: DateTime(2026, 1, 1)),
        Profile.local(
          id: 'local-kids',
          displayName: 'Kids',
          pinHash: computePinHash('1234'),
          createdAt: DateTime(2026, 1, 2),
        ),
      ],
      connections: const [],
      activeProfileId: 'local-owner',
    );

    // Bounded pumps while the PIN dialog is open — see the manage test.
    await _openTileMenu(tester, 'Kids');
    await tester.tap(find.text(t.profiles.delete));
    await _pumpBounded(tester);

    expect(find.byType(PinEntryDialog), findsOneWidget, reason: 'Delete on a protected profile must ask for its PIN');
    expect(find.text(t.profiles.deleteThisProfileTitle), findsNothing);

    // Cancelling the PIN prompt blocks the delete confirmation entirely.
    await tester.tap(find.text(t.common.cancel));
    await _pumpBounded(tester);

    expect(find.byType(PinEntryDialog), findsNothing);
    expect(find.text(t.profiles.deleteThisProfileTitle), findsNothing);

    // The right PIN reaches the confirmation; close it without deleting.
    await _openTileMenu(tester, 'Kids');
    await tester.tap(find.text(t.profiles.delete));
    await _pumpBounded(tester);
    await tester.enterText(find.byType(TextField), '1234');
    await _pumpBounded(tester);

    expect(find.text(t.profiles.deleteThisProfileTitle), findsOneWidget);

    await tester.tap(find.text(t.common.cancel));
    await _pumpBounded(tester);
    expect(find.text('Kids'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('Manage on an unprotected profile opens the detail screen without a PIN prompt', (tester) async {
    await _pumpPicker(
      tester,
      profiles: [Profile.local(id: 'local-owner', displayName: 'Owner', createdAt: DateTime(2026, 1, 1))],
      connections: const [],
    );

    await _openTileMenu(tester, 'Owner');
    await tester.tap(find.text(t.profiles.manage));
    // Bounded pumps only: the mounted detail screen never settles.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(PinEntryDialog), findsNothing);
    expect(find.byType(ProfileDetailScreen), findsOneWidget);

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}

/// Three bounded pumps covering a dialog/route transition without requiring
/// quiescence: a focused text field's cursor blink and a mounted
/// [ProfileDetailScreen] both keep scheduling work, so [WidgetTester
/// .pumpAndSettle] would hang until the test timeout.
Future<void> _pumpBounded(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Finder _tileFor(String displayName) {
  return find.ancestor(of: find.text(displayName), matching: find.byType(FocusableWrapper));
}

/// Opens the actions menu on the tile named [name] via its trailing button.
Future<void> _openTileMenu(WidgetTester tester, String name) async {
  await tester.tap(find.descendant(of: _tileFor(name), matching: find.byTooltip(t.profiles.manage)));
  await tester.pumpAndSettle();
}

/// Tile labels in painted order. Only the two names the reorder tests seed are
/// considered, so surrounding chrome text cannot pollute the sequence.
List<String> _visibleProfileNames(WidgetTester tester) {
  return tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data)
      .where((label) => label == 'Owner' || label == 'Kids')
      .cast<String>()
      .toList();
}

class _FakeProfileRegistry extends ProfileRegistry {
  final List<Profile> _profiles;

  _FakeProfileRegistry(super.db, this._profiles);

  @override
  Stream<List<Profile>> watchProfiles() => Stream.value(_profiles);

  @override
  Future<List<Profile>> list() async => _profiles;
}

class _FakeConnectionRegistry extends ConnectionRegistry {
  final List<Connection> _connections;

  _FakeConnectionRegistry(super.db, [this._connections = const []]);

  @override
  Stream<List<Connection>> watchConnections() => Stream.value(_connections);

  @override
  Future<List<Connection>> list() async => _connections;

  @override
  Future<Connection?> get(String id) async => _connections.where((conn) => conn.id == id).firstOrNull;
}

class _FakeProfileConnectionRegistry extends ProfileConnectionRegistry {
  final List<ProfileConnection> _profileConnections;

  _FakeProfileConnectionRegistry(super.db, [this._profileConnections = const []]);

  @override
  Stream<List<ProfileConnection>> watchAll() => Stream.value(_profileConnections);
}
