typedef SubtitleCue = ({double start, double end, String text});

final _timing = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})[.,](\d{3})\s+-->\s+(?:(\d+):)?(\d{1,2}):(\d{1,2})[.,](\d{3})');

/// Les répliques d'un fichier WebVTT, dans l'ordre du fichier et en secondes.
/// Réglages de position, commentaires et blocs illisibles sont ignorés.
List<SubtitleCue> parseWebVtt(String source) {
  final cues = <SubtitleCue>[];
  final text = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  for (final block in text.split(RegExp(r'\n[ \t]*\n'))) {
    final lines = block.trim().split('\n');
    final at = lines.indexWhere((line) => line.contains('-->'));
    if (at < 0) continue;
    final match = _timing.firstMatch(lines[at].trim());
    if (match == null) continue;
    double seconds(int group) =>
        int.parse(match[group] ?? '0') * 3600 +
        int.parse(match[group + 1]!) * 60 +
        int.parse('${match[group + 2]!}${match[group + 3]!}') / 1000;
    final body = lines.skip(at + 1).join('\n').trim();
    final (start, end) = (seconds(1), seconds(5));
    if (body.isEmpty || end <= start) continue;
    cues.add((start: start, end: end, text: body));
  }
  return cues;
}
