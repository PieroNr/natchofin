import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_source_info.dart';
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
}
