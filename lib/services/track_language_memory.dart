import '../media/media_item.dart';
import '../mpv/mpv.dart';
import '../utils/language_codes.dart';
import '../utils/subtitle_forced_semantics.dart';
import 'settings_service.dart';
import 'subtitle_preference.dart';
import 'track_selection_service.dart';

/// Les langues audio et sous-titres choisies à la main sur cet appareil,
/// réutilisées pour les titres suivants.
///
/// Gardée sur l'appareil et non sur le compte : le compte Jellyfin peut être
/// partagé, et le choix d'une personne ne doit pas s'imposer aux autres.
///
/// Deux niveaux : le choix fait sur un titre (film, ou série entière) prime,
/// puis le dernier choix fait, tous titres confondus. Les sous-titres sont
/// retenus selon la langue audio du moment (« VF sans sous-titres », « VO avec
/// sous-titres français »). Pour une langue audio jamais rencontrée, les
/// derniers sous-titres affichés servent, sauf s'ils sont dans la langue de
/// l'audio. Ce ne sont que des intentions : si le fichier n'a pas la piste,
/// le lecteur revient à son choix habituel.
class TrackLanguageMemory {
  TrackLanguageMemory({
    required Map<String, dynamic> Function() read,
    required void Function(Map<String, dynamic>) write,
    bool Function()? enabled,
    DateTime Function()? now,
  }) : _read = read,
       _write = write,
       _enabled = enabled ?? (() => true),
       _now = now ?? DateTime.now;

  /// Nombre de titres retenus ; les plus anciens sortent en premier.
  static const maxTitles = 300;

  final Map<String, dynamic> Function() _read;
  final void Function(Map<String, dynamic>) _write;
  final bool Function() _enabled;
  final DateTime Function() _now;

  /// Enregistrée dans les réglages et soumise à « Mémoriser les choix
  /// audio et sous-titres » ; sans réglages (tests), rien n'est retenu.
  static final TrackLanguageMemory shared = TrackLanguageMemory(
    read: () {
      try {
        return SettingsService.instance.read(SettingsService.trackLanguageMemory);
      } catch (_) {
        return const {};
      }
    },
    write: (value) {
      try {
        SettingsService.instance.write(SettingsService.trackLanguageMemory, value);
      } catch (_) {}
    },
    enabled: () {
      try {
        return SettingsService.instance.read(SettingsService.rememberTrackSelections);
      } catch (_) {
        return false;
      }
    },
  );

  static String _titleKey(MediaItem item) => item.seriesGlobalKey ?? item.globalKey;

  /// Clé de langue stable : `fre`, `fra` et `fr` se rejoignent.
  static String _languageKey(String? language) {
    final raw = language?.trim().toLowerCase() ?? '';
    if (raw.isEmpty) return '';
    return LanguageCodes.getIso6391Code(raw) ?? raw;
  }

  Map<String, dynamic> _copy() {
    final state = _read();
    return {
      'last': Map<String, dynamic>.from(state['last'] as Map? ?? const {}),
      'titles': Map<String, dynamic>.from(state['titles'] as Map? ?? const {}),
    };
  }

  Map<String, dynamic>? _titleEntry(MediaItem item) {
    final titles = _read()['titles'];
    if (titles is! Map) return null;
    final entry = titles[_titleKey(item)];
    return entry is Map ? Map<String, dynamic>.from(entry) : null;
  }

  Map<String, dynamic> _last() {
    final last = _read()['last'];
    return last is Map ? Map<String, dynamic>.from(last) : const {};
  }

  void _update(MediaItem item, void Function(Map<String, dynamic> scope) change) {
    if (!_enabled()) return;
    final state = _copy();
    final last = state['last'] as Map<String, dynamic>;
    change(last);
    final titles = state['titles'] as Map<String, dynamic>;
    final key = _titleKey(item);
    final title = Map<String, dynamic>.from(titles.remove(key) as Map? ?? const {});
    change(title);
    title['at'] = _now().millisecondsSinceEpoch;
    titles[key] = title;
    if (titles.length > maxTitles) {
      final oldest = titles.entries.toList()
        ..sort((a, b) => ((a.value as Map)['at'] as int? ?? 0).compareTo((b.value as Map)['at'] as int? ?? 0));
      for (final entry in oldest.take(titles.length - maxTitles)) {
        titles.remove(entry.key);
      }
    }
    _write(state);
  }

  /// Retient une piste audio choisie à la main pour [item].
  void recordAudio(MediaItem item, AudioTrack track) {
    if (track.id == AudioTrack.auto.id || track.id == AudioTrack.off.id) return;
    if ((track.language ?? '').isEmpty && (track.title ?? '').isEmpty) return;
    _update(item, (scope) => scope['a'] = {'l': track.language, 't': track.title});
  }

  /// Retient des sous-titres choisis à la main pour [item], écoutés avec une
  /// piste audio en [audioLanguage]. [track] nul ou [SubtitleTrack.off] :
  /// sous-titres désactivés.
  void recordSubtitle(MediaItem item, SubtitleTrack? track, {required String? audioLanguage}) {
    final off = track == null || track.id == SubtitleTrack.off.id;
    if (!off && track.id == SubtitleTrack.auto.id) return;
    final value = off
        ? {'off': true}
        : {'l': track.language, 'f': track.effectiveForced, 't': track.title, 'c': track.codec};
    if (!off && (track.language ?? '').isEmpty && (track.title ?? '').isEmpty) return;
    final audioKey = _languageKey(audioLanguage);
    _update(item, (scope) {
      final byAudio = Map<String, dynamic>.from(scope['s'] as Map? ?? const {});
      byAudio[audioKey] = value;
      scope['s'] = byAudio;
      if (!off) scope['n'] = value;
    });
  }

  /// La piste audio à viser pour [item], sans identité propre à un fichier ;
  /// null quand rien n'est retenu.
  AudioTrack? audioFor(MediaItem item) {
    if (!_enabled()) return null;
    final entry = _titleEntry(item)?['a'] ?? _last()['a'];
    if (entry is! Map) return null;
    final language = entry['l'] as String?;
    final title = entry['t'] as String?;
    if ((language ?? '').isEmpty && (title ?? '').isEmpty) return null;
    return AudioTrack(id: carriedAudioTrackId, language: language, title: title);
  }

  /// Les sous-titres à viser pour [item] quand l'audio est en [audioLanguage] ;
  /// null quand rien ne s'applique et que le lecteur doit décider seul.
  SubtitlePreference? subtitleFor(MediaItem item, String? audioLanguage) {
    if (!_enabled()) return null;
    final audioKey = _languageKey(audioLanguage);
    final title = _titleEntry(item);
    final last = _last();
    Object? pick(Map<String, dynamic>? scope) {
      final byAudio = scope?['s'];
      return byAudio is Map ? byAudio[audioKey] : null;
    }

    final exact = pick(title) ?? pick(last);
    if (exact is Map) return _preference(exact);

    // Langue audio jamais rencontrée : les derniers sous-titres affichés,
    // sauf dans la langue même de l'audio (inutiles en version originale).
    final fallback = title?['n'] ?? last['n'];
    if (fallback is! Map || audioKey.isEmpty) return null;
    if (_languageKey(fallback['l'] as String?) == audioKey && fallback['f'] != true) return null;
    return _preference(fallback);
  }

  static SubtitlePreference? _preference(Map<dynamic, dynamic> value) {
    if (value['off'] == true) return const SubtitlePreference.off();
    final language = value['l'] as String?;
    final title = value['t'] as String?;
    if ((language ?? '').isEmpty && (title ?? '').isEmpty) return null;
    return SubtitlePreference.intent(
      SubtitleIntent(language: language, forced: value['f'] == true, title: title, codec: value['c'] as String?),
    );
  }
}
