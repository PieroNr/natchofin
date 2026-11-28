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
