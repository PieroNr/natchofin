import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../media/media_item.dart';
import '../../providers/download_provider.dart';
import '../../services/download_expiry.dart';

/// Pastille « Expire dans N j » d'un téléchargement, ou rien quand
/// l'échéance est inconnue.
class DownloadExpiryBadge extends StatelessWidget {
  const DownloadExpiryBadge({super.key, required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final expiresAt = context.select<DownloadProvider, DateTime?>((p) => p.expiresAtFor(item));
    if (expiresAt == null) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          expiryLabel(expiresAt, DateTime.now()),
          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
