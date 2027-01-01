import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_source_info.dart';
import 'package:natchofin/mpv/mpv.dart';
import 'package:natchofin/services/jellyfin_media_info_mapper.dart';
import 'package:natchofin/services/download_track_choice.dart';
import 'package:natchofin/services/subtitle_preference.dart';
import 'package:natchofin/services/track_selection_service.dart';

void main() {
  final french = MediaAudioTrack(id: 1, language: 'French', languageCode: 'fre', title: 'VFF 5.1', selected: true);
  final frenchForced = MediaSubtitleTrack(
    id: 3,
    language: 'French',
    languageCode: 'fre',
    title: 'Forcés',
    selected: false,
    forced: true,
  );

  test('aller-retour JSON conserve les champs', () {
    final choice = DownloadTrackChoice.fromPicked(audio: french, subtitle: frenchForced);
    final back = DownloadTrackChoice.fromJsonString(jsonEncode(choice.toJson()));
    expect(back, isNotNull);
    expect(back!.audioLanguage, 'fr');
    expect(back.audioTitle, 'VFF 5.1');
    expect(back.subtitlesOff, isFalse);
    expect(back.subtitleLanguage, 'fr');
    expect(back.subtitleForced, isTrue);
  });

  test('fromPicked sans sous-titre donne subtitlesOff', () {
    final choice = DownloadTrackChoice.fromPicked(audio: french);
    expect(choice.subtitlesOff, isTrue);
    expect(choice.subtitleLanguage, isNull);
  });

  test('fromJsonString illisible ou nul donne null', () {
    expect(DownloadTrackChoice.fromJsonString('pas du json'), isNull);
    expect(DownloadTrackChoice.fromJsonString(null), isNull);
    expect(DownloadTrackChoice.fromJsonString('[1,2]'), isNull);
  });

  test('langues normalisées en ISO 639-1', () {
    final choice = DownloadTrackChoice.fromPicked(audio: french, subtitle: frenchForced);
    expect(choice.audioLanguage, 'fr');
    expect(choice.subtitleLanguage, 'fr');
  });

  test('audioTrack porte carriedAudioTrackId', () {
    final track = DownloadTrackChoice.fromPicked(audio: french).audioTrack;
    expect(track, isNotNull);
    expect(track!.id, carriedAudioTrackId);
    expect(track.language, 'fr');
    expect(DownloadTrackChoice.fromPicked().audioTrack, isNull);
  });

  test('subtitlePreference : off hors choix, intention sinon', () {
    expect(DownloadTrackChoice.fromPicked(audio: french).subtitlePreference, isA<SubtitleOffPreference>());
    final pref = DownloadTrackChoice.fromPicked(subtitle: frenchForced).subtitlePreference;
    expect(pref, isA<SubtitleIntentPreference>());
    final intent = (pref as SubtitleIntentPreference).intent;
    expect(intent.language, 'fr');
    expect(intent.forced, isTrue);
  });

  group('pistes au démarrage de la lecture', () {
    final memoryAudio = AudioTrack(id: carriedAudioTrackId, language: 'it');
    final choice = DownloadTrackChoice.fromPicked(audio: french);
    final explicit = AudioTrack(id: '7', language: 'de');

    test('explicite l\'emporte sur le téléchargement', () {
      expect(startAudioTrack(explicit: explicit, download: choice, memory: () => memoryAudio), explicit);
    });

    test('téléchargement l\'emporte sur la mémoire', () {
      expect(startAudioTrack(download: choice, memory: () => memoryAudio)?.language, 'fr');
    });

    test('sans téléchargement, la mémoire s\'applique', () {
      expect(startAudioTrack(memory: () => memoryAudio), memoryAudio);
      const remembered = SubtitlePreference.intent(SubtitleIntent(language: 'fr', forced: false));
      expect(startSubtitlePreference(source: null, memory: () => remembered), remembered);
    });

    test('choix sous-titres off donne off() même si la mémoire dit français', () {
      const remembered = SubtitlePreference.intent(SubtitleIntent(language: 'fr', forced: false));
      expect(
        startSubtitlePreference(download: choice, source: null, memory: () => remembered),
        isA<SubtitleOffPreference>(),
      );
    });

    test('épisode sans la langue choisie : aucun sous-titre d\'une autre langue', () {
      final englishOnly = jellyfinMediaSourceToMediaSourceInfo({
        'Id': 'src-1',
        'MediaStreams': [
          {'Index': 1, 'Type': 'Audio', 'Codec': 'aac', 'Language': 'eng', 'IsDefault': true},
          {'Index': 2, 'Type': 'Subtitle', 'Codec': 'srt', 'Language': 'eng', 'IsDefault': true},
        ],
      });
      final frenchSubs = DownloadTrackChoice.fromPicked(audio: french, subtitle: frenchForced);
      expect(startSubtitlePreference(download: frenchSubs, source: englishOnly), isA<SubtitleOffPreference>());

      final withFrench = jellyfinMediaSourceToMediaSourceInfo({
        'Id': 'src-2',
        'MediaStreams': [
          {'Index': 1, 'Type': 'Audio', 'Codec': 'aac', 'Language': 'eng', 'IsDefault': true},
          {'Index': 2, 'Type': 'Subtitle', 'Codec': 'srt', 'Language': 'fre', 'IsForced': true},
        ],
      });
      expect(startSubtitlePreference(download: frenchSubs, source: withFrench), isA<SubtitleIntentPreference>());
    });
  });
}
