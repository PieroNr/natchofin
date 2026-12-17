/// `dart_discord_presence` parle à Discord par `dart:ffi`, absent d'un
/// navigateur : on y substitue des types inertes.
library;

export 'package:dart_discord_presence/dart_discord_presence.dart'
    if (dart.library.js_interop) 'discord_presence_web.dart';
