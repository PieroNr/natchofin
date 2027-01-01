/// Choix de l'audio et des sous-titres au moment de télécharger.
library;

import 'package:flutter/widgets.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../i18n/strings.g.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import '../media/media_server_client.dart';
import '../media/media_source_info.dart';
import '../services/download_track_choice.dart';
import 'app_logger.dart';
import 'dialogs.dart';

sealed class DownloadTrackPick {
  const DownloadTrackPick();
}

final class DownloadTrackPicked extends DownloadTrackPick {
  final DownloadTrackChoice choice;
  const DownloadTrackPicked(this.choice);
}

/// Pistes illisibles (serveur lent, titre sans flux) : on télécharge sans choix.
final class DownloadTrackSkipped extends DownloadTrackPick {
  const DownloadTrackSkipped();
}

/// Une fenêtre a été fermée : le téléchargement est abandonné.
final class DownloadTrackCancelled extends DownloadTrackPick {
  const DownloadTrackCancelled();
}

/// Réponse « pas de sous-titres » de [resolveDownloadTracks] ; une
/// [MediaSubtitleTrack] pour une piste, null pour une fenêtre fermée.
enum DownloadSubtitleAnswer { off }

/// Enchaîne les deux choix sur la source chargée par [loadSource]. L'audio
/// n'est demandé qu'avec plusieurs pistes, les sous-titres qu'avec au moins une.
Future<DownloadTrackPick> resolveDownloadTracks({
  required Future<MediaSourceInfo?> Function() loadSource,
  required Future<MediaAudioTrack?> Function(List<MediaAudioTrack> tracks) chooseAudio,
  required Future<Object?> Function(List<MediaSubtitleTrack> tracks) chooseSubtitle,
}) async {
  MediaSourceInfo? source;
  try {
    source = await loadSource();
  } catch (e, st) {
    appLogger.d('Pistes du téléchargement illisibles', error: e, stackTrace: st);
    return const DownloadTrackSkipped();
  }
  if (source == null || source.audioTracks.isEmpty && source.subtitleTracks.isEmpty) {
    return const DownloadTrackSkipped();
  }

  MediaAudioTrack? audio;
  if (source.audioTracks.length > 1) {
    audio = await chooseAudio(source.audioTracks);
    if (audio == null) return const DownloadTrackCancelled();
  } else {
    audio = source.audioTracks.firstOrNull;
  }

  MediaSubtitleTrack? subtitle;
  if (source.subtitleTracks.isNotEmpty) {
    final answer = await chooseSubtitle(source.subtitleTracks);
    if (answer == null) return const DownloadTrackCancelled();
    if (answer is MediaSubtitleTrack) subtitle = answer;
  }
  return DownloadTrackPicked(DownloadTrackChoice.fromPicked(audio: audio, subtitle: subtitle));
}

/// Le titre dont on lit les pistes : lui-même, ou le premier épisode d'une
/// saison ou d'une série.
Future<MediaItem?> _trackSample(MediaItem metadata, MediaServerClient client) async {
  switch (metadata.kind) {
    case MediaKind.movie || MediaKind.episode:
      return metadata;
    case MediaKind.season:
      return (await client.fetchChildren(metadata.id)).firstOrNull;
    case MediaKind.show:
      final season = (await client.fetchChildren(metadata.id)).firstOrNull;
      return season == null ? null : (await client.fetchChildren(season.id)).firstOrNull;
    default:
      return null;
  }
}

/// Les deux fenêtres, présentées comme le bouton Pistes de la fiche.
Future<DownloadTrackPick> pickDownloadTracks(
  BuildContext context,
  MediaItem metadata,
  MediaServerClient client, {
  int mediaIndex = 0,
}) {
  const offId = -1;
  return resolveDownloadTracks(
    loadSource: () async {
      final sample = await _trackSample(metadata, client);
      if (sample == null) return null;
      return client.fetchCachedMediaSourceInfo(sample.id, mediaIndex: mediaIndex);
    },
    chooseAudio: (tracks) async {
      if (!context.mounted) return null;
      return showOptionPickerDialog<MediaAudioTrack>(
        context,
        title: t.downloads.chooseAudio,
        options: [for (final row in tracks) (icon: Symbols.volume_up_rounded, label: row.label.joined, value: row)],
      );
    },
    chooseSubtitle: (tracks) async {
      if (!context.mounted) return null;
      final id = await showOptionPickerDialog<int>(
        context,
        title: t.downloads.chooseSubtitles,
        options: [
          (icon: Symbols.subtitles_off_rounded, label: t.downloads.noSubtitles, value: offId),
          for (final row in tracks) (icon: Symbols.subtitles_rounded, label: row.label.joined, value: row.id),
        ],
      );
      if (id == null) return null;
      if (id == offId) return DownloadSubtitleAnswer.off;
      return tracks.firstWhere((row) => row.id == id);
    },
  );
}
