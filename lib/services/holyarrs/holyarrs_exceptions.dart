/// Erreurs du client HolyArrs.
sealed class HolyArrsException implements Exception {
  const HolyArrsException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Le serveur n'a pas répondu (réseau, délai, TLS).
final class HolyArrsUnreachable extends HolyArrsException {
  const HolyArrsUnreachable(super.message);
}

/// Le serveur a répondu par un refus ou une erreur.
final class HolyArrsRejected extends HolyArrsException {
  const HolyArrsRejected(this.status, super.message);

  final int status;
}

/// La session a expiré et la reconnexion silencieuse a échoué : il faut
/// redemander le mot de passe.
final class HolyArrsSessionExpired extends HolyArrsException {
  const HolyArrsSessionExpired(super.message);
}
