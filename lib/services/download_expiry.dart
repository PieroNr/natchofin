import '../i18n/strings.g.dart';

/// Durée de vie d'un téléchargement terminé, puis d'une règle de
/// synchronisation : passé ce délai, ils sont retirés même hors ligne.
const Duration downloadLifetime = Duration(days: 7);

/// Date d'expiration d'un téléchargement terminé à [downloadedAtMs], ou null
/// quand la date est inconnue (un tel téléchargement n'expire jamais).
DateTime? downloadExpiresAt(int? downloadedAtMs) =>
    downloadedAtMs == null ? null : DateTime.fromMillisecondsSinceEpoch(downloadedAtMs).add(downloadLifetime);

bool _isPast(DateTime expiresAt, DateTime now) => now.isAfter(expiresAt);

/// Clés des téléchargements expirés à [now]. [activeGlobalKey], en cours de
/// lecture, n'est jamais retenue, pas plus qu'une date inconnue.
List<String> expiredDownloadKeys(Map<String, int?> downloadedAtMsByKey, DateTime now, {String? activeGlobalKey}) => [
  for (final MapEntry(:key, :value) in downloadedAtMsByKey.entries)
    if (key != activeGlobalKey && value != null && _isPast(downloadExpiresAt(value)!, now)) key,
];

/// Clés des règles de synchronisation créées il y a plus de [downloadLifetime].
List<String> expiredSyncRuleKeys(Map<String, int> createdAtMsByKey, DateTime now) => [
  for (final MapEntry(:key, :value) in createdAtMsByKey.entries)
    if (_isPast(DateTime.fromMillisecondsSinceEpoch(value).add(downloadLifetime), now)) key,
];

/// Libellé d'échéance : « Expire dans N j », N arrondi au jour supérieur, ou
/// « Expire aujourd'hui » à moins d'un jour.
String expiryLabel(DateTime expiresAt, DateTime now) {
  final remaining = expiresAt.difference(now);
  if (remaining < const Duration(days: 1)) return t.downloads.expiresToday;
  final days = (remaining.inMicroseconds / Duration.microsecondsPerDay).ceil();
  return t.downloads.expiresInDays(n: days);
}
