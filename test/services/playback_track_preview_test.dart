import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/i18n/strings.g.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/media/media_source_info.dart';
import 'package:natchofin/services/jellyfin_media_info_mapper.dart';
import 'package:natchofin/services/playback_track_preview.dart';
import 'package:natchofin/services/track_language_memory.dart';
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

  group('a choice made on the detail page', () {
    MediaSourceInfo twoOfEach() => jellyfinMediaSourceToMediaSourceInfo({
      'Id': 'src-2',
      'DefaultAudioStreamIndex': 1,
      'DefaultSubtitleStreamIndex': 3,
      'MediaStreams': [
        {'Index': 1, 'Type': 'Audio', 'Codec': 'ac3', 'Language': 'eng', 'Channels': 6, 'IsDefault': true},
        {'Index': 2, 'Type': 'Audio', 'Codec': 'ac3', 'Language': 'fre', 'Channels': 6},
        {'Index': 3, 'Type': 'Subtitle', 'Codec': 'subrip', 'Language': 'eng', 'IsDefault': true},
        {'Index': 4, 'Type': 'Subtitle', 'Codec': 'subrip', 'Language': 'fre'},
      ],
    });

    test('overrides the server defaults in the preview', () {
      final source = twoOfEach();
      expect(previewPlaybackTracks(jellyfinEpisode, source)!.audio?.id, 1);
      final choice = PlaybackTrackChoice(
        audio: source.audioTracks.firstWhere((row) => row.id == 2),
        subtitle: source.subtitleTracks.firstWhere((row) => row.id == 4),
      );
      final preview = previewPlaybackTracks(jellyfinEpisode, source, choice: choice)!;
      expect(preview.audio?.id, 2);
      expect(preview.subtitle?.id, 4);
    });

    test('subtitles off is honoured and handed to the player as off', () {
      final source = twoOfEach();
      final choice = PlaybackTrackChoice(audio: source.audioTracks.first, subtitle: null);
      expect(previewPlaybackTracks(jellyfinEpisode, source, choice: choice)!.subtitle, isNull);
      expect(choice.subtitleTrack.id, SubtitleTrack.off.id);
    });

    test('hands the player source ids it can match', () {
      final source = twoOfEach();
      final choice = PlaybackTrackChoice(audio: source.audioTracks[1], subtitle: source.subtitleTracks[1]);
      expect(choice.audioTrack?.id, 'source:2');
      expect(choice.subtitleTrack.id, 'source:4');
    });
  });

  test('languages remembered on this device drive the preview of a new title', () {
    var store = <String, dynamic>{};
    final memory = TrackLanguageMemory(read: () => store, write: (value) => store = value);
    const other = MediaItem.jellyfin(id: 'other', kind: MediaKind.movie, title: 'Other', serverId: 's');
    memory.recordAudio(other, const AudioTrack(id: '9', language: 'fre'));
    memory.recordSubtitle(other, SubtitleTrack.off, audioLanguage: 'fre');
    memory.recordSubtitle(
      other,
      const SubtitleTrack(id: '8', language: 'fre'),
      audioLanguage: 'eng',
    );

    final source = jellyfinMediaSourceToMediaSourceInfo({
      'Id': 'src-3',
      'DefaultAudioStreamIndex': 1,
      'DefaultSubtitleStreamIndex': 3,
      'MediaStreams': [
        {'Index': 1, 'Type': 'Audio', 'Codec': 'ac3', 'Language': 'eng', 'IsDefault': true},
        {'Index': 2, 'Type': 'Audio', 'Codec': 'ac3', 'Language': 'fre'},
        {'Index': 3, 'Type': 'Subtitle', 'Codec': 'subrip', 'Language': 'eng', 'IsDefault': true},
        {'Index': 4, 'Type': 'Subtitle', 'Codec': 'subrip', 'Language': 'fre'},
      ],
    });
    final preview = previewPlaybackTracks(jellyfinEpisode, source, memory: memory)!;
    expect(preview.audio?.id, 2);
    expect(preview.subtitle, isNull);

    final englishOnly = jellyfinMediaSourceToMediaSourceInfo({
      'Id': 'src-4',
      'MediaStreams': [
        {'Index': 1, 'Type': 'Audio', 'Codec': 'ac3', 'Language': 'eng', 'IsDefault': true},
        {'Index': 2, 'Type': 'Subtitle', 'Codec': 'subrip', 'Language': 'fre'},
      ],
    });
    final vo = previewPlaybackTracks(jellyfinEpisode, englishOnly, memory: memory)!;
    expect(vo.audio?.id, 1);
    expect(vo.subtitle?.id, 2);
  });
}
