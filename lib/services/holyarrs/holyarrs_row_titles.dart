import '../../i18n/strings.g.dart';
import 'holyarrs_genres.dart';

/// Titre d'une rangée de l'Explorateur HolyArrs dans la langue de l'app.
///
/// HolyArrs renvoie ses titres en anglais, et certains changent selon le jour et
/// l'heure (« For the late hours », « Ring in the year with action »). Le `type` de
/// la rangée, lui, est stable : on traduit d'après lui, en reprenant le nom propre
/// (titre, personne, genre, décennie) que porte le titre ou le sous-titre du serveur.
/// Un type inconnu garde le titre du serveur.
String holyArrsRowTitle(String type, String serverTitle, {String? subtitle}) {
  final rows = t.holyarrs.rows;
  final french = LocaleSettings.currentLocale.languageCode == 'fr';
  String? after(String prefix) => serverTitle.startsWith(prefix) ? serverTitle.substring(prefix.length) : null;
  String genre(String name) {
    final translated = holyArrsGenre(name);
    return french ? translated.toLowerCase() : translated;
  }

  switch (type) {
    case 'top_picks':
      return rows.topPicks;
    case 'trending':
      return rows.trending;
    case 'best':
      return rows.best;
    case 'top_services':
      return rows.topServices;
    case 'np_top_movies':
      return rows.npTopMovies;
    case 'np_top_shows':
      return rows.npTopShows;
    case 'np_acclaimed':
      return rows.npAcclaimed;
    case 'np_picks':
      return rows.npPicks;
    case 'np_series':
      return rows.npSeries;
    case 'household':
      return rows.household;
    case 'hidden':
      return rows.hidden;
    case 'new_services':
      return rows.newServices;
    case 'collection':
      return rows.collection;
    case 'cinemas':
      return rows.cinemas;
    case 'new_seasons':
      return rows.newSeasons;
    case 'returning':
      return rows.returning;
    case 'classics':
      return rows.classics;
    case 'because_have':
      final title = after('Because you have ');
      return title == null ? serverTitle : rows.becauseHave(title: title);
    case 'because_asked':
      final title = after('Because you asked for ');
      return title == null ? serverTitle : rows.becauseAsked(title: title);
    case 'person':
      final name = after('More from ');
      return name == null ? serverTitle : rows.person(name: name);
    case 'genre':
      final picks = RegExp(r'^(.+) picks for you$').firstMatch(subtitle ?? serverTitle);
      return picks == null ? serverTitle : rows.genrePicks(genre: genre(picks.group(1)!));
    case 'popular_genre':
      final name = after('Popular ');
      if (name == null || name.isEmpty) return serverTitle;
      return rows.popularGenre(genre: genre(name[0].toUpperCase() + name.substring(1)));
    case 'decade' || 'popular_decade':
      final decade = RegExp(r'(\d{4})s').firstMatch(serverTitle);
      return decade == null ? serverTitle : rows.decade(decade: french ? decade.group(1)! : '${decade.group(1)}s');
    default:
      return serverTitle;
  }
}
