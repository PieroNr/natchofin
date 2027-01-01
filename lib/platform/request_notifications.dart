export 'request_notifications_native.dart' if (dart.library.js_interop) 'request_notifications_web.dart';

/// Issue d'une tentative d'activer les notifications des demandes.
enum RequestNotificationsOutcome {
  /// Abonné : les nouvelles demandes arriveront sur cet appareil.
  enabled,

  /// Navigateur sans notifications push (sur iPhone : site pas encore ajouté
  /// à l'écran d'accueil).
  unsupported,

  /// La personne a refusé l'autorisation du navigateur.
  denied,

  /// Le compte HolyArrs ne peut pas approuver les demandes.
  forbidden,

  /// Serveur injoignable ou réponse inattendue.
  failed,
}
