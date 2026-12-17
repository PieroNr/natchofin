import '../mpv/models.dart';
import 'browser_cast.dart';

BrowserCast createBrowserCast() => _NoCast();

class _NoCast extends BrowserCast {
  @override
  bool get available => false;
  @override
  bool get connected => false;
  @override
  bool get airPlaying => false;
  @override
  String? get deviceName => null;
  @override
  void prepare() {}
  @override
  Future<void> choose() async {}
  @override
  Future<void> load({
    required String url,
    required Duration start,
    required bool play,
    required List<SubtitleTrack> subtitles,
    required void Function(CastStatus status) onStatus,
  }) async {}
  @override
  void play() {}
  @override
  void pause() {}
  @override
  void seek(Duration position) {}
  @override
  void setVolume(double level) {}
  @override
  void showSubtitle(int? index) {}
  @override
  void stopMedia() {}
}
