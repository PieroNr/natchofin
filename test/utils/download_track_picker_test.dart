import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_source_info.dart';
import 'package:natchofin/utils/download_track_picker.dart';

MediaSourceInfo _source({required List<MediaAudioTrack> audio, List<MediaSubtitleTrack> subtitles = const []}) =>
    MediaSourceInfo(videoUrl: '', audioTracks: audio, subtitleTracks: subtitles, chapters: const []);

void main() {
  final fr = MediaAudioTrack(id: 1, languageCode: 'fre', title: 'VFF', selected: true);
  final en = MediaAudioTrack(id: 2, languageCode: 'eng', title: 'VO', selected: false);
  final frSubs = MediaSubtitleTrack(id: 5, languageCode: 'fre', selected: false, forced: false);

  test('deux pistes audio puis sous-titres : choix retenu par langue', () async {
    var audioAsked = 0;
    final pick = await resolveDownloadTracks(
      loadSource: () async => _source(audio: [fr, en], subtitles: [frSubs]),
      chooseAudio: (tracks) async {
        audioAsked++;
        return tracks.last;
      },
      chooseSubtitle: (tracks) async => tracks.single,
    );
    expect(audioAsked, 1);
    expect(pick, isA<DownloadTrackPicked>());
    final choice = (pick as DownloadTrackPicked).choice;
    expect(choice.audioLanguage, 'en');
    expect(choice.subtitleLanguage, 'fr');
    expect(choice.subtitlesOff, isFalse);
  });

  test('une seule piste audio : seule la fenêtre des sous-titres s\'ouvre', () async {
    var audioAsked = 0;
    final pick = await resolveDownloadTracks(
      loadSource: () async => _source(audio: [fr], subtitles: [frSubs]),
      chooseAudio: (tracks) async {
        audioAsked++;
        return tracks.first;
      },
      chooseSubtitle: (tracks) async => DownloadSubtitleAnswer.off,
    );
    expect(audioAsked, 0);
    final choice = (pick as DownloadTrackPicked).choice;
    expect(choice.audioLanguage, 'fr');
    expect(choice.subtitlesOff, isTrue);
  });

  test('sonde en échec : téléchargement sans choix, aucune fenêtre', () async {
    var asked = 0;
    final pick = await resolveDownloadTracks(
      loadSource: () async => throw Exception('serveur lent'),
      chooseAudio: (tracks) async {
        asked++;
        return null;
      },
      chooseSubtitle: (tracks) async {
        asked++;
        return null;
      },
    );
    expect(pick, isA<DownloadTrackSkipped>());
    expect(asked, 0);
  });

  test('fenêtre fermée : téléchargement annulé', () async {
    final pick = await resolveDownloadTracks(
      loadSource: () async => _source(audio: [fr, en]),
      chooseAudio: (tracks) async => null,
      chooseSubtitle: (tracks) async => DownloadSubtitleAnswer.off,
    );
    expect(pick, isA<DownloadTrackCancelled>());
  });
}
