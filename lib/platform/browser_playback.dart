import 'browser_playback_native.dart' if (dart.library.js_interop) 'browser_playback_web.dart';

/// Ce que le lecteur d'un navigateur sait lire, annoncé à Jellyfin.
///
/// mpv lit tout ; un navigateur presque rien en dehors du MP4 H.264. C'est
/// donc Jellyfin qui décide : fichier d'origine quand il passe, sinon flux HLS
/// avec l'image recopiée si possible et réencodée en dernier recours. Les
/// sous-titres texte arrivent en WebVTT, les sous-titres image sont incrustés.
class BrowserPlayback {
  const BrowserPlayback({
    this.hevc = false,
    this.av1 = false,
    this.vp9 = false,
    this.dolbyAudio = false,
    this.opus = false,
    this.flac = false,
    this.webm = false,
    this.fragmentedMp4 = true,
  });

  final bool hevc;
  final bool av1;
  final bool vp9;

  /// AC-3 et E-AC-3.
  final bool dolbyAudio;
  final bool opus;
  final bool flac;
  final bool webm;

  /// Segments HLS en MP4 fragmenté, sinon en MPEG-TS seulement.
  final bool fragmentedMp4;

  /// Récepteur par défaut d'un Chromecast : le seul socle commun à toutes les
  /// générations est H.264 et AAC, en segments MPEG-TS.
  static const BrowserPlayback chromecast = BrowserPlayback(fragmentedMp4: false);

  /// Débit plafond de la qualité « Original » : au-delà, une connexion de
  /// particulier ne suit plus.
  static const int maxBitrate = 60_000_000;

  static BrowserPlayback? _override;

  /// Remplace les capacités détectées : diffusion en cours, ou test.
  static set override(BrowserPlayback? value) => _override = value;

  /// Null hors d'un navigateur : le lecteur natif garde son propre profil.
  static BrowserPlayback? get current => _override ?? _detected;

  /// Vrai pendant une lecture AirPlay : la télé ne reçoit que le flux, pas
  /// les sous-titres dessinés par la page, donc le serveur les incruste.
  static bool burnSubtitles = false;
  static final BrowserPlayback? _detected = detectBrowserPlayback();

  List<Map<String, Object?>> get directPlayProfiles => [
    {
      'Type': 'Video',
      'Container': 'mp4,m4v,mov',
      'VideoCodec': ['h264', if (hevc) 'hevc', if (vp9) 'vp9', if (av1) 'av1'].join(','),
      'AudioCodec': _mp4Audio,
    },
    if (webm)
      {
        'Type': 'Video',
        'Container': 'webm',
        'VideoCodec': ['vp8', 'vp9', if (av1) 'av1'].join(','),
        'AudioCodec': 'vorbis,opus',
      },
  ];

  /// H.264 d'abord : c'est ce que le serveur encode. Les codecs suivants ne
  /// servent qu'à recopier l'image telle quelle.
  List<Map<String, Object?>> get transcodingProfiles => [
    if (fragmentedMp4)
      {
        'Type': 'Video',
        'Container': 'mp4',
        'Protocol': 'hls',
        'Context': 'Streaming',
        'VideoCodec': ['h264', if (hevc) 'hevc', if (av1) 'av1'].join(','),
        'AudioCodec': _mp4Audio,
        'MaxAudioChannels': '6',
      },
    const {
      'Type': 'Video',
      'Container': 'ts',
      'Protocol': 'hls',
      'Context': 'Streaming',
      'VideoCodec': 'h264',
      'AudioCodec': 'aac,mp3',
      'MaxAudioChannels': '6',
    },
  ];

  String get _mp4Audio => ['aac', 'mp3', if (dolbyAudio) 'ac3,eac3', if (opus) 'opus', if (flac) 'flac'].join(',');

  List<Map<String, Object?>> get codecProfiles => const [
    {
      'Type': 'Video',
      'Codec': 'h264',
      'Conditions': [
        {
          'Condition': 'EqualsAny',
          'Property': 'VideoProfile',
          'Value': 'high|main|baseline|constrained baseline',
          'IsRequired': false,
        },
        {'Condition': 'LessThanEqual', 'Property': 'VideoLevel', 'Value': '52', 'IsRequired': false},
      ],
    },
    // Dolby Vision sans couche de repli sort vert et violet.
    {
      'Type': 'Video',
      'Codec': 'hevc,av1',
      'Conditions': [
        {
          'Condition': 'EqualsAny',
          'Property': 'VideoRangeType',
          'Value': 'SDR|HDR10|HDR10Plus|HLG|DOVIWithHDR10|DOVIWithHDR10Plus|DOVIWithHLG|DOVIWithSDR',
          'IsRequired': false,
        },
      ],
    },
    // Un navigateur ne sait pas changer de piste audio dans un fichier.
    {
      'Type': 'VideoAudio',
      'Conditions': [
        {'Condition': 'Equals', 'Property': 'IsSecondaryAudio', 'Value': 'false', 'IsRequired': false},
      ],
    },
  ];

  List<Map<String, Object?>> get subtitleProfiles => burnSubtitles
      ? const []
      : const [
          {'Format': 'vtt', 'Method': 'External'},
        ];
}
