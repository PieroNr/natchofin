import 'package:flutter/foundation.dart';

import '../mpv/models.dart';
import 'browser_cast_native.dart' if (dart.library.js_interop) 'browser_cast_web.dart';

/// Ce que l'appareil distant rapporte de sa lecture.
typedef CastStatus = ({
  double position,
  double duration,
  bool paused,
  bool buffering,

  /// La lecture est allée au bout.
  bool finished,

  /// L'appareil a refusé ou perdu le flux.
  bool failed,
});

/// Diffusion depuis un navigateur : Chromecast dans Chrome et Edge, AirPlay
/// dans Safari. Inerte hors d'un navigateur.
///
/// Un Chromecast va chercher le flux lui-même : la page ne fait plus que le
/// piloter, et le serveur doit renégocier un format que l'appareil lit. AirPlay
/// suit l'élément vidéo de la page, sans rien changer au flux.
abstract class BrowserCast extends ChangeNotifier {
  static final BrowserCast instance = createBrowserCast();

  /// Un appareil peut être choisi maintenant.
  bool get available;

  /// Un Chromecast a pris la lecture.
  bool get connected;

  /// AirPlay a pris la lecture.
  bool get airPlaying;

  String? get deviceName;

  /// Titre affiché par l'appareil.
  String title = '';

  /// Charge ce qu'il faut pour découvrir les appareils. Appelé à l'ouverture
  /// du lecteur, jamais avant : rien n'est demandé à Google pour parcourir.
  void prepare();

  /// Ouvre le choix de l'appareil du navigateur.
  Future<void> choose();

  Future<void> load({
    required String url,
    required Duration start,
    required bool play,
    required List<SubtitleTrack> subtitles,
    required void Function(CastStatus status) onStatus,
  });

  void play();
  void pause();
  void seek(Duration position);
  void setVolume(double level);

  /// [index] dans la liste donnée à [load], ou null pour aucun.
  void showSubtitle(int? index);

  /// Arrête la lecture distante en gardant la connexion.
  void stopMedia();
}
