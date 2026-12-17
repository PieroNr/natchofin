/// `Platform` vu d'un navigateur : aucun système d'exploitation natif.
abstract final class Platform {
  static const bool isAndroid = false;
  static const bool isIOS = false;
  static const bool isMacOS = false;
  static const bool isWindows = false;
  static const bool isLinux = false;
  static const bool isFuchsia = false;

  static const String operatingSystem = 'web';
  static const String operatingSystemVersion = '';
  static const String localHostname = '';
  static const String resolvedExecutable = '';
  static const String pathSeparator = '/';
  static const Map<String, String> environment = {};
}

/// Un navigateur ne dit rien de la mémoire du processus.
abstract final class ProcessInfo {
  static const int currentRss = 0;
  static const int maxRss = 0;
}
