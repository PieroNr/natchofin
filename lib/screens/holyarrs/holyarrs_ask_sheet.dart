import 'package:flutter/material.dart';

import '../../focus/key_event_utils.dart';
import '../../i18n/strings.g.dart';
import '../../media/media_kind.dart';
import '../../models/catalog/catalog_item.dart';
import '../../services/catalog/holyarrs_catalog_source.dart';
import '../../services/holyarrs/holyarrs_asks.dart';
import '../../services/holyarrs/holyarrs_messages.dart';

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

  /// Annuler a le focus pendant le chargement (Demander est alors désactivé
  /// et ne peut pas le prendre), puis Demander quand le quota le permet.
  final _confirmFocus = FocusNode(debugLabel: 'holyarrs_ask_confirm');

  @override
  void dispose() {
    _confirmFocus.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadLimit();
  }

  Future<void> _loadLimit() async {
    try {
      final limit = await widget.source.fetchAskLimit();
      if (!mounted) return;
      setState(() => _limit = limit);
      if (!limit.forKind(widget.item.kind).exhausted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _confirmFocus.requestFocus();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = holyArrsErrorMessage(e));
    }
  }

  Future<void> _send() async {
    final tmdb = widget.item.ids.tmdb;
    if (tmdb == null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final result = await widget.source.ask(widget.item.kind, tmdb, fourK: _fourK);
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
    if (quota.exhausted) return t.holyarrs.ask.exhausted(perWeek: quota.perWeek);
    return widget.item.kind == MediaKind.show
        ? t.holyarrs.ask.leftShows(left: quota.left, perWeek: quota.perWeek)
        : t.holyarrs.ask.leftMovies(left: quota.left, perWeek: quota.perWeek);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final limit = _limit;
    final quota = limit?.forKind(widget.item.kind);
    final canAsk = quota != null && !quota.exhausted && !_sending;
    // Retour se traite ici, au relâchement : sinon l'appui ferme la feuille
    // et le relâchement ferme aussi la fiche derrière. Pendant l'envoi, la
    // feuille reste ouverte pour afficher l'issue.
    return PopScope(
      canPop: !_sending,
      child: Focus(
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
          if (limit != null && limit.fourKOffered(widget.item.kind) && !quota!.exhausted) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: Text(t.holyarrs.ask.standard),
                  selected: !_fourK,
                  onSelected: _sending ? null : (_) => setState(() => _fourK = false),
                ),
                ChoiceChip(
                  label: Text(t.holyarrs.ask.fourK),
                  selected: _fourK,
                  onSelected: _sending ? null : (_) => setState(() => _fourK = true),
                ),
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
}
