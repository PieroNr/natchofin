import '../../media/media_kind.dart';

/// Une saison d'une série, telle que la fiche HolyArrs la décrit.
class HolyArrsSeason {
  const HolyArrsSeason({required this.number, this.episodeCount = 0, this.year});

  final int number;
  final int episodeCount;
  final int? year;
}

/// Les saisons d'une série et ce qui en est déjà demandé.
class HolyArrsShowSeasons {
  const HolyArrsShowSeasons({required this.seasons, this.asked});

  final List<HolyArrsSeason> seasons;

  /// Saisons déjà demandées : `null` sans demande, vide pour toute la série.
  final Set<int>? asked;

  bool get wholeShowAsked => asked != null && asked!.isEmpty;

  bool isAsked(int number) => asked != null && (asked!.isEmpty || asked!.contains(number));
}

/// Quota hebdomadaire d'un type de titre.
class HolyArrsQuota {
  const HolyArrsQuota({this.perWeek = 0, this.used = 0, this.left = 0, this.noLimit = false, this.retryAt});

  final int perWeek;
  final int used;
  final int left;
  final bool noLimit;

  /// Quand la prochaine demande de ce type se libère, si aucune ne reste.
  final DateTime? retryAt;

  bool get exhausted => !noLimit && left <= 0;
}

/// Limites de demandes de l'utilisateur (`GET /api/v1/asks/limit`).
class HolyArrsAskLimit {
  const HolyArrsAskLimit({
    this.noLimit = false,
    this.movies = const HolyArrsQuota(),
    this.shows = const HolyArrsQuota(),
    this.fourKMovie = false,
    this.fourKShow = false,
  });

  final bool noLimit;
  final HolyArrsQuota movies;
  final HolyArrsQuota shows;
  final bool fourKMovie;
  final bool fourKShow;

  HolyArrsQuota forKind(MediaKind kind) {
    final quota = kind == MediaKind.show ? shows : movies;
    return noLimit
        ? HolyArrsQuota(
            perWeek: quota.perWeek,
            used: quota.used,
            left: quota.left,
            noLimit: true,
            retryAt: quota.retryAt,
          )
        : quota;
  }

  bool fourKOffered(MediaKind kind) => kind == MediaKind.show ? fourKShow : fourKMovie;

  static HolyArrsQuota _quota(Object? v) {
    if (v is! Map) return const HolyArrsQuota();
    int n(Object? x) => x is num ? x.toInt() : 0;
    return HolyArrsQuota(
      perWeek: n(v['per_week']),
      used: n(v['used']),
      left: n(v['left']),
      noLimit: v['no_limit'] == true,
      retryAt: v['retry_at'] is String ? DateTime.tryParse(v['retry_at'] as String) : null,
    );
  }

  static HolyArrsAskLimit fromJson(Map<String, dynamic> json) {
    final fourK = json['four_k'];
    return HolyArrsAskLimit(
      noLimit: json['no_limit'] == true,
      movies: _quota(json['movies']),
      shows: _quota(json['shows']),
      fourKMovie: fourK is Map && fourK['movie'] == true,
      fourKShow: fourK is Map && fourK['show'] == true,
    );
  }
}

/// Issue d'une demande (`POST /api/v1/asks`).
sealed class HolyArrsAskResult {
  const HolyArrsAskResult();
}

/// Nouvelle demande enregistrée.
final class HolyArrsAskCreated extends HolyArrsAskResult {
  const HolyArrsAskCreated();
}

/// Déjà demandé (par soi ou par un autre membre, qui est rejoint).
final class HolyArrsAskAlready extends HolyArrsAskResult {
  const HolyArrsAskAlready();
}

/// Le titre est déjà dans la bibliothèque.
final class HolyArrsAskInLibrary extends HolyArrsAskResult {
  const HolyArrsAskInLibrary();
}

/// Quota de la semaine atteint.
final class HolyArrsAskLimitReached extends HolyArrsAskResult {
  const HolyArrsAskLimitReached({required this.perWeek, this.retryAt});

  final int perWeek;
  final DateTime? retryAt;
}

/// Refus pour une autre raison (droits, limite d'âge, saisie). Le texte du
/// serveur, en anglais, n'est pas affiché.
final class HolyArrsAskRefused extends HolyArrsAskResult {
  const HolyArrsAskRefused(this.status);

  final int status;
}
