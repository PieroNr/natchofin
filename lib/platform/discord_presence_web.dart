class DiscordRPC {
  static const bool isAvailable = false;

  Stream<void> get onReady => const Stream.empty();
  Stream<void> get onDisconnected => const Stream.empty();
  Stream<Object> get onError => const Stream.empty();

  Future<void> initialize(String applicationId) async {}
  Future<void> setPresence(DiscordPresence presence) async {}
  Future<void> clearPresence() async {}
  Future<void> dispose() async {}
}

enum DiscordActivityType { listening, watching }

enum DiscordStatusDisplayType { details }

class DiscordPresence {
  const DiscordPresence({
    this.type,
    this.details,
    this.state,
    this.timestamps,
    this.statusDisplayType,
    this.largeAsset,
  });

  final DiscordActivityType? type;
  final String? details;
  final String? state;
  final DiscordTimestamps? timestamps;
  final DiscordStatusDisplayType? statusDisplayType;
  final DiscordAsset? largeAsset;
}

class DiscordTimestamps {
  const DiscordTimestamps.range(DateTime this.start, DateTime this.end);
  const DiscordTimestamps.started(DateTime this.start) : end = null;

  final DateTime? start;
  final DateTime? end;
}

class DiscordAsset {
  const DiscordAsset({required this.url, this.text});

  final String url;
  final String? text;
}
