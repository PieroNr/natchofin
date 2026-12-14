import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../focus/key_event_utils.dart';
import '../../i18n/strings.g.dart';
import '../../media/media_kind.dart';
import '../../models/catalog/catalog_item.dart';
import '../../services/catalog/holyarrs_catalog_source.dart';
import '../../services/holyarrs/holyarrs_asks.dart';
import '../../services/holyarrs/holyarrs_messages.dart';
import '../../widgets/app_icon.dart';

/// Demande un titre à HolyArrs après avoir montré le quota de la semaine.
/// Rend l'issue de la demande, ou `null` si l'utilisateur annule.
Future<HolyArrsAskResult?> showHolyArrsAskSheet(
  BuildContext context, {
  required HolyArrsCatalogSource source,
  required CatalogItem item,
}) => showDialog<HolyArrsAskResult>(
  context: context,
  builder: (_) => _HolyArrsAskDialog(source: source, item: item),
);

/// Message à afficher pour l'issue d'une demande.
String holyArrsAskResultMessage(HolyArrsAskResult result) => switch (result) {
  HolyArrsAskCreated() => t.holyarrs.ask.created,
  HolyArrsAskAlready() => t.holyarrs.ask.already,
  HolyArrsAskInLibrary() => t.holyarrs.ask.inLibrary,
  HolyArrsAskLimitReached(:final perWeek, retryAt: final DateTime retryAt) => t.holyarrs.ask.limitReachedUntil(
    perWeek: perWeek,
    date: formatAskRetryDate(retryAt),
  ),
  HolyArrsAskLimitReached(:final perWeek) => t.holyarrs.ask.limitReached(perWeek: perWeek),
  HolyArrsAskRefused() => t.holyarrs.ask.refused,
};

class _HolyArrsAskDialog extends StatefulWidget {
  const _HolyArrsAskDialog({required this.source, required this.item});

  final HolyArrsCatalogSource source;
  final CatalogItem item;

  @override
  State<_HolyArrsAskDialog> createState() => _HolyArrsAskDialogState();
}

class _HolyArrsAskDialogState extends State<_HolyArrsAskDialog> {
  HolyArrsAskLimit? _limit;
  String? _error;
  bool _fourK = false;
  bool _sending = false;

  /// Saisons d'une série ; `null` tant qu'elles chargent ou si elles n'ont
  /// pas pu être lues (seule « Toute la série » est alors proposée).
  HolyArrsShowSeasons? _seasons;
  bool _seasonsLoading = false;

  /// Saison choisie ; `null` pour toute la série.
  int? _season;

  bool get _isShow => widget.item.kind == MediaKind.show;

  /// Annuler a le focus pendant le chargement (Demander est alors désactivé
  /// et ne peut pas le prendre), puis Demander quand le quota le permet.
  final _confirmFocus = FocusNode(debugLabel: 'holyarrs_ask_confirm');
  late final _standardFocus = FocusNode(debugLabel: 'holyarrs_ask_standard')..addListener(_onChipFocus);
  late final _fourKFocus = FocusNode(debugLabel: 'holyarrs_ask_4k')..addListener(_onChipFocus);

  void _onChipFocus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _confirmFocus.dispose();
    _standardFocus.dispose();
    _fourKFocus.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadLimit();
    if (_isShow) _loadSeasons();
  }

  Future<void> _loadSeasons() async {
    final tmdb = widget.item.ids.tmdb;
    if (tmdb == null) return;
    setState(() => _seasonsLoading = true);
    try {
      final seasons = await widget.source.fetchShowSeasons(tmdb);
      if (mounted) setState(() => _seasons = seasons);
    } catch (_) {
      // Sans la liste, on peut toujours demander toute la série.
    } finally {
      if (mounted) setState(() => _seasonsLoading = false);
      _focusConfirmWhenReady();
    }
  }

  Future<void> _loadLimit() async {
    try {
      final limit = await widget.source.fetchAskLimit();
      if (!mounted) return;
      setState(() => _limit = limit);
      _focusConfirmWhenReady();
    } catch (e) {
      if (mounted) setState(() => _error = holyArrsErrorMessage(e));
    }
  }

  /// Demander prend le focus une fois le quota et, pour une série, les
  /// saisons connus, et seulement s'il peut envoyer : un OK rapide ne
  /// renvoie pas une demande déjà faite.
  void _focusConfirmWhenReady() {
    if (!mounted || _limit == null || _seasonsLoading) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _canAsk) _confirmFocus.requestFocus();
    });
  }

  bool get _alreadyAsked => _season == null ? (_seasons?.wholeShowAsked ?? false) : _seasons!.isAsked(_season!);

  bool get _canAsk {
    final quota = _limit?.forKind(widget.item.kind);
    return quota != null && !quota.exhausted && !_sending && !_seasonsLoading && !_alreadyAsked;
  }

  Future<void> _send() async {
    final tmdb = widget.item.ids.tmdb;
    if (tmdb == null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final season = _season;
      final result = await widget.source.ask(
        widget.item.kind,
        tmdb,
        fourK: _fourK,
        seasons: season == null ? null : [season],
      );
      if (mounted) Navigator.of(context).pop(result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = t.holyarrs.ask.failed(error: holyArrsErrorMessage(e));
        });
      }
    }
  }

  String _quotaText(HolyArrsQuota quota) {
    if (quota.noLimit) return t.holyarrs.ask.noLimit;
    if (quota.exhausted) {
      final retryAt = quota.retryAt;
      return retryAt == null
          ? t.holyarrs.ask.exhausted(perWeek: quota.perWeek)
          : t.holyarrs.ask.exhaustedUntil(perWeek: quota.perWeek, date: formatAskRetryDate(retryAt));
    }
    return widget.item.kind == MediaKind.show
        ? t.holyarrs.ask.leftShows(left: quota.left, perWeek: quota.perWeek)
        : t.holyarrs.ask.leftMovies(left: quota.left, perWeek: quota.perWeek);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final limit = _limit;
    final quota = limit?.forKind(widget.item.kind);
    final canAsk = _canAsk;
    // Retour se traite ici, au relâchement : sinon l'appui ferme la feuille
    // et le relâchement ferme aussi la fiche derrière. Pendant l'envoi, la
    // feuille reste ouverte pour afficher l'issue.
    return PopScope(
      canPop: !_sending,
      child: Focus(
        // Écoute seulement : la flèche Haut doit atteindre les choix, pas
        // la fenêtre entière.
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) => handleBackKeyNavigation(context, event),
        child: _buildDialog(theme, limit, quota, canAsk),
      ),
    );
  }

  Widget _buildDialog(ThemeData theme, HolyArrsAskLimit? limit, HolyArrsQuota? quota, bool canAsk) {
    return AlertDialog(
      title: Text(t.holyarrs.ask.title(title: widget.item.title)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (quota == null && _error == null) Text(t.holyarrs.ask.loading),
          if (quota != null) Text(_quotaText(quota)),
          if (_isShow) ...[const SizedBox(height: 12), _buildSeasonChoice(theme)],
          if (limit != null && limit.fourKOffered(widget.item.kind) && !quota!.exhausted) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: [
                _qualityChip(theme, t.holyarrs.ask.standard, selected: !_fourK, fourK: false),
                _qualityChip(theme, t.holyarrs.ask.fourK, selected: _fourK, fourK: true),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: Text(t.common.cancel),
        ),
        FilledButton(focusNode: _confirmFocus, onPressed: canAsk ? _send : null, child: Text(t.holyarrs.ask.confirm)),
      ],
    );
  }

  /// Un choix de qualité ; le focus de la télécommande le remplit de la
  /// couleur du texte, comme les boutons, pour qu'on voie où l'on est.
  Widget _qualityChip(ThemeData theme, String label, {required bool selected, required bool fourK}) {
    final scheme = theme.colorScheme;
    final node = fourK ? _fourKFocus : _standardFocus;
    final focused = node.hasFocus;
    final foreground = focused ? scheme.surface : scheme.onSurface;
    return ChoiceChip(
      focusNode: node,
      label: Text(label, style: TextStyle(color: foreground)),
      selected: selected,
      color: focused ? WidgetStatePropertyAll(scheme.onSurface) : null,
      checkmarkColor: foreground,
      onSelected: _sending ? null : (_) => setState(() => _fourK = fourK),
    );
  }

  /// Toute la série, puis une ligne par saison ; une saison déjà demandée
  /// est grisée avec « Demandée ».
  Widget _buildSeasonChoice(ThemeData theme) {
    final seasons = _seasons;
    final wholeAsked = seasons?.wholeShowAsked ?? false;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _seasonTile(theme, value: null, label: t.holyarrs.ask.wholeShow, asked: wholeAsked),
            if (_seasonsLoading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(t.holyarrs.ask.seasonsLoading, style: theme.textTheme.bodySmall),
              ),
            if (seasons != null)
              for (final season in seasons.seasons)
                _seasonTile(
                  theme,
                  value: season.number,
                  label: t.holyarrs.ask.season(n: season.number),
                  detail: [
                    if (season.episodeCount > 0) t.holyarrs.ask.seasonEpisodes(count: season.episodeCount),
                    if (season.year != null) '${season.year}',
                  ].join(' · '),
                  asked: seasons.isAsked(season.number),
                ),
          ],
        ),
      ),
    );
  }

  Widget _seasonTile(
    ThemeData theme, {
    required int? value,
    required String label,
    String? detail,
    required bool asked,
  }) {
    final selected = _season == value;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      enabled: !asked && !_sending,
      selected: selected && !asked,
      leading: AppIcon(
        asked
            ? Symbols.check_circle_rounded
            : selected
            ? Symbols.radio_button_checked_rounded
            : Symbols.radio_button_unchecked_rounded,
        fill: 1,
      ),
      title: Text(label),
      subtitle: asked ? Text(t.holyarrs.ask.alreadyAsked) : (detail == null || detail.isEmpty ? null : Text(detail)),
      onTap: () => setState(() => _season = value),
    );
  }
}
