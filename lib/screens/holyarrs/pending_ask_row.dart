import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../focus/focusable_action_bar.dart';
import '../../i18n/strings.g.dart';
import '../../services/holyarrs/holyarrs_asks.dart';
import '../../widgets/app_icon.dart';

/// « Popeye · Série, saisons 1 et 2 · 4K » : qui, quoi, en quelle qualité.
String pendingAskDetails(HolyArrsPendingAsk ask) {
  final labels = t.holyarrs.asks;
  final who = ask.askedBy == null
      ? null
      : ask.others > 0
      ? labels.andOthers(name: ask.askedBy!, n: ask.others)
      : ask.askedBy!;
  String what;
  if (!ask.isShow) {
    what = labels.movie;
  } else {
    final String part;
    if (ask.futureOnly) {
      part = labels.futureOnly;
    } else if (ask.seasons.length == 1) {
      part = labels.season(n: ask.seasons.first);
    } else if (ask.seasons.isNotEmpty) {
      part = labels.seasons(list: ask.seasons.join(', '));
    } else if (ask.someEpisodes) {
      part = labels.someEpisodes;
    } else {
      part = labels.wholeShow;
    }
    what = '${labels.show}, $part';
  }
  return [?who, what, ask.fourK ? labels.fourK : labels.standard].join(' · ');
}

/// Une demande en attente avec ses boutons Approuver et Refuser, pilotable à
/// la télécommande (flèches haut et bas d'une demande à l'autre).
class PendingAskRow extends StatelessWidget {
  const PendingAskRow({
    super.key,
    required this.ask,
    required this.busy,
    required this.onApprove,
    required this.onTurnDown,
    this.barKey,
    this.onNavigateUp,
    this.onNavigateDown,
    this.onNavigateLeft,
    this.onBack,
  });

  final HolyArrsPendingAsk ask;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onTurnDown;
  final GlobalKey<FocusableActionBarState>? barKey;
  final VoidCallback? onNavigateUp;
  final VoidCallback? onNavigateDown;
  final VoidCallback? onNavigateLeft;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = ask.year == null ? ask.name : '${ask.name} (${ask.year})';

    Widget button(FocusableActionBuildState state, {required bool primary}) {
      final label = primary ? t.holyarrs.asks.approve : t.holyarrs.asks.turnDown;
      final icon = primary ? Symbols.check_rounded : Symbols.close_rounded;
      final onPressed = busy ? null : (primary ? onApprove : onTurnDown);
      final style = ButtonStyle(
        backgroundColor: WidgetStatePropertyAll(
          state.showFocus ? scheme.inverseSurface : (primary ? scheme.primary : scheme.secondaryContainer),
        ),
        foregroundColor: WidgetStatePropertyAll(
          state.showFocus ? scheme.onInverseSurface : (primary ? scheme.onPrimary : scheme.onSecondaryContainer),
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      );
      return FilledButton.icon(onPressed: onPressed, style: style, icon: AppIcon(icon, size: 20), label: Text(label));
    }

    final bar = FocusableActionBar(
      key: barKey,
      spacing: 8,
      onNavigateUp: onNavigateUp,
      onNavigateDown: onNavigateDown,
      onNavigateLeft: onNavigateLeft,
      onBack: onBack,
      actions: [
        FocusableAction(
          debugLabel: 'ask_${ask.id}_approve',
          onPressed: busy ? null : onApprove,
          builder: (context, state) => button(state, primary: true),
        ),
        FocusableAction(
          debugLabel: 'ask_${ask.id}_turn_down',
          onPressed: busy ? null : onTurnDown,
          builder: (context, state) => button(state, primary: false),
        ),
      ],
    );

    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 56,
        height: 84,
        child: ask.poster == null
            ? ColoredBox(color: scheme.surfaceContainerHighest)
            : Image.network(
                ask.poster!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => ColoredBox(color: scheme.surfaceContainerHighest),
              ),
      ),
    );

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        Text(pendingAskDetails(ask), style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        if (ask.note != null) ...[
          const SizedBox(height: 4),
          Text(
            '« ${ask.note} »',
            style: theme.textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );

    return Semantics(
      container: true,
      label: '$title, ${pendingAskDetails(ask)}',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 560;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                poster,
                const SizedBox(width: 16),
                Expanded(
                  child: narrow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [text, const SizedBox(height: 8), bar],
                        )
                      : text,
                ),
                if (!narrow) ...[const SizedBox(width: 16), bar],
              ],
            );
          },
        ),
      ),
    );
  }
}
