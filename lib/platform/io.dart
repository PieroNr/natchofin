/// Remplace `dart:io` partout dans l'application.
///
/// Sur les appareils, c'est exactement `dart:io`. Dans un navigateur,
/// `dart:io` se compile mais `Platform` et `ProcessInfo` lèvent une erreur au
/// premier accès : on leur substitue une version qui répond « aucune de ces
/// plateformes ».
library;

export 'dart:io' hide Platform, ProcessInfo;
export 'platform_native.dart' if (dart.library.js_interop) 'platform_web.dart';
