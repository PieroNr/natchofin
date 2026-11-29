import 'package:flutter/material.dart';

import 'app_icon.dart';

/// Bouton d'action avec icône et texte, lisible de loin sur une télé.
///
/// [primary] le remplit de la couleur d'accent : l'action principale de la
/// fiche (Lire, ou Demander quand rien n'est lisible). Le focus télécommande
/// inverse les couleurs, comme les boutons de la fiche Jellyfin.
class LabeledActionButton extends StatelessWidget {
  const LabeledActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.showFocus = false,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool showFocus;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final Color background;
    final Color foreground;
    if (showFocus) {
      background = scheme.inverseSurface;
      foreground = scheme.onInverseSurface;
    } else if (primary) {
      background = scheme.primary;
      foreground = scheme.onPrimary;
    } else {
      background = scheme.secondaryContainer.withValues(alpha: 0.6);
      foreground = scheme.onSecondaryContainer;
    }
    return Tooltip(
      message: label,
      child: SizedBox(
        height: 44,
        child: FilledButton(
          onPressed: onPressed,
          style: ButtonStyle(
            padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            backgroundColor: WidgetStatePropertyAll(background),
            foregroundColor: WidgetStatePropertyAll(foreground),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 22, fill: 1, color: foreground),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
