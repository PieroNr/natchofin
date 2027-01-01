import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/media/media_item.dart';
import 'package:natchofin/media/media_kind.dart';
import 'package:natchofin/mpv/mpv.dart';
import 'package:natchofin/services/subtitle_preference.dart';
import 'package:natchofin/services/track_language_memory.dart';
import 'package:natchofin/services/track_selection_service.dart';

void main() {
  late Map<String, dynamic> store;
  late bool enabled;
  late TrackLanguageMemory memory;

  setUp(() {
    store = {};
    enabled = true;
    memory = TrackLanguageMemory(read: () => store, write: (value) => store = value, enabled: () => enabled);
  });

  const filmA = MediaItem.jellyfin(id: 'a', kind: MediaKind.movie, title: 'A', serverId: 's');
  const filmB = MediaItem.jellyfin(id: 'b', kind: MediaKind.movie, title: 'B', serverId: 's');
  const episode1 = MediaItem.jellyfin(
    id: 'e1',
    kind: MediaKind.episode,
    title: 'E1',
    serverId: 's',
    grandparentId: 'show',
  );
  const episode2 = MediaItem.jellyfin(
    id: 'e2',
    kind: MediaKind.episode,
    title: 'E2',
    serverId: 's',
    grandparentId: 'show',
  );

  const vff = AudioTrack(id: '2', language: 'fre', title: 'VFF');
  const vo = AudioTrack(id: '1', language: 'eng');
  const frFull = SubtitleTrack(id: '3', language: 'fre', title: 'Complets');
  const frForced = SubtitleTrack(id: '4', language: 'fre', title: 'Forcés', isForced: true);

  SubtitleIntent? intentOf(SubtitlePreference? preference) =>
      preference is SubtitleIntentPreference ? preference.intent : null;

  test('nothing remembered leaves the player to decide', () {
    expect(memory.audioFor(filmB), isNull);
    expect(memory.subtitleFor(filmB, 'fre'), isNull);
  });

  test('French audio picked on one film is aimed for on the next', () {
    memory.recordAudio(filmA, vff);
    final carried = memory.audioFor(filmB)!;
    expect(carried.id, carriedAudioTrackId);
    expect(carried.language, 'fre');
    expect(carried.title, 'VFF');
  });

  test('subtitles follow the audio language they were chosen with', () {
    memory.recordSubtitle(filmA, SubtitleTrack.off, audioLanguage: 'fre');
    memory.recordSubtitle(filmA, frFull, audioLanguage: 'eng');

    expect(memory.subtitleFor(filmB, 'fra'), isA<SubtitleOffPreference>());
    expect(intentOf(memory.subtitleFor(filmB, 'en'))?.language, 'fre');
  });

  test('an unseen audio language gets the last subtitles shown, never same-language full ones', () {
    memory.recordSubtitle(filmA, frFull, audioLanguage: 'eng');
    expect(intentOf(memory.subtitleFor(filmB, 'jpn'))?.language, 'fre');
    expect(memory.subtitleFor(filmB, 'fre'), isNull);
  });

  test('forced subtitles stay forced', () {
    memory.recordSubtitle(filmA, frForced, audioLanguage: 'fre');
    expect(intentOf(memory.subtitleFor(filmB, 'fre'))?.forced, isTrue);
  });

  test('a series keeps its own choice over the latest one elsewhere', () {
    memory.recordAudio(episode1, vo);
    memory.recordAudio(filmA, vff);
    expect(memory.audioFor(episode2)?.language, 'eng');
    expect(memory.audioFor(filmB)?.language, 'fre');
  });

  test('turned off, it neither records nor answers', () {
    enabled = false;
    memory.recordAudio(filmA, vff);
    expect(store, isEmpty);
    enabled = true;
    memory.recordAudio(filmA, vff);
    enabled = false;
    expect(memory.audioFor(filmB), isNull);
  });

  test('keeps a bounded number of titles, dropping the oldest', () {
    var clock = 0;
    memory = TrackLanguageMemory(
      read: () => store,
      write: (value) => store = value,
      now: () => DateTime.fromMillisecondsSinceEpoch(++clock),
    );
    for (var i = 0; i < TrackLanguageMemory.maxTitles + 5; i++) {
      memory.recordAudio(MediaItem.jellyfin(id: 'm$i', kind: MediaKind.movie, title: 'M', serverId: 's'), vff);
    }
    final titles = store['titles'] as Map;
    expect(titles.length, TrackLanguageMemory.maxTitles);
    expect(titles.keys.any((key) => key.toString().endsWith('m0')), isFalse);
    expect(titles.keys.any((key) => key.toString().endsWith('m${TrackLanguageMemory.maxTitles + 4}')), isTrue);
  });
}
