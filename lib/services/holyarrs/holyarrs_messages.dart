import 'package:intl/intl.dart';

import '../../i18n/app_locale_utils.dart';
import '../../i18n/strings.g.dart';
import 'holyarrs_exceptions.dart';

/// Message lisible pour une erreur HolyArrs, sans détail technique brut.
String holyArrsErrorMessage(Object error) => switch (error) {
  HolyArrsUnreachable() => t.holyarrs.errorUnreachable,
  HolyArrsRejected(status: 401 || 403) || HolyArrsSessionExpired() => t.holyarrs.errorRefused,
  HolyArrsRejected(status: 429) => t.holyarrs.errorBusy,
  HolyArrsRejected(status: >= 500) => t.holyarrs.errorUnreachable,
  _ => t.holyarrs.errorOther,
};

/// Vrai quand [candidate] désigne le même serveur que [linked] (schéma, hôte
/// et port). Un [linked] vide accepte tout : version sans adresse fournie.
bool isLinkedJellyfinServer(String candidate, String linked) {
  if (linked.trim().isEmpty) return true;
  final a = Uri.tryParse(candidate.trim());
  final b = Uri.tryParse(linked.trim());
  if (a == null || b == null || a.host.isEmpty) return false;
  return a.host.toLowerCase() == b.host.toLowerCase() && a.port == b.port;
}

/// Date de renouvellement du quota, à l'heure locale : « lundi 1 décembre, 15:00 ».
String formatAskRetryDate(DateTime date) {
  final locale = LocaleSettings.currentLocale.intlLocaleName;
  try {
    return '${DateFormat.MMMMEEEEd(locale).format(date.toLocal())}, ${DateFormat.Hm(locale).format(date.toLocal())}';
  } catch (_) {
    return DateFormat('yyyy-MM-dd HH:mm').format(date.toLocal());
  }
}
