import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../i18n/strings.g.dart';
import '../../mixins/refreshable.dart';
import '../../mixins/tab_visibility_aware.dart';
import '../../models/catalog/catalog_item.dart';
import '../../models/catalog/catalog_metadata.dart';
import '../../providers/catalog_sources_provider.dart';
import '../../services/catalog/holyarrs_catalog_source.dart';
import '../../services/holyarrs/holyarrs_messages.dart';
import '../../services/settings_service.dart';
import '../../utils/catalog_navigation_helper.dart';
import '../settings/holyarrs_sign_in_dialog.dart';
import '../../widgets/desktop_app_bar.dart';
import '../../widgets/focusable_media_card.dart';
import '../../widgets/focusable_tab_chip.dart';
import '../../widgets/media_card_sliver_layout.dart';
import '../../widgets/system_clock.dart';
import '../libraries/state_messages.dart';
import '../main_screen.dart';

/// Filtre de la vue Demandes.
enum AsksFilter { all, pending, approved, declined }

/// Toutes mes demandes HolyArrs, avec leur pastille d'état et un filtre.
/// Rechargées à chaque affichage de l'onglet et au retour d'une fiche.
class AsksScreen extends StatefulWidget {
  const AsksScreen({super.key});

  @override
  State<AsksScreen> createState() => AsksScreenState();
}

class AsksScreenState extends State<AsksScreen> with TabVisibilityAware, FocusableTab {
  List<CatalogItem>? _items;
  String? _error;
  AsksFilter _filter = AsksFilter.all;
  bool _opening = false;
  // Focus demandé avant la fin du premier chargement : posé dès l'arrivée des données.
  bool _focusWhenLoaded = false;
  int _loadGeneration = 0;

  final _firstNode = FocusNode(debugLabel: 'AsksFirst');
  final _retryNode = FocusNode(debugLabel: 'AsksRetry');
  late final Map<AsksFilter, FocusNode> _chipNodes = {
    AsksFilter.all: FocusNode(debugLabel: 'AsksChipAll'),
    AsksFilter.pending: FocusNode(debugLabel: 'AsksChipPending'),
    AsksFilter.approved: FocusNode(debugLabel: 'AsksChipApproved'),
    AsksFilter.declined: FocusNode(debugLabel: 'AsksChipDeclined'),
  };

  HolyArrsCatalogSource? get _source {
    try {
      return context.read<CatalogSourcesProvider>().connectedSources.whereType<HolyArrsCatalogSource>().firstOrNull;
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _firstNode.dispose();
    _retryNode.dispose();
    for (final node in _chipNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final source = _source;
    if (source == null) return;
    final generation = ++_loadGeneration;
    try {
      final items = await source.fetchMyAsks();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _items = items;
        _error = null;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      // Une liste déjà affichée vaut mieux qu'un écran d'erreur.
      if (_items == null) setState(() => _error = holyArrsErrorMessage(e));
    }
    if (_focusWhenLoaded) {
      _focusWhenLoaded = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) focusActiveTabIfReady();
      });
    }
  }

  Future<void> _retry() async {
    setState(() => _error = null);
    await _load();
    if (mounted) WidgetsBinding.instance.addPostFrameCallback((_) => focusActiveTabIfReady());
  }

  @override
  void onTabShown() => unawaited(_load());

  @override
  void onTabHidden() => _focusWhenLoaded = false;

  bool get _needsSignIn {
    try {
      final sources = context.read<CatalogSourcesProvider>();
      return _source == null && sources.holyArrsNeedsSignIn;
    } on ProviderNotFoundException {
      return false;
    }
  }

  Future<void> _reconnect() async {
    final account = context.read<CatalogSourcesProvider>().holyArrsAccount;
    if (account == null) return;
    final ok = await showHolyArrsSignInDialog(context, account);
    if (ok == true && mounted) await _retry();
  }

  @override
  void focusActiveTabIfReady() {
    if (_error != null || _needsSignIn) {
      _retryNode.requestFocus();
    } else if (_visible.isNotEmpty) {
      _firstNode.requestFocus();
    } else if (_items != null) {
      _chipNodes[_filter]!.requestFocus();
    } else {
      _focusWhenLoaded = true;
    }
  }

  static bool matches(AsksFilter filter, CatalogServerState? state) => switch (filter) {
    AsksFilter.all => true,
    AsksFilter.pending => state?.request == CatalogRequestState.pending,
    AsksFilter.approved =>
      state?.request == CatalogRequestState.approved || state?.availability == CatalogAvailability.available,
    AsksFilter.declined => state?.request == CatalogRequestState.declined,
  };

  List<CatalogItem> get _visible => [
    for (final item in _items ?? const <CatalogItem>[])
      if (matches(_filter, item.serverState)) item,
  ];

  void _navigateToSidebar() => MainScreenFocusScope.focusSidebarOf(context);

  Future<void> _open(CatalogItem item) async {
    if (_opening) return;
    _opening = true;
    try {
      await openHolyArrsCatalogItem(context, item);
      if (mounted) unawaited(_load());
    } finally {
      _opening = false;
    }
  }

  String _label(AsksFilter filter) => switch (filter) {
    AsksFilter.all => t.holyarrs.asks.all,
    AsksFilter.pending => t.holyarrs.asks.pending,
    AsksFilter.approved => t.holyarrs.asks.approved,
    AsksFilter.declined => t.holyarrs.asks.declined,
  };

  Widget _buildChips() {
    const filters = AsksFilter.values;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: TabChipStrip(
          children: [
            for (final (index, filter) in filters.indexed) ...[
              if (index > 0) const SizedBox(width: 8),
              FocusableTabChip(
                label: _label(filter),
                isSelected: _filter == filter,
                focusNode: _chipNodes[filter]!,
                onSelect: () => setState(() => _filter = filter),
                onNavigateLeft: index == 0 ? _navigateToSidebar : () => _chipNodes[filters[index - 1]]!.requestFocus(),
                onNavigateRight: index < filters.length - 1
                    ? () => _chipNodes[filters[index + 1]]!.requestFocus()
                    : null,
                onNavigateDown: () {
                  if (_visible.isNotEmpty) _firstNode.requestFocus();
                },
                onBack: _navigateToSidebar,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGrid(List<CatalogItem> items) {
    return MediaCardSliverLayout(
      viewMode: ViewMode.grid,
      itemCount: items.length,
      density: SettingsService.instance.read(SettingsService.libraryDensity),
      padding: const EdgeInsets.all(8),
      findChildIndexCallback: (key) {
        final id = (key as ValueKey<String>).value;
        final index = items.indexWhere((item) => item.toMediaItem().globalKey == id);
        return index < 0 ? null : index;
      },
      itemBuilder: (context, position) {
        final item = items[position.index];
        final media = item.toMediaItem();
        return FocusableMediaCard(
          key: Key(media.globalKey),
          item: media,
          focusNode: position.index == 0 ? _firstNode : null,
          disableScale: position.disableScale,
          onTap: () => _open(item),
          onNavigateUp: position.isFirstRow ? () => _chipNodes[_filter]!.requestFocus() : null,
          onNavigateLeft: position.isGrid && position.isFirstColumn ? _navigateToSidebar : null,
          onBack: _navigateToSidebar,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final visible = _visible;
    // Suit la session : l'écran se met à jour quand elle expire ou revient.
    context.watch<CatalogSourcesProvider?>();
    final needsSignIn = _needsSignIn;
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          primary: false,
          slivers: [
            DesktopSliverAppBar(title: Text(t.navigation.asks), floating: true, actions: const [TvToolbarClock()]),
            if (needsSignIn)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorStateWidget(
                  message: t.holyarrs.sessionExpired,
                  icon: Symbols.lock_rounded,
                  retryLabel: t.holyarrs.reconnect,
                  onRetry: () => unawaited(_reconnect()),
                  actionFocusNode: _retryNode,
                  onActionNavigateLeft: _navigateToSidebar,
                  onActionBack: _navigateToSidebar,
                ),
              )
            else if (_error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorStateWidget(
                  message: _error!,
                  icon: Symbols.error_outline_rounded,
                  onRetry: _retry,
                  actionFocusNode: _retryNode,
                  onActionNavigateLeft: _navigateToSidebar,
                  onActionBack: _navigateToSidebar,
                ),
              )
            else if (items == null)
              const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
            else ...[
              _buildChips(),
              if (visible.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyStateWidget(
                    message: items.isEmpty ? t.holyarrs.asks.empty : t.holyarrs.asks.emptyFilter,
                    icon: Symbols.pending_actions_rounded,
                  ),
                )
              else
                _buildGrid(visible),
            ],
          ],
        ),
      ),
    );
  }
}
