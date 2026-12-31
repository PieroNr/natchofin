import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/media/media_source_info.dart';
import 'package:natchofin/services/jellyfin_media_info_mapper.dart';
import 'package:natchofin/services/playback_track_preview.dart';
import 'package:natchofin/services/track_selection_service.dart';
import 'package:natchofin/mpv/mpv.dart';

void main() {
  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  const jellyfinEpisode = MediaItem.jellyfin(id: 'episode_1', kind: MediaKind.episode, title: 'Pilot');

  /// A Jellyfin `MediaSource` with one audio row and one full English
  /// subtitle the container flags default; [defaultSubtitleStreamIndex] is
  /// the server's answer for this user — absent when the key is omitted.
  MediaSourceInfo jellyfinSource({Object? defaultSubtitleStreamIndex, bool withDefaultIndexKey = true}) =>
      jellyfinMediaSourceToMediaSourceInfo({
        'Id': 'src-1',
        if (withDefaultIndexKey) 'DefaultSubtitleStreamIndex': defaultSubtitleStreamIndex,
        'MediaStreams': [
          {'Index': 1, 'Type': 'Audio', 'Codec': 'aac', 'Language': 'eng', 'Channels': 2, 'IsDefault': true},
          {'Index': 2, 'Type': 'Subtitle', 'Codec': 'ass', 'Language': 'eng', 'Title': 'Full', 'IsDefault': true},
        ],
      });

  test('MediaBrowser index and explicit selection outrank an independent tolerant container default', () {
    final source = jellyfinMediaSourceToMediaSourceInfo({
      'Id': 'source',
      'DefaultAudioStreamIndex': '1',
      'MediaStreams': [
        {'Type': 'Audio', 'Index': 1, 'Language': 'eng', 'IsDefault': '0'},
        {'Type': 'Audio', 'Index': 2, 'Language': 'jpn', 'IsDefault': '1'},
      ],
    });
    expect(previewPlaybackTracks(jellyfinEpisode, source)!.audio?.id, 1);
    final selected = source.copyWith(
      audioTracks: [for (final track in source.audioTracks) track.withSelected(track.id == 2)],
    );
    expect(previewPlaybackTracks(jellyfinEpisode, selected)!.audio?.id, 2);
    final cleared = selected.copyWith(
      audioTracks: [for (final track in selected.audioTracks) track.withSelected(false)],
    );
    final descriptors = [
      for (final track in cleared.audioTracks)
        AudioTrack(id: '${track.id}', language: track.languageCode, isDefault: track.isDefault),
    ];
    // No source/server tier: the retained container flag still wins fallback.
    expect(TrackSelectionService(metadata: jellyfinEpisode).selectAudioTrack(descriptors, null)!.track.language, 'jpn');
  });

  test('Jellyfin explicit off (DefaultSubtitleStreamIndex -1) beats a container-default subtitle', () {
    final preview = previewPlaybackTracks(jellyfinEpisode, jellyfinSource(defaultSubtitleStreamIndex: -1))!;

    expect(preview.audio?.id, 1);
    expect(preview.subtitle, isNull);
  });

  test('Jellyfin with no default subtitle index starts off despite a container-default subtitle (#1779)', () {
    expect(previewPlaybackTracks(jellyfinEpisode, jellyfinSource(withDefaultIndexKey: false))!.subtitle, isNull);
    expect(previewPlaybackTracks(jellyfinEpisode, jellyfinSource(defaultSubtitleStreamIndex: null))!.subtitle, isNull);
  });

  test('the Jellyfin default subtitle index is the prediction', () {
    expect(previewPlaybackTracks(jellyfinEpisode, jellyfinSource(defaultSubtitleStreamIndex: 2))!.subtitle?.id, 2);
  });
}
