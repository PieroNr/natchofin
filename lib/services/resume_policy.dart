import '../media/media_item.dart';

/// Ce qui mérite un « Reprendre », comme sur les plateformes de streaming.
///
/// Jellyfin garde une reprise dès 5 % d'un titre : un épisode lancé par erreur
/// et coupé au bout d'une minute, ou un film laissé au bout de dix minutes il y a
/// des mois, encombrent alors l'accueil pour toujours.
abstract final class ResumePolicy {
  /// En dessous, un arrêt ne laisse pas de reprise : c'est un essai ou une erreur.
  static const minPosition = Duration(minutes: 3);

  /// Un titre à peine commencé et délaissé depuis si longtemps ne sera pas repris.
  static const staleAfter = Duration(days: 30);
  static const staleBelowFraction = 0.15;

  /// La position à envoyer au serveur à l'arrêt de la lecture.
  static Duration stopPosition(Duration position) => position < minPosition ? Duration.zero : position;

  /// Vrai quand [item] garde sa place dans la rangée « Reprendre ».
  static bool keepInContinueWatching(MediaItem item, DateTime now) {
    final offset = item.viewOffsetMs;
    final duration = item.durationMs;
    if (offset == null || duration == null || duration <= 0) return true;
    if (offset < minPosition.inMilliseconds) return false;
    final lastPlayed = item.lastViewedAt;
    if (lastPlayed == null) return true;
    final idle = now.difference(DateTime.fromMillisecondsSinceEpoch(lastPlayed * 1000));
    return !(idle > staleAfter && offset / duration < staleBelowFraction);
  }
}
