/// Pistes choisies au moment de télécharger un titre : reprises à la lecture
/// hors ligne. Retenues par langue, jamais par identifiant de piste, pour
/// valoir sur chaque épisode d'une saison ou d'une série.
library;

import 'dart:convert';

import '../media/media_source_info.dart';
import '../mpv/mpv.dart';
import '../utils/language_codes.dart';
import '../utils/subtitle_forced_semantics.dart';
import 'subtitle_preference.dart';
import 'track_selection_service.dart';

class DownloadTrackChoice {
  final String? audioLanguage;
  final String? audioTitle;
  final bool subtitlesOff;
  final String? subtitleLanguage;
  final bool subtitleForced;

  const DownloadTrackChoice({
    this.audioLanguage,
    this.audioTitle,
    this.subtitlesOff = true,
    this.subtitleLanguage,
    this.subtitleForced = false,
  });

  /// [subtitle] nul : sous-titres désactivés.
  factory DownloadTrackChoice.fromPicked({MediaAudioTrack? audio, MediaSubtitleTrack? subtitle}) {
    return DownloadTrackChoice(
      audioLanguage: _normalize(audio?.languageCode ?? audio?.language),
      audioTitle: audio?.title,
      subtitlesOff: subtitle == null,
      subtitleLanguage: subtitle == null ? null : _normalize(subtitle.languageCode ?? subtitle.language),
      subtitleForced: subtitle?.effectiveForced ?? false,
    );
  }

  static String? _normalize(String? code) {
    if (code == null || code.trim().isEmpty) return null;
    return LanguageCodes.getIso6391Code(code.trim()) ?? code.trim().toLowerCase();
  }

  Map<String, Object?> toJson() => {
    'a': audioLanguage,
    'at': audioTitle,
    'off': subtitlesOff,
    's': subtitleLanguage,
    'f': subtitleForced,
  };

  String encode() => jsonEncode(toJson());

  /// Null quand [raw] est nul ou illisible.
  static DownloadTrackChoice? fromJsonString(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      return DownloadTrackChoice(
        audioLanguage: map['a'] as String?,
        audioTitle: map['at'] as String?,
        subtitlesOff: map['off'] != false,
        subtitleLanguage: map['s'] as String?,
        subtitleForced: map['f'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Cible audio sans identité de fichier ; null sans langue retenue.
  AudioTrack? get audioTrack {
    if (audioLanguage == null) return null;
    return AudioTrack(id: carriedAudioTrackId, language: audioLanguage, title: audioTitle);
  }

  SubtitlePreference get subtitlePreference {
    if (subtitlesOff || subtitleLanguage == null) return const SubtitlePreference.off();
    return SubtitlePreference.intent(SubtitleIntent(language: subtitleLanguage, forced: subtitleForced));
  }
}

/// Audio du démarrage : choix explicite (fiche, enchaînement), puis choix du
/// téléchargement, puis mémoire de l'appareil.
AudioTrack? startAudioTrack({
  AudioTrack? explicit,
  DownloadTrackChoice? download,
  required AudioTrack? Function() memory,
}) {
  if (explicit != null) return explicit;
  return download?.audioTrack ?? memory();
}

/// Sous-titres du démarrage quand aucun choix explicite n'est posé. Avec un
/// choix de téléchargement, une langue absente de [source] donne « aucun »
/// plutôt que les sous-titres par défaut d'une autre langue.
SubtitlePreference? startSubtitlePreference({
  DownloadTrackChoice? download,
  required MediaSourceInfo? source,
  SubtitlePreference? Function()? memory,
}) {
  if (download == null) return memory?.call();
  final preference = download.subtitlePreference;
  if (preference is! SubtitleIntentPreference || source == null) return preference;
  final wanted = download.subtitleLanguage;
  final present = source.subtitleTracks.any(
    (row) => DownloadTrackChoice._normalize(row.languageCode ?? row.language) == wanted,
  );
  return present ? preference : const SubtitlePreference.off();
}
