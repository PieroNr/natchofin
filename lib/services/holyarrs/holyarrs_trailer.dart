/// La bande-annonce d'un titre selon HolyArrs (`GET /api/v1/trailer/{kind}/{tmdb_id}`).
///
/// [streams], avec le son, sont dans l'ordre d'essai : le relais HolyArrs
/// d'abord (YouTube lie ses adresses à l'IP qui les a résolues, le relais
/// joue donc partout), puis le flux direct, puis son MP4. [silentStreams] sont
/// des images sans son : l'app YouTube passe avant elles. [youTubeKey] reste
/// pour l'app YouTube quand aucun flux ne joue.
class HolyArrsTrailer {
  const HolyArrsTrailer({this.streams = const [], this.silentStreams = const [], this.youTubeKey, this.expiresAt});

  /// [base] rend absolue l'adresse du relais, que HolyArrs donne relative.
  factory HolyArrsTrailer.fromJson(Map<String, dynamic> json, {required Uri base}) {
    final streams = <Uri>[];
    final silentStreams = <Uri>[];
    void add(Object? raw, {required bool sound, bool relative = false}) {
      if (raw is! String || raw.trim().isEmpty) return;
      final parsed = Uri.tryParse(raw.trim());
      if (parsed == null) return;
      final uri = parsed.hasScheme ? parsed : (relative ? base.resolveUri(parsed) : null);
      if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) return;
      if (streams.contains(uri) || silentStreams.contains(uri)) return;
      (sound ? streams : silentStreams).add(uri);
    }

    // Un HLS de YouTube a le son sauf mention contraire ; un MP4 seulement
    // quand HolyArrs le dit.
    final mainSound = json['type'] == 'hls' ? json['audio'] != false : json['audio'] == true;
    add(json['proxy_url'], sound: mainSound, relative: true);
    add(json['url'], sound: mainSound);
    add(json['mp4_url'], sound: json['mp4_audio'] == true);
    final key = json['key'];
    final expires = json['expires_at'];
    return HolyArrsTrailer(
      streams: List.unmodifiable(streams),
      silentStreams: List.unmodifiable(silentStreams),
      youTubeKey: key is String && key.trim().isNotEmpty ? key.trim() : null,
      expiresAt: expires is String ? DateTime.tryParse(expires) : null,
    );
  }

  final List<Uri> streams;
  final List<Uri> silentStreams;
  final String? youTubeKey;
  final DateTime? expiresAt;

  bool get isEmpty => streams.isEmpty && silentStreams.isEmpty && youTubeKey == null;

  /// Les adresses de YouTube expirent : une minute de marge avant de jouer.
  bool isStale(DateTime now) {
    final expires = expiresAt;
    return expires != null && !now.add(const Duration(minutes: 1)).isBefore(expires);
  }
}
